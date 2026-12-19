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
import 'translation_log.dart';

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
  storage,

  /// 호출 제한(429) — [OnDemandFailure.retryAt]까지 쉬어요
  rateLimited,

  /// 키 · 모델이 틀림 (400 · 401 · 403 · 404)
  engineRejected,

  /// 다른 쪽을 번역하는 중 (한 번에 1장만)
  busy,

  /// 연결 안 됨 · 시간 초과
  network,

  /// 응답을 읽지 못함 (JSON 파싱 실패 · 빈 응답 · 차단)
  badResponse;

  String get message => switch (this) {
        disabled => '실시간 번역이 꺼져 있어요 (설정 > 만화 번역)',
        engineNotConfigured => '번역 엔진이 설정되지 않았어요',
        noImage => '이 쪽의 그림을 읽지 못했어요',
        engineFailed => '번역하지 못했어요. 잠시 뒤 다시 시도해 주세요',
        storage => '번역 결과를 저장하지 못했어요',
        rateLimited => '요청이 많아 잠시 쉬어요 (무료 등급 속도 제한)',
        engineRejected => 'API 키 또는 모델 ID를 확인해 주세요',
        busy => '다른 쪽을 번역하는 중이에요. 끝난 뒤 눌러 주세요',
        network => '연결하지 못했어요 (네트워크 · 시간 초과)',
        badResponse => '응답을 읽지 못했어요',
      };
}

class OnDemandFailure implements Exception {
  final OnDemandErrorCode code;
  final String detail;

  /// [OnDemandErrorCode.rateLimited]일 때 다시 해도 되는 시각
  final DateTime? retryAt;
  const OnDemandFailure(this.code, [this.detail = '', this.retryAt]);

  /// 화면에 보일 문구 (쉬는 중이면 남은 초까지)
  String userMessage(DateTime now) {
    final at = retryAt;
    if (code == OnDemandErrorCode.rateLimited &&
        at != null &&
        at.isAfter(now)) {
      final sec = (at.difference(now).inMilliseconds / 1000).ceil();
      return '${code.message} · $sec초 뒤 다시';
    }
    // HTTP 상태 · 원인을 함께 (예: "API 키 또는 모델 ID를 확인해 주세요 (HTTP 404: …)")
    return detail.isEmpty ? code.message : '${code.message} ($detail)';
  }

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
  final OnDemandTranslator Function() _translatorOf;

  /// 지금 설정의 엔진 (설정을 바꾸면 다음 요청부터 반영)
  OnDemandTranslator get translator => _translatorOf();

  /// 설정의 '실시간 보조 번역' 스위치 (기본 false)
  final bool Function() isEnabled;
  final DateTime Function() now;

  OnDemandService({
    required String cacheRoot,
    OnDemandTranslator? translator,
    OnDemandTranslator Function()? translatorOf,
    required this.isEnabled,
    DateTime Function()? now,
  })  : paths = TranslationCachePaths(cacheRoot),
        _translatorOf = translatorOf ??
            (() => translator ?? const UnconfiguredTranslator()),
        now = now ?? DateTime.now;

  /// 지금 번역 중인 쪽 (한 번에 1장만 — 무료 등급 속도 제한 대비)
  String? _runningKey;
  Future<PageTranslation>? _running;

  /// 429를 받으면 이 시각까지 엔진을 부르지 않아요
  DateTime? cooldownUntil;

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
    bool force = false,
  }) async {
    final key = '${ref.encode()}#$page';
    mtLog('ondemand',
        '요청 $key · 켜짐=${isEnabled()} · 엔진=${translator.label} · 준비=${translator.isConfigured}${force ? ' · 다시 번역' : ''}');
    if (force) {
      final f = paths.onDemand(ref, page);
      if (await f.exists()) await f.delete();
    } else {
      final hit = await cached(ref, page);
      if (hit != null) {
        mtLog('ondemand', '기기 캐시 사용 (엔진 호출 없음) · ${hit.lines.length}줄');
        return hit;
      }
    }
    OnDemandFailure blocked(OnDemandFailure f) {
      mtLog('ondemand', '막힘: ${f.code.name}', error: true);
      return f;
    }

    if (!isEnabled()) {
      throw blocked(const OnDemandFailure(OnDemandErrorCode.disabled));
    }
    if (!translator.isConfigured) {
      throw blocked(
          const OnDemandFailure(OnDemandErrorCode.engineNotConfigured));
    }
    // 같은 쪽을 또 누르면 그 요청을 같이 기다리고, 다른 쪽이면 끝날 때까지 막아요
    if (_running != null) {
      if (_runningKey == key) return _running!;
      throw blocked(const OnDemandFailure(OnDemandErrorCode.busy));
    }
    final until = cooldownUntil;
    if (until != null && now().isBefore(until)) {
      throw blocked(OnDemandFailure(OnDemandErrorCode.rateLimited, '', until));
    }
    _runningKey = key;
    final fut = _run(ref, page, loadImage, rawFile, glossary).whenComplete(() {
      _running = null;
      _runningKey = null; // 지운 Future를 돌려주면 자기 자신을 기다려요
    });
    return _running = fut;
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
      mtLog('ondemand', '그림 읽기 실패: $e', error: true);
      throw OnDemandFailure(OnDemandErrorCode.noImage, '$e');
    }
    if (image == null || image.isEmpty) {
      throw const OnDemandFailure(OnDemandErrorCode.noImage);
    }
    calls++;
    mtLog('ondemand', '엔진 호출 ${page}쪽 · 그림 ${image.length}바이트');
    final translator = this.translator;
    final PageTranslation raw;
    try {
      raw = await translator.translatePage(OnDemandRequest(
          ref: ref, page: page, image: image, rawFile: rawFile, glossary: g));
    } on OnDemandFailure catch (e) {
      if (e.code == OnDemandErrorCode.rateLimited) {
        cooldownUntil = e.retryAt ?? now().add(const Duration(seconds: 60));
      }
      mtLog('ondemand', '실패: ${e.code.name} ${e.detail}', error: true);
      rethrow;
    } catch (e) {
      mtLog('ondemand', '예상 못 한 오류: $e', error: true);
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
      mtLog('ondemand', '저장 실패: ${e.message}', error: true);
      throw OnDemandFailure(OnDemandErrorCode.storage, e.message);
    }
    mtLog('ondemand',
        '저장 ${page}쪽 · ${result.lines.length}줄 (위치 ${result.lines.where((l) => l.box != null).length}개)');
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
