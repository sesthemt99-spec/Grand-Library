/// 소설 번역 기기 캐시. 원본 파일은 읽기만 하고, 번역은 앱 전용 폴더에만 저장해요.
///
/// 폴더: `<루트>/<책 키>/<청크 키>.json`
/// - 책 키 = 파일 경로 해시 (책마다 지우기 쉽게)
/// - 청크 키 = sha256(책 키 | 화 번호 | 화 제목 | 원문 해시 | 모델 | 프롬프트 버전 | 용어집 버전)
///   → 원문 · 모델 · 프롬프트 · 용어집 중 하나라도 바뀌면 다른 키라 다시 번역해요
/// - 읽을 때마다 파일 시각을 지금으로 바꿔(LRU) 오래 안 읽은 것부터 지워요
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../manga_translation/translation_settings.dart'
    show translationCacheRoot;

/// 소설 번역 캐시 폴더를 정하는 함수 (테스트에서 바꿔 끼워요).
/// 기본: 만화 번역 캐시 폴더 옆 `novel_translation`
Future<String> Function() novelTranslationCacheRoot =
    defaultNovelTranslationCacheRoot;

Future<String> defaultNovelTranslationCacheRoot() async =>
    p.join(p.dirname(await translationCacheRoot()), 'novel_translation');

String novelBookKey(String bookPath) =>
    sha1.convert(utf8.encode(bookPath)).toString().substring(0, 16);

String novelChunkKey({
  required String bookPath,
  required int chapter,
  required String chapterTitle,
  required String sourceHash,
  required String model,
  required int promptVersion,
  required String glossaryVersion,
}) =>
    sha256
        .convert(utf8.encode([
          novelBookKey(bookPath),
          chapter,
          chapterTitle,
          sourceHash,
          model,
          promptVersion,
          glossaryVersion,
        ].join('|')))
        .toString()
        .substring(0, 32);

class NovelCacheStats {
  final int files;
  final int bytes;
  const NovelCacheStats(this.files, this.bytes);
}

class NovelTranslationCache {
  final Future<String> Function() root;
  NovelTranslationCache({Future<String> Function()? root})
      : root = root ?? (() => novelTranslationCacheRoot());

  Future<File> _file(String bookPath, String key) async =>
      File(p.join(await root(), novelBookKey(bookPath), '$key.json'));

  /// 확정 번역 (단위마다 한 줄). 없거나 깨졌으면 null. 읽으면 LRU 시각을 갱신해요
  Future<List<String>?> read(String bookPath, String key,
      {int? expected}) async {
    final f = await _file(bookPath, key);
    try {
      if (!await f.exists()) return null;
      final j = jsonDecode(await f.readAsString());
      final texts = j is Map ? j['texts'] : null;
      if (texts is! List || texts.any((t) => t is! String || t.isEmpty)) {
        return null;
      }
      if (expected != null && texts.length != expected) return null;
      try {
        await f.setLastModified(DateTime.now());
      } catch (_) {}
      return texts.cast<String>();
    } catch (_) {
      return null;
    }
  }

  /// 확정 번역 저장 (임시 파일에 쓰고 이름 바꾸기: 반쯤 쓴 파일이 남지 않게)
  Future<void> write(String bookPath, String key, List<String> texts,
      {Map<String, Object?> meta = const {}}) async {
    final f = await _file(bookPath, key);
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode({
      'v': 1,
      ...meta,
      'texts': texts,
      'saved_at': DateTime.now().toUtc().toIso8601String(),
    }));
    await tmp.rename(f.path);
  }

  Future<void> remove(String bookPath, String key) async {
    final f = await _file(bookPath, key);
    try {
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// 이 책 번역 모두 지우기
  Future<int> clearBook(String bookPath) async {
    final d = Directory(p.join(await root(), novelBookKey(bookPath)));
    if (!await d.exists()) return 0;
    final n = await d.list().where((e) => e is File).length;
    await d.delete(recursive: true);
    return n;
  }

  /// 소설 번역 캐시 모두 지우기 (만화 번역 캐시는 그대로)
  Future<int> clearAll() async {
    final d = Directory(await root());
    if (!await d.exists()) return 0;
    final n = (await stats()).files;
    await d.delete(recursive: true);
    return n;
  }

  Future<NovelCacheStats> stats() async {
    final d = Directory(await root());
    if (!await d.exists()) return const NovelCacheStats(0, 0);
    var files = 0, bytes = 0;
    await for (final e in d.list(recursive: true)) {
      if (e is File && e.path.endsWith('.json')) {
        files++;
        bytes += await e.length();
      }
    }
    return NovelCacheStats(files, bytes);
  }

  /// 자동 만료: [maxAge]보다 오래 안 읽은 번역 → 지우고, 그래도 [maxBytes]를 넘으면
  /// 오래 안 읽은 것부터(LRU) 지워요. [protectedBooks](지금 보는 책 · 북마크한 책) 번역은 남겨요.
  /// 지운 파일 수를 돌려줘요
  Future<int> prune({
    required Duration maxAge,
    required int maxBytes,
    Set<String> protectedBooks = const {},
    DateTime? now,
  }) async {
    final d = Directory(await root());
    if (!await d.exists()) return 0;
    final keep = {for (final b in protectedBooks) novelBookKey(b)};
    final at = now ?? DateTime.now();
    final items = <(File, DateTime, int, bool)>[];
    await for (final e in d.list(recursive: true)) {
      if (e is! File) continue;
      if (e.path.endsWith('.tmp')) {
        // 쓰다 만 임시 파일
        try {
          await e.delete();
        } catch (_) {}
        continue;
      }
      if (!e.path.endsWith('.json')) continue;
      final st = await e.stat();
      final book = p.basename(p.dirname(e.path));
      items.add((e, st.modified, st.size, keep.contains(book)));
    }
    var removed = 0;
    var total = items.fold<int>(0, (n, x) => n + x.$3);
    final alive = <(File, DateTime, int, bool)>[];
    for (final x in items) {
      if (!x.$4 && at.difference(x.$2) > maxAge) {
        try {
          await x.$1.delete();
          removed++;
          total -= x.$3;
        } catch (_) {}
      } else {
        alive.add(x);
      }
    }
    if (total > maxBytes) {
      alive.sort((a, b) => a.$2.compareTo(b.$2));
      for (final x in alive) {
        if (total <= maxBytes) break;
        if (x.$4) continue;
        try {
          await x.$1.delete();
          removed++;
          total -= x.$3;
        } catch (_) {}
      }
    }
    // 빈 책 폴더 정리
    await for (final e in d.list()) {
      if (e is Directory && await e.list().isEmpty) {
        try {
          await e.delete();
        } catch (_) {}
      }
    }
    return removed;
  }
}
