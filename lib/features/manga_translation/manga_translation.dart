/// 뷰어가 쓰는 진입점: 책 하나를 열 때 만드는 번역 세션.
///
/// 순서: 캐시를 바로 보여 줌 → 뒤에서 용어집 · 확정본 동기화 → 바뀌면 다시 그림.
/// 보이는 쪽의 번역은 확정본이 먼저, 확정본에 없는 쪽만 실시간 번역(기기 캐시)을 써요.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'drive_remote_adapter.dart';
import 'manga_sync_service.dart';
import 'models.dart';
import 'ondemand_translator.dart';
import 'translation_log.dart';
import 'translation_settings.dart';

export 'models.dart';
export 'translation_log.dart';
export 'ondemand_translator.dart'
    show
        OnDemandFailure,
        OnDemandErrorCode,
        OnDemandTranslator,
        UnconfiguredTranslator;
export 'bubble_geometry.dart';
export 'translation_settings.dart'
    show TranslationSettings, TranslationOverlayMode, OnDemandEngine;
export 'ui/translation_bottom_sheet.dart';
export 'ui/translation_overlay.dart';
export 'ui/translation_link_dialog.dart';
export 'ui/translation_settings_page.dart';
export 'ui/translation_quick_section.dart';
export 'ui/translation_status_badge.dart';

class TranslationSession extends ChangeNotifier {
  final ChapterRef ref;
  final TranslationSettings settings;
  final OnDemandTranslator? _fixedTranslator;
  final Future<String> Function() _cacheRoot;

  /// 실시간 엔진: 넘겨준 것이 있으면 그것, 없으면 지금 설정(Gemini · 엔진 미설정)
  OnDemandTranslator get translator =>
      _fixedTranslator ?? settings.buildTranslator();
  final RemoteTranslationSource Function() _source;

  /// [cacheRoot] · [source]는 [start]에서 한 번 정해요 (테스트에서 바꿔 끼우기)
  TranslationSession({
    required this.ref,
    TranslationSettings? settings,
    OnDemandTranslator? translator,
    Future<String> Function()? cacheRoot,
    RemoteTranslationSource Function()? source,
  })  : settings = settings ?? TranslationSettings.instance,
        _fixedTranslator = translator,
        _cacheRoot = cacheRoot ?? translationCacheRoot,
        _source = source ??
            (() => (settings ?? TranslationSettings.instance).buildSource());

  /// 지금 설정으로 이 책의 세션을 만들어요. 번역 폴더가 없거나 책을 알아보지 못하면 null.
  static TranslationSession? maybeFor(
    String bookPath,
    String title, {
    TranslationSettings? settings,
    Future<String> Function()? cacheRoot,
    OnDemandTranslator? translator,
  }) {
    final s = settings ?? TranslationSettings.instance;
    if (!s.wantsSession) {
      mtLog('session', '세션 없음: 번역 폴더도 실시간 보조 번역도 꺼져 있어요');
      return null;
    }
    // 번역 폴더의 화로 알아보고, 못 알아보면(또는 폴더가 없으면) 실시간 번역용 기기 전용 키로
    final known = s.refFor(bookPath, title); // 직접 연결 · 경로 추정
    final ref = known ?? (s.onDemand ? s.localRefFor(bookPath, title) : null);
    if (ref == null) {
      mtLog('session', '세션 없음: "$title"의 시리즈/화를 알아보지 못했어요 (번역 버튼에서 직접 연결)');
      return null;
    }
    mtLog(
        'session',
        '세션: $ref · 원격=${s.isConfigured ? (s.remoteEnabled ? s.source.label : '꺼짐') : '없음'}'
            ' · 실시간=${s.onDemandBlockReason() ?? '준비됨 (${s.geminiModel})'}');
    return TranslationSession(
        ref: ref, settings: s, translator: translator, cacheRoot: cacheRoot);
  }

  MangaSyncService? _sync;
  OnDemandService? _od;

  /// [start] 뒤에 생겨요
  MangaSyncService? get sync => _sync;
  OnDemandService? get onDemand => _od;

  /// 화면에 쓰는 확정본 (out/ 에 meta/ 의 좌표를 같은 id로 붙인 것)
  ChapterTranslation? chapter;
  ChapterTranslation? _out, _meta;
  Glossary? glossary;
  final Map<int, PageTranslation> _onDemandPages = {};

  bool syncing = false;
  RemoteFailure? lastError;
  SyncStatus? lastStatus;
  GlossaryDiff? glossaryDiff;
  bool _disposed = false;

  bool get overlayOn => settings.overlay;
  Future<void> setOverlay(bool v) => settings.update((s) => s.overlay = v);

  /// 캐시 → 동기화
  Future<void> start() async {
    final root = await _cacheRoot();
    final sync = _sync = MangaSyncService(source: _source(), cacheRoot: root);
    _od = OnDemandService(
        cacheRoot: root,
        translatorOf: () => translator,
        isEnabled: () => settings.onDemand);
    await sync.sweepTemp();
    _out = await sync.cachedChapter(ref);
    _meta = await sync.cachedMeta(ref);
    chapter = _out?.mergeBoxesFrom(_meta);
    glossary = await sync.cachedGlossary(ref.series);
    _notify();
    await refresh();
  }

