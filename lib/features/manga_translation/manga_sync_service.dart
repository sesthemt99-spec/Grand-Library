/// 번역 동기화: 원격(로컬 동기화 폴더 · Drive) → 앱 전용 캐시.
///
/// 규칙
/// - **오프라인 캐시 우선**: [cachedChapter]는 네트워크 없이 바로 돌려주고, [syncChapter]가 뒤에서 갱신해요
/// - **새것 판정**: 원격 `modifiedTime`(+md5)이 지난번과 같으면 받지 않아요. 다르면 받아서
///   JSON `updated_at`을 비교해, 캐시보다 오래된 파일이면 바꾸지 않아요
/// - **원자적 교체**: `<파일>.tmp`에 쓰고 검증한 뒤 `rename` — 도중에 꺼져도 예전 캐시가 남아요
/// - **용어집 증분 캐싱**: `glossary.json`은 바뀌었을 때만 받고, 늘어난/바뀐 용어 수를 알려 줘요
/// - 원격에는 아무것도 쓰지 않아요 (캐시는 앱 전용 폴더에만)
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'drive_remote_adapter.dart';
import 'models.dart';

/// `.tmp`에 쓰고 디스크에 내린 뒤 이름을 바꿔 원자적으로 교체해요.
Future<void> writeAtomic(File target, List<int> bytes) async {
  await target.parent.create(recursive: true);
  final tmp = File('${target.path}.tmp');
  try {
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(target.path);
  } catch (_) {
    if (await tmp.exists()) await tmp.delete();
    rethrow;
  }
}

/// 파일 이름에 쓸 수 없는 글자를 `_`로
String safeName(String s) {
  final t = s.trim().replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f\s]+'), '_');
  return t.isEmpty || t == '.' || t == '..' ? '_' : t;
}

enum SyncStatus {
  /// 받아서 캐시를 바꿈
  updated,

  /// 원격이 지난번과 같음 (받지 않음)
  unchanged,

  /// 원격 파일이 캐시보다 오래돼 그대로 둠
  keptNewer,

  /// 원격에 파일이 없음 (캐시는 그대로)
  notFound,

  /// 연결 · 권한 · 형식 문제 (캐시는 그대로)
  failed,
}

class SyncResult<T> {
  final SyncStatus status;
  final T? value;
  final RemoteFailure? error;

  /// 용어집일 때만: 지난번과 비교한 변화
  final GlossaryDiff? diff;
  const SyncResult(this.status, this.value, {this.error, this.diff});
  bool get changed => status == SyncStatus.updated;
}

/// 앱 전용 캐시 폴더 구조:
/// ```
/// <root>/<시리즈>/meta/glossary.json
/// <root>/<시리즈>/<N화>/out/chapter_N_kr.json
/// <root>/ondemand_cache/<시리즈>_<N>_p<쪽>.json
/// <root>/sync_state.json
/// ```
class TranslationCachePaths {
  final String root;
  const TranslationCachePaths(this.root);

  File glossary(String series) =>
      File(p.join(root, safeName(series), 'meta', 'glossary.json'));
  File meta(ChapterRef r) => File(p.join(root, safeName(r.series),
      safeName(r.chapterFolder), 'meta', 'chapter_${r.chapter}.json'));
  File chapter(ChapterRef r) => File(p.join(root, safeName(r.series),
      safeName(r.chapterFolder), 'out', 'chapter_${r.chapter}_kr.json'));
  Directory get onDemandDir => Directory(p.join(root, 'ondemand_cache'));
  File onDemand(ChapterRef r, int page) => File(p.join(
      onDemandDir.path, '${safeName(r.series)}_${r.chapter}_p$page.json'));
  File get state => File(p.join(root, 'sync_state.json'));
}

class MangaSyncService {
  final RemoteTranslationSource source;
  final TranslationCachePaths paths;

  MangaSyncService({required this.source, required String cacheRoot})
      : paths = TranslationCachePaths(cacheRoot);

  Map<String, dynamic>? _state;
  final Map<String, Future<SyncResult<Object>>> _inflight = {};

  // ---------------- 상태 (원격 modifiedTime · md5 기억) ----------------

  Future<Map<String, dynamic>> _loadState() async {
    if (_state != null) return _state!;
    try {
      final f = paths.state;
      if (await f.exists()) {
        final d = jsonDecode(await f.readAsString());
        if (d is Map) return _state = d.cast<String, dynamic>();
      }
    } catch (_) {/* 깨진 상태 파일은 버리고 새로 */}
    return _state = {};
  }

  Future<void> _saveState() async =>
      writeAtomic(paths.state, utf8.encode(jsonEncode(_state ?? {})));

  /// 지난 실행에서 남은 `.tmp` 정리
  Future<int> sweepTemp() async {
    final dir = Directory(paths.root);
    if (!await dir.exists()) return 0;
    var n = 0;
    await for (final e in dir.list(recursive: true, followLinks: false)) {
      if (e is File && e.path.endsWith('.tmp')) {
        try {
          await e.delete();
          n++;
        } catch (_) {}
      }
    }
    return n;
  }

  // ---------------- 캐시 읽기 (네트워크 없음) ----------------

  Future<ChapterTranslation?> cachedChapter(ChapterRef ref) => _readJson(
      paths.chapter(ref),
      (j) => ChapterTranslation.fromJson(j, series: ref.series));

