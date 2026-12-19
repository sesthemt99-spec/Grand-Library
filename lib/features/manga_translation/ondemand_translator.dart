/// 실시간 보조 번역 (기본 꺼짐 · 수동으로 1장씩).
///
/// - 확정본(`out/`)에 없는 쪽만, 사용자가 버튼을 눌렀을 때 그 1장만 요청해요
/// - 결과는 `ondemand_cache/<시리즈>_<화>_p<쪽>.json`에 `status: "ondemand"`로 **기기에만** 저장해요
///   (Drive로 올리지 않아요 — 이 파일에는 원격 참조가 아예 없어요)
/// - 같은 쪽은 캐시가 있으면 다시 부르지 않고, 동시에 눌러도 한 번만 불러요
/// - 엔진은 [OnDemandTranslator]로 바꿔 끼워요. 지금은 [UnconfiguredTranslator](엔진 미설정)만 있어요
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'manga_sync_service.dart';
import 'models.dart';

enum OnDemandErrorCode {
  /// 설정에서 꺼져 있음 (기본)
  disabled,

  /// 엔진이 설정되지 않음
  engineNotConfigured,

  /// 원본 그림을 읽지 못함
  noImage,

  /// 엔진 호출 실패
  engineFailed,

  /// 캐시에 쓰지 못함
  storage;

  String get message => switch (this) {
        disabled => '실시간 번역이 꺼져 있어요 (설정 > 만화 번역)',
        engineNotConfigured => '번역 엔진이 설정되지 않았어요',
        noImage => '이 쪽의 그림을 읽지 못했어요',
        engineFailed => '번역하지 못했어요. 잠시 뒤 다시 시도해 주세요',
        storage => '번역 결과를 저장하지 못했어요',
      };
}

class OnDemandFailure implements Exception {
  final OnDemandErrorCode code;
  final String detail;
  const OnDemandFailure(this.code, [this.detail = '']);
  @override
  String toString() =>
      'OnDemandFailure(${code.name}${detail.isEmpty ? '' : ': $detail'})';
}

/// 엔진에 넘기는 요청 1장
class OnDemandRequest {
  final ChapterRef ref;

  /// 1부터 시작
  final int page;
  final String rawFile;
  final Uint8List image;

  /// 시리즈 용어집 (있으면 엔진이 용어를 맞춰요)
  final Glossary? glossary;
  const OnDemandRequest({
    required this.ref,
    required this.page,
    required this.image,
    this.rawFile = '',
    this.glossary,
  });
}

/// 번역 엔진 인터페이스
abstract class OnDemandTranslator {
  /// 설정 화면에 보일 이름
  String get label;

  /// 쓸 준비가 됐는지 (키 · 모델 설정)
  bool get isConfigured;

  /// 한 장 번역. [OnDemandFailure]를 던질 수 있어요
  Future<PageTranslation> translatePage(OnDemandRequest request);
}

/// 엔진 미설정 상태 (기본). 부르면 항상 [OnDemandErrorCode.engineNotConfigured]
class UnconfiguredTranslator implements OnDemandTranslator {
  const UnconfiguredTranslator();
  @override
  String get label => '엔진 미설정';
  @override
  bool get isConfigured => false;
  @override
  Future<PageTranslation> translatePage(OnDemandRequest request) async =>
      throw const OnDemandFailure(OnDemandErrorCode.engineNotConfigured);
}

class OnDemandService {
  final TranslationCachePaths paths;
  final OnDemandTranslator translator;

  /// 설정의 '실시간 보조 번역' 스위치 (기본 false)
  final bool Function() isEnabled;
  final DateTime Function() now;

  OnDemandService({
    required String cacheRoot,
    required this.translator,
    required this.isEnabled,
    DateTime Function()? now,
  })  : paths = TranslationCachePaths(cacheRoot),
        now = now ?? DateTime.now;

  final Map<String, Future<PageTranslation>> _inflight = {};

  /// 엔진을 실제로 부른 횟수 (테스트 · 진단용)
  int calls = 0;

  bool get canRequest => isEnabled() && translator.isConfigured;

  /// 저장된 실시간 번역 (네트워크 · 엔진 없이)
  Future<PageTranslation?> cached(ChapterRef ref, int page) async {
    final f = paths.onDemand(ref, page);
    try {
      if (!await f.exists()) return null;
      final d = jsonDecode(await f.readAsString());
      if (d is! Map) return null;
      final pt = PageTranslation.fromJson(d.cast<String, dynamic>());
      // 저장본은 언제나 '실시간' 표시
      return pt.isOnDemand ? pt : pt.copyWith(status: statusOnDemand);
    } catch (_) {
      return null;
    }
  }

  /// 한 장 요청. 캐시가 있으면 엔진을 부르지 않아요.
  Future<PageTranslation> request({
    required ChapterRef ref,
    required int page,
    required Future<Uint8List?> Function() loadImage,
    String rawFile = '',
    Glossary? glossary,
  }) async {
    final hit = await cached(ref, page);
    if (hit != null) return hit;
    if (!isEnabled()) throw const OnDemandFailure(OnDemandErrorCode.disabled);
    if (!translator.isConfigured) {
      throw const OnDemandFailure(OnDemandErrorCode.engineNotConfigured);
    }
    final key = '${ref.encode()}#$page';
    final running = _inflight[key];
    if (running != null) return running;
    final fut = _run(ref, page, loadImage, rawFile, glossary).whenComplete(() {
      _inflight.remove(key); // 지운 Future를 돌려주면 자기 자신을 기다려요
    });
    return _inflight[key] = fut;
  }

  Future<PageTranslation> _run(
      ChapterRef ref,
      int page,
      Future<Uint8List?> Function() loadImage,
      String rawFile,
      Glossary? g) async {
    final Uint8List? image;
    try {
      image = await loadImage();
    } catch (e) {
      throw OnDemandFailure(OnDemandErrorCode.noImage, '$e');
    }
    if (image == null || image.isEmpty) {
      throw const OnDemandFailure(OnDemandErrorCode.noImage);
    }
    calls++;
    final PageTranslation raw;
    try {
      raw = await translator.translatePage(OnDemandRequest(
          ref: ref, page: page, image: image, rawFile: rawFile, glossary: g));
    } on OnDemandFailure {
      rethrow;
    } catch (e) {
      throw OnDemandFailure(OnDemandErrorCode.engineFailed, '$e');
    }
    final result = PageTranslation(
      page: page,
      rawFile: raw.rawFile.isEmpty ? rawFile : raw.rawFile,
      status: statusOnDemand,
      lines: raw.lines,
      note: raw.note.isEmpty ? '${translator.label} 실시간 번역 · 미확정' : raw.note,
      createdAt: now(),
    );
    try {
      await writeAtomic(
          paths.onDemand(ref, page), utf8.encode(jsonEncode(result.toJson())));
    } on FileSystemException catch (e) {
      throw OnDemandFailure(OnDemandErrorCode.storage, e.message);
    }
    return result;
  }

  /// 이 화의 실시간 번역 캐시 지우기 (기기에서만)
  Future<int> clear(ChapterRef ref) async {
    final dir = paths.onDemandDir;
    if (!await dir.exists()) return 0;
    final prefix = '${safeName(ref.series)}_${ref.chapter}_p';
    var n = 0;
    await for (final e in dir.list()) {
      if (e is File && e.uri.pathSegments.last.startsWith(prefix)) {
        await e.delete();
        n++;
      }
    }
    return n;
  }
}