  Future<void> refresh() async {
    final sync = _sync;
    if (sync == null || syncing || _disposed) return;
    if (sync.source is UnconfiguredSource) {
      // 번역 폴더 없이 실시간 번역만: 원격 호출 · 오류 없이
      _notify();
      return;
    }
    if (!settings.remoteEnabled) {
      // Drive 연동 꺼짐: 원격은 부르지 않고 저장된 번역만
      mtLog('session', 'Drive 연동 꺼짐 · 저장된 번역만 써요');
      _notify();
      return;
    }
    syncing = true;
    _notify();
    try {
      final g = await sync.syncGlossary(ref.series);
      glossary = g.value ?? glossary;
      glossaryDiff = g.diff;
      final c = await sync.syncChapter(ref);
      _out = c.value ?? _out;
      // meta/chapter_N.json 은 좌표를 얻으려고 읽기만 해요 (없어도 괜찮아요)
      final m = await sync.syncMeta(ref);
      _meta = m.value ?? _meta;
      chapter = _out?.mergeBoxesFrom(_meta);
      lastStatus = c.status;
      lastError = c.error ?? g.error;
    } finally {
      syncing = false;
      _notify();
    }
  }

  /// 확정본에서 이 쪽 찾기 (파일 이름이 먼저, 없으면 쪽 번호)
  PageTranslation? confirmedFor(int index, {String? fileName}) {
    final c = chapter;
    if (c == null) return null;
    final byFile = fileName == null ? null : c.pageByFile(fileName);
    final pt = byFile ?? c.pageAt(index + 1);
    return pt == null || pt.isEmpty ? null : pt;
  }

  /// 보여 줄 번역: 확정본 → 실시간(기기 캐시)
  PageTranslation? pageFor(int index, {String? fileName}) =>
      confirmedFor(index, fileName: fileName) ?? _onDemandPages[index + 1];

  /// 확정본이 없는 쪽에서만 실시간 번역 버튼을 보여요
  bool canAskOnDemand(int index, {String? fileName}) =>
      confirmedFor(index, fileName: fileName) == null;

  bool get onDemandEnabled => settings.onDemand;
  bool get engineConfigured => translator.isConfigured;
  String get engineLabel => translator.label;

  /// 화면에 보인 쪽의 실시간 캐시를 미리 읽어 둬요 (엔진은 부르지 않음)
  Future<void> preloadOnDemand(int index) async {
    final page = index + 1;
    final od = _od;
    if (od == null || _onDemandPages.containsKey(page)) return;
    final hit = await od.cached(ref, page);
    if (hit != null) {
      _onDemandPages[page] = hit;
      _notify();
    }
  }

  /// 수동 1장 요청
  Future<PageTranslation> requestOnDemand(int index,
      {required Future<Uint8List?> Function() loadImage,
      String fileName = '',
      bool force = false}) async {
    final od = _od;
    if (od == null) {
      mtLog('session', '세션이 아직 준비 중이라 요청하지 못했어요', error: true);
      throw const OnDemandFailure(OnDemandErrorCode.storage, '번역 세션 준비 중');
    }
    final PageTranslation pt;
    requesting.add(index);
    _notify();
    try {
      pt = await od.request(
        ref: ref,
        page: index + 1,
        loadImage: loadImage,
        rawFile: fileName,
        glossary: glossary,
        force: force,
      );
    } on OnDemandFailure catch (e) {
      lastOnDemandFailure = e;
      rethrow;
    } finally {
      requesting.remove(index);
      _notify();
    }
    lastOnDemandFailure = null;
    // 시트 · 그림 위 오버레이가 바로 다시 그려지게
    _onDemandPages[index + 1] = pt;
    _notify();
    return pt;
  }

  /// 지금 실시간 번역을 보내는 중인 쪽 (0부터)
  final Set<int> requesting = {};

  /// 마지막 실시간 번역 실패 (성공하면 지워요) — 상단 상태 배지용
  OnDemandFailure? lastOnDemandFailure;

  /// 상단 띠에 1줄로 보일 짧은 상태. 보일 것이 없거나 번역 보기가 꺼져 있으면 null
  TranslationStatus? statusFor(List<int> indexes, {DateTime? now}) {
    if (requesting.isNotEmpty) {
      return const TranslationStatus('번역 중…', TranslationStatusTarget.sheet);
    }
    if (!settings.overlay) return null;
    final t = now ?? DateTime.now();
    final until = _od?.cooldownUntil;
    if (until != null && t.isBefore(until)) {
      return const TranslationStatus('429', TranslationStatusTarget.sheet,
          error: true);
    }
    final f = lastOnDemandFailure;
    if (f != null) {
      final http = RegExp(r'HTTP \d{3}').firstMatch(f.detail)?.group(0);
      final label = switch (f.code) {
        OnDemandErrorCode.rateLimited => '429',
        OnDemandErrorCode.engineRejected => http ?? '키 · 모델 확인',
        OnDemandErrorCode.network => '네트워크',
        OnDemandErrorCode.badResponse => '응답 오류',
        OnDemandErrorCode.engineFailed => http ?? '번역 실패',
        OnDemandErrorCode.disabled ||
        OnDemandErrorCode.engineNotConfigured =>
          null,
        _ => '번역 실패',
      };
      if (label != null) {
        return TranslationStatus(label, TranslationStatusTarget.sheet,
            error: true);
      }
    }
    if (settings.remoteEnabled && lastError != null) {
      return const TranslationStatus('동기화 오류', TranslationStatusTarget.settings,
          error: true);
    }
    for (final i in indexes) {
      if (pageFor(i)?.isOnDemand == true) {
        return const TranslationStatus(
            '실시간 · 미확정', TranslationStatusTarget.sheet);
      }
    }
    return null;
  }

  /// 이 쪽에 저장된 실시간 번역이 있는지 (다시 번역 버튼용)
  bool hasOnDemand(int index) => _onDemandPages.containsKey(index + 1);

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// 상단 상태 배지를 눌렀을 때 갈 곳
enum TranslationStatusTarget { sheet, settings }

class TranslationStatus {
  final String label;
  final TranslationStatusTarget target;
  final bool error;
  const TranslationStatus(this.label, this.target, {this.error = false});
}