  Future<ChapterTranslation?> cachedMeta(ChapterRef ref) => _readJson(
      paths.meta(ref),
      (j) => ChapterTranslation.fromJson(j, series: ref.series));

  Future<Glossary?> cachedGlossary(String series) =>
      _readJson(paths.glossary(series), Glossary.fromJson);

  static Future<T?> _readJson<T>(
      File f, T Function(Map<String, dynamic>) parse) async {
    try {
      if (!await f.exists()) return null;
      final d = jsonDecode(await f.readAsString());
      return d is Map ? parse(d.cast<String, dynamic>()) : null;
    } catch (_) {
      return null; // 깨진 캐시는 없는 것으로
    }
  }

  // ---------------- 동기화 ----------------

  Future<SyncResult<ChapterTranslation>> syncChapter(ChapterRef ref) async {
    SyncResult<ChapterTranslation>? last;
    for (final rel in ref.outPathCandidates) {
      final r = await _dedupe(
          'chapter:$rel',
          () => _syncFile<ChapterTranslation>(
                rel: rel,
                target: paths.chapter(ref),
                parse: (j) =>
                    ChapterTranslation.fromJson(j, series: ref.series),
                updatedAt: (c) => c.updatedAt,
              ));
      last =
          SyncResult(r.status, r.value as ChapterTranslation?, error: r.error);
      if (r.status != SyncStatus.notFound) return last;
    }
    return last!;
  }

  /// 작업용 메타 (좌표용, 읽기 전용)
  Future<SyncResult<ChapterTranslation>> syncMeta(ChapterRef ref) async {
    final r = await _dedupe(
        'meta:${ref.metaPath}',
        () => _syncFile<ChapterTranslation>(
              rel: ref.metaPath,
              target: paths.meta(ref),
              parse: (j) => ChapterTranslation.fromJson(j, series: ref.series),
              updatedAt: (c) => c.updatedAt,
            ));
    return SyncResult(r.status, r.value as ChapterTranslation?, error: r.error);
  }

  Future<SyncResult<Glossary>> syncGlossary(String series) async {
    final rel = ChapterRef(series, 0).glossaryPath;
    final before = await cachedGlossary(series);
    final r = await _dedupe(
        'glossary:$rel',
        () => _syncFile<Glossary>(
              rel: rel,
              target: paths.glossary(series),
              parse: Glossary.fromJson,
              updatedAt: (g) => g.updatedAt,
            ));
    final g = r.value as Glossary?;
    return SyncResult(r.status, g,
        error: r.error,
        diff: r.status == SyncStatus.updated && g != null
            ? g.diff(before)
            : null);
  }

  Future<SyncResult<Object>> _dedupe(
      String key, Future<SyncResult<Object>> Function() run) {
    final f = _inflight[key];
    if (f != null) return f;
    final fut = run().whenComplete(() {
      _inflight.remove(key); // 지운 Future를 돌려주면 자기 자신을 기다려요
    });
    return _inflight[key] = fut;
  }

  Future<SyncResult<Object>> _syncFile<T extends Object>({
    required String rel,
    required File target,
    required T Function(Map<String, dynamic>) parse,
    required DateTime? Function(T) updatedAt,
  }) async {
    final cached = await _readJson(target, parse);
    final state = await _loadState();
    final saved = (state[rel] as Map?)?.cast<String, dynamic>();
    try {
      final st = await source.stat(rel);
      if (st == null) return SyncResult(SyncStatus.notFound, cached);
      // 원격이 지난번과 같고 캐시도 있으면 받지 않아요 (증분)
      if (cached != null && st.sameAs(saved)) {
        return SyncResult(SyncStatus.unchanged, cached);
      }
      final bytes = await source.download(rel);
      final T fresh;
      try {
        final d = jsonDecode(utf8.decode(bytes));
        if (d is! Map) throw const FormatException('객체가 아니에요');
        fresh = parse(d.cast<String, dynamic>());
      } on FormatException catch (e) {
        return SyncResult(SyncStatus.failed, cached,
            error: RemoteFailure(RemoteErrorCode.invalid, e.message));
      }
      state[rel] = st.toJson();
      // JSON updated_at으로 한 번 더: 캐시가 더 새것이면 그대로
      final a = updatedAt(fresh), b = cached == null ? null : updatedAt(cached);
      if (cached != null && a != null && b != null && a.isBefore(b)) {
        await _saveState();
        return SyncResult(SyncStatus.keptNewer, cached);
      }
      await writeAtomic(target, bytes);
      await _saveState();
      return SyncResult(SyncStatus.updated, fresh);
    } on RemoteFailure catch (e) {
      if (e.code == RemoteErrorCode.notFound) {
        return SyncResult(SyncStatus.notFound, cached);
      }
      return SyncResult(SyncStatus.failed, cached, error: e);
    } on FileSystemException catch (e) {
      return SyncResult(SyncStatus.failed, cached,
          error: RemoteFailure(RemoteErrorCode.offline, e.message));
    }
  }

  /// 앱 캐시만 지워요 (원격 · 동기화 폴더는 그대로)
  Future<void> clearCache() async {
    _state = null;
    final d = Directory(paths.root);
    if (await d.exists()) await d.delete(recursive: true);
  }
}
