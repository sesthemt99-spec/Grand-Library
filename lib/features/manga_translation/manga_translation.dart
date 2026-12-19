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
    if (!s.isConfigured) return null;
    final ref = s.refFor(bookPath, title);
    if (ref == null) return null;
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
    final pt = await od.request(
      ref: ref,
      page: index + 1,
      loadImage: loadImage,
      rawFile: fileName,
      glossary: glossary,
      force: force,
    );
    // 시트 · 그림 위 오버레이가 바로 다시 그려지게
    _onDemandPages[index + 1] = pt;
    _notify();
    return pt;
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
