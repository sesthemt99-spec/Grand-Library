import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';

import '../assist/assist_overlay.dart';
import '../assist/display_filter.dart';
import '../models.dart';
import '../novel/novel_reader_screen.dart';
import '../novel/novel_settings.dart';
import '../reader/reader_settings.dart';
import '../reader/tap_zones.dart';
import '../store.dart';
import 'adblock_rules_sheet.dart';
import 'viewer_bar_widgets.dart';
import '../web/adblock.dart';
import '../web/adblock_store.dart';
import '../web/bar_auto_hide.dart';
import '../web/fixed_bottom.dart';
import '../web/history_nav.dart';
import '../web/novel_extract.dart';
import '../web/security_check.dart';
import '../web/url_utils.dart';
import '../web/web_page_turn.dart';

/// 각 서비스의 공식 웹사이트를 앱 안에서 여는 뷰어.
/// 로그인 쿠키는 기기에 유지되므로 한 번 로그인하면 계속 유지돼요.
class ViewerScreen extends StatefulWidget {
  final AppStore store;
  final Site site;
  final String initialUrl;

  /// 뷰어를 연 앱 화면 이름 (예: '서비스 목록', '북마크'). '돌아가기' 버튼 이름에 써요.
  final String? returnLabel;

  const ViewerScreen({
    super.key,
    required this.store,
    required this.site,
    required this.initialUrl,
    this.returnLabel,
  });

  @override
  State<ViewerScreen> createState() => _ViewerScreenState();
}

class _ViewerScreenState extends State<ViewerScreen> {
  InAppWebViewController? _c;
  late String _url;
  String _title = '';
  double _progress = 0;
  bool _immersive = false;
  bool _canBack = false;
  bool _canFwd = false;
  Timer? _autoScroll; // 읽기 보조: 자동 스크롤

  ReaderSettings get rs => ReaderSettings.instance;

  // 웹 페이지를 JS로 조금씩 내립니다. (사이트 내용은 건드리지 않고 스크롤만)
  void _toggleAutoScroll() {
    if (_autoScroll != null) {
      _autoScroll!.cancel();
      setState(() => _autoScroll = null);
      return;
    }
    if (_turnTimer != null) _stopTurn(); // 자동 넘기기와 동시에 돌지 않게
    const tick = Duration(milliseconds: 50);
    _autoScroll = Timer.periodic(tick, (_) {
      final px = ReaderSettings.instance.autoScrollSpeed * 0.05;
      _c?.evaluateJavascript(source: 'window.scrollBy(0, $px)');
    });
    setState(() {});
  }

  // ---------- 자동 앞장/뒷장 넘기기: 화면(뷰포트) 높이 단위 스크롤 ----------
  // 이미지 뷰어와 같은 설정(방향 · 간격 · 반복)을 함께 씁니다.
  Timer? _turnTimer;
  int _turnElapsedMs = 0;
  double _turnProgress = 0;
  bool _turnBusy = false;
  static const _turnTickMs = 100;

  bool get _forward => rs.autoTurnDirection == AutoTurnDirection.forward;

  void _toggleTurn() => _turnTimer != null ? _stopTurn() : _startTurn();

  void _startTurn() {
    if (_autoScroll != null) {
      _autoScroll!.cancel(); // 자동 스크롤과 동시에 돌지 않게
      _autoScroll = null;
    }
    _turnElapsedMs = 0;
    _turnProgress = 0;
    _turnTimer = Timer.periodic(
        const Duration(milliseconds: _turnTickMs), (_) => _onTurnTick());
    setState(() {});
  }

  void _stopTurn() {
    _turnTimer?.cancel();
    _turnTimer = null;
    _turnProgress = 0;
    if (mounted) setState(() {});
  }

  void _onTurnTick() {
    // 페이지를 불러오는 중이거나 한 번 넘기는 중이면 기다려요
    if (_progress < 1 || _turnBusy) return;
    final total = rs.autoTurnSeconds * 1000;
    _turnElapsedMs += _turnTickMs;
    if (_turnElapsedMs < total) {
      setState(() => _turnProgress = _turnElapsedMs / total);
      return;
    }
    _turnElapsedMs = 0;
    setState(() => _turnProgress = 0);
    _turnOnce();
  }

  /// 지금 화면에서 한 화면만큼 아래(앞장)/위(뒷장)로
  /// [manual]: 터치존 · 버튼으로 직접 넘김 (끝에서 반복하지 않음)
  Future<void> _turnOnce({bool? forward, bool manual = false}) async {
    final c = _c;
    if (c == null) return;
    _turnBusy = true;
    try {
      final m = parseScrollMetrics(
          await c.evaluateJavascript(source: webScrollMetricsJs));
      if (m == null) return;
      final target = webPageTurnTarget(
        top: m.top,
        maxTop: m.max,
        viewport: m.viewport,
        forward: forward ?? _forward,
        loop: !manual && rs.autoTurnLoop,
      );
      if (target == null) {
        if (forward == null && _turnTimer != null) {
          _stopTurn();
          _toast(
              _forward ? '페이지 맨 아래라 자동 넘기기를 멈췄어요.' : '페이지 맨 위라 자동 넘기기를 멈췄어요.');
        }
        return;
      }
      await c.evaluateJavascript(source: webScrollToJs(target));
    } catch (_) {
      // 페이지가 바뀌는 중 등: 다음 차례에 다시 시도
    } finally {
      _turnBusy = false;
    }
  }

  void _flipTurnDirection() {
    rs.update((s) => s.autoTurnDirection =
        _forward ? AutoTurnDirection.backward : AutoTurnDirection.forward);
    _turnElapsedMs = 0;
  }

  void _stepTurnSeconds(int dir) {
    final cur = rs.autoTurnSeconds;
    final next = dir > 0
        ? autoTurnPresets.firstWhere((p) => p > cur,
            orElse: () => autoTurnPresets.last)
        : autoTurnPresets.lastWhere((p) => p < cur,
            orElse: () => autoTurnPresets.first);
    rs.update((s) => s.autoTurnSeconds = next);
    _turnElapsedMs = 0;
  }

  void _onSettings() {
    _applyPageSettings();
    if (mounted) setState(() {});
  }

  // ---------- 화면 필터 · 터치존 (웹 페이지 안에 적용) ----------
  /// 웹뷰는 Flutter 색 필터가 먹지 않아서, 반전·대비는 CSS로 넣고
  /// 색온도·어둡게는 위에 겹치는 막(NightFilterOverlay)으로 해요.
  String? _lastFilterJs;
  bool? _lastZonesOn;

  void _applyPageSettings({bool force = false}) {
    final c = _c;
    if (c == null) return;
    final js = webFilterJs(invert: rs.invert, contrast: rs.contrast);
    if (force || js != _lastFilterJs) {
      _lastFilterJs = js;
      c.evaluateJavascript(source: js).catchError((_) => null);
    }
    if (force || rs.webTapZones != _lastZonesOn) {
      _lastZonesOn = rs.webTapZones;
      c
          .evaluateJavascript(
              source: 'window.__toonhubZonesOn = ${rs.webTapZones};')
          .catchError((_) => null);
    }
  }

  /// 페이지 안 클릭 → 터치존 (링크 · 버튼 · 입력칸 · 글자 선택은 제외)
  static const _tapZoneJs = r'''
(function(){
  if (window.__toonhubTapZones) return; window.__toonhubTapZones = 1;
  document.addEventListener('click', function(e){
    if (!window.__toonhubZonesOn) return;
    var t = e.target;
    if (t && t.closest && t.closest('a,button,input,textarea,select,label,summary,video,audio,iframe,[role=button],[role=link],[onclick],[contenteditable=""],[contenteditable=true]')) return;
    var sel = window.getSelection ? String(window.getSelection()) : '';
    if (sel) return;
    if (window.flutter_inappwebview) {
      window.flutter_inappwebview.callHandler('toonhubTap',
        e.clientX / window.innerWidth, e.clientY / window.innerHeight);
    }
  }, true);
})();
''';

  void _onPageTap(List<dynamic> args) {
    if (!rs.webTapZones || args.length < 2) return;
    final fx = (args[0] as num).toDouble(), fy = (args[1] as num).toDouble();
    final a = tapActionFor(rs.tapZoneActions, tapZoneAt(fx, fy));
    switch (a) {
      case TapAction.none:
        return;
      case TapAction.nextPage:
      case TapAction.screenDown:
        _turnOnce(forward: true, manual: true);
      case TapAction.prevPage:
      case TapAction.screenUp:
        _turnOnce(forward: false, manual: true);
      case TapAction.toggleMenu:
        _setImmersive(!_immersive);
    }
  }

  // ---------- 키보드 · 마우스 ----------
  void _scrollBy(double fraction) => _c
      ?.evaluateJavascript(
          source: '(function(){var el = window.__toonhubScroller || '
              'document.scrollingElement || document.documentElement; '
              'el.scrollBy({top: ${fraction.toStringAsFixed(3)} * '
              '(el === document.scrollingElement || el === document.documentElement '
              '? window.innerHeight : el.clientHeight), behavior: "smooth"});})()')
      .catchError((_) => null);

  // ---------- 하단 바 자동 숨김 ----------
  final _autoHide = BarAutoHide();
  bool get _barVisible => _autoHide.visible;

  void _showBar() {
    if (_autoHide.show() && mounted) setState(() {});
  }

  /// 페이지 스크롤 보고 (glScroll): [CSS px 거리, 맨 위, 페이지 폭, 확대 배율]
  void _onPageScroll(List<dynamic> args) {
    if (args.length < 4 || _immersive) return;
    final dy = cssToDp((args[0] as num).toDouble(),
        pageWidth: (args[2] as num).toDouble(),
        scale: (args[3] as num).toDouble(),
        viewWidth: _webArea.width);
    if (_autoHide.onScroll(dy, atTop: args[1] == true) && mounted) {
      setState(() {});
    }
  }

  /// 탭(누르고 거의 안 움직이고 뗌) → 하단 바 다시 보이기
  ({Offset at, DateTime t})? _tapDown;

  void _onPointerUp(PointerUpEvent e) {
    final d = _tapDown;
    _tapDown = null;
    if (d == null || _barVisible) return;
    if ((e.position - d.at).distance < 18 &&
        DateTime.now().difference(d.t) < const Duration(milliseconds: 400)) {
      _showBar();
    }
  }

  void _onPointerDown(PointerDownEvent e) {
    if (e.kind != PointerDeviceKind.mouse) {
      _tapDown = (at: e.position, t: DateTime.now());
      return;
    }
    if (e.buttons & kBackMouseButton != 0) _webBack();
    if (e.buttons & kForwardMouseButton != 0) _webForward();
  }

  AppStore get store => widget.store;

  bool get _isMobile =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static const _webSchemes = {
    'http',
    'https',
    'about',
    'data',
    'javascript',
    'blob',
    'file'
  };

  // ---------- PC 버전 보기 ----------
  /// PC 보기용 UA. 기기 웹뷰의 실제 Chrome 버전으로 만들어요 (initState에서 준비).
  static String? _cachedDesktopUA;
  String? _desktopUA = _cachedDesktopUA;

  Future<void> _prepareDesktopUA() async {
    if (_desktopUA != null) return;
    var ua = '';
    try {
      ua = await InAppWebViewController.getDefaultUserAgent();
    } catch (_) {}
    _cachedDesktopUA = desktopUserAgentFrom(ua);
    if (mounted) setState(() => _desktopUA = _cachedDesktopUA);
  }

  /// 애플 기기는 http 연결을 막으므로(ATS) https로 올려서 엽니다.
  /// 안드로이드·Windows는 http를 그대로 열어요 (https가 없는 주소가 404 나지 않게).
  bool get _mustUpgradeHttp =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  late bool _desktop;
  late String _startUrl;

  bool get _isTablet {
    final v = WidgetsBinding.instance.platformDispatcher.views.first;
    final s = v.physicalSize / v.devicePixelRatio;
    return s.shortestSide >= 600;
  }

  /// PC 보기 주소: 첫 화면일 때만 m.을 떼고, 나머지는 사이트의 리다이렉트에 맡김
  String _desktopUrl(String url) => desktopUrlFor(url);

  /// 이어보기·기록 저장 (로그인 콜백, 다른 도메인 주소는 저장하지 않음)
  void _record() {
    // 'Just a moment…' 같은 보안 확인 화면은 기록 · 이어보기에 남기지 않아요
    if (_securityCheck || looksLikeSecurityCheckTitle(_title)) return;
    if (isResumableUrl(widget.site.url, _url) &&
        !_skipKeys.contains(historyKey(_url))) {
      store.recordVisit(widget.site.id, _title, _url);
      // 북마크한 작품의 회차면 '마지막 본 화 · 읽은 시각' 갱신
      store.updateProgress(widget.site.id, _url, _title);
    }
  }

  @override
  void initState() {
    super.initState();
    _desktop = _isMobile && (store.desktopPref[widget.site.id] ?? _isTablet);
    // 저장된 주소가 깨졌거나(호스트 없음) 다른 도메인이면 서비스 첫 화면으로
    final init = Uri.tryParse(widget.initialUrl);
    final start = (init != null &&
            init.host.isNotEmpty &&
            (init.scheme == 'https' || init.scheme == 'http'))
        ? widget.initialUrl
        : widget.site.url;
    _startUrl = _desktop ? _desktopUrl(start) : start;
    _url = _startUrl;
    _prepareDesktopUA();
    rs.addListener(_onSettings);
    AdBlockStore.instance.addListener(_onAdblockChanged);
  }

  // ---------- 광고 차단 · 우회 ----------
  /// '일시 우회'를 켠 페이지 (그 페이지에서만 차단 끔)
  String? _bypassKey;
  bool get _bypassOnce => _bypassKey != null && _bypassKey == historyKey(_url);
  int _blockedCount = 0;

  /// 최근에 막은 것 (⋮ > 막은 기록). 무엇이 막혔고 무엇이 안 막혔는지 확인용
  final List<(DateTime, String)> _blockLog = [];

  // ---------- 깨진 주소 건너뛰기 · 안전 복구 ----------
  /// 404 · 광고 · 차단으로 끼어든 주소 (뒤로/앞으로 · 목록 복귀 · 이어보기에서 건너뜀)
  final Set<String> _bad = {};

  /// 잘 열렸던 주소 (다시 열 때 404면 일회용 중간 주소로 보고 복구)
  final Set<String> _okKeys = {};
  DateTime? _backIntentAt;
  final _recoverGuard = RedirectGuard(windowMs: 10000, maxReturns: 3);

  Set<String> get _skipKeys => {..._bouncers, ..._bad};

  int get _msSinceBackIntent => _backIntentAt == null
      ? -1
      : DateTime.now().difference(_backIntentAt!).inMilliseconds;

  /// 깨진 주소를 건너뛰고 가장 가까운 정상 페이지(없으면 마지막 정상 페이지 → 첫 화면)로
  Future<void> _recover(String badUrl, String why) async {
    final c = _c;
    if (c == null) return;
    _bad.add(historyKey(badUrl));
    if (store.lastUrl[widget.site.id] == badUrl) {
      store.forgetLastUrl(widget.site.id);
    }
    store.removeHistoryUrl(badUrl);
    if (!_recoverGuard.tryReturn(DateTime.now().millisecondsSinceEpoch)) {
      _log('복구가 반복돼서 멈춤: $badUrl');
      _toastHome('$why 복구가 반복돼서 멈췄어요.');
      return;
    }
    await c.stopLoading(); // 깨진 페이지가 기록에 들어가기 전이면 여기서 멈춤
    final h = await _history();
    final dest = recoveryDestination(
      urls: h?.urls ?? const [],
      current: h?.current ?? -1,
      lastGood: _lastGoodUrl,
      home: widget.site.url,
      badUrl: badUrl,
    );
    if (dest.steps == 0) {
      // 지금 위치가 이미 정상 페이지: 움직이지 않음
    } else if (dest.steps != null) {
      await c.goBackOrForward(steps: dest.steps!);
    } else {
      await c.loadUrl(urlRequest: URLRequest(url: WebUri(dest.url!)));
    }
    _log('$why → 정상 페이지로 복구 (${Uri.tryParse(badUrl)?.host ?? badUrl})');
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          duration: const Duration(seconds: 4),
          content: Text(
              dest.steps == 0 ? '$why 이 페이지에 머물렀어요.' : '$why 바로 앞 페이지로 돌아왔어요.'),
          action: SnackBarAction(
            label: '첫 화면',
            onPressed: () =>
                c.loadUrl(urlRequest: URLRequest(url: WebUri(widget.site.url))),
          ),
        ));
    }
  }

  void _toastHome(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(msg),
        action: SnackBarAction(
          label: '첫 화면',
          onPressed: () =>
              _c?.loadUrl(urlRequest: URLRequest(url: WebUri(widget.site.url))),
        ),
      ));
  }

  void _log(String what) {
    _blockLog.insert(0, (DateTime.now(), what));
    if (_blockLog.length > 50) _blockLog.removeLast();
  }

  final _guard = RedirectGuard();
  String _lastGoodUrl = '';
  String? _appliedSig;
  String? _allowOnceKey; // 사용자가 '열기'로 허용한 주소 (한 번)

  // ---------- JS 대화상자 (alert · confirm · prompt · 나가기 확인) ----------
  final _dialogGuard = DialogGuard();
  String? _dialogAllowKey; // '이 페이지 허용'을 누른 페이지

  /// 막으면 true. 막을 땐 알림에 '이 페이지 허용'을 붙여요.
  /// 이 페이지에 광고 차단 기능이 켜져 있는지 (우회 강도와 별개, 일시 우회면 꺼짐)
  bool _featureOn(String url) => AdBlockStore.instance.config.featureOnFor(url,
      bypassOnce: _bypassKey != null && _bypassKey == historyKey(url));

  bool _blockDialog(
      JsDialogKind kind, String message, WebUri? frameUrl, bool? isMainFrame) {
    if (_dialogAllowKey == historyKey(_url)) return false;
    final store = AdBlockStore.instance;
    try {
      return _decideDialog(kind, message, frameUrl, isMainFrame, store);
    } catch (_) {
      // 판단 중 오류가 나도 '모두 막기'면 막아요 (네이티브 창이 새지 않게)
      return store.config.dialogMode == DialogMode.all && _featureOn(_url);
    }
  }

  bool _decideDialog(JsDialogKind kind, String message, WebUri? frameUrl,
      bool? isMainFrame, AdBlockStore store) {
    final block = shouldBlockDialog(
      blockAllApplies: _featureOn(_url),
      kind: kind,
      message: message,
      frameUrl: frameUrl?.toString() ?? '',
      pageUrl: _url,
      isMainFrame: isMainFrame,
      policy: _policyFor(_url),
      mode: store.config.dialogMode,
      recentCount: _dialogGuard.record(DateTime.now().millisecondsSinceEpoch),
    );
    if (block) {
      _blockedCount++;
      _log('알림창(${kind.name}) 막음: '
          '${message.trim().isEmpty ? '(빈 메시지)' : message.trim()}'
          '${frameUrl == null ? '' : ' · ${frameUrl.host}'}');
      if (mounted) {
        final shown = message.trim().isEmpty
            ? '(빈 메시지)'
            : message.trim().length > 40
                ? '${message.trim().substring(0, 40)}…'
                : message.trim();
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(
            duration: const Duration(seconds: 5),
            content: Text('대화상자를 막았어요: $shown'),
            action: SnackBarAction(
              label: '이 페이지 허용',
              onPressed: () {
                _dialogAllowKey = historyKey(_url);
                _onAdblockChanged(); // 페이지 안 막기도 바로 풀기
              },
            ),
          ));
      }
    }
    return block;
  }

  Future<JsAlertResponse?> _onJsAlert(
      InAppWebViewController c, JsAlertRequest r) async {
    if (_blockDialog(
        JsDialogKind.alert, r.message ?? '', r.url, r.isMainFrame)) {
      return JsAlertResponse(
          handledByClient: true, action: JsAlertResponseAction.CONFIRM);
    }
    return null; // 기본 대화상자 보이기
  }

  Future<JsConfirmResponse?> _onJsConfirm(
      InAppWebViewController c, JsConfirmRequest r) async {
    if (_blockDialog(
        JsDialogKind.confirm, r.message ?? '', r.url, r.isMainFrame)) {
      // 광고 confirm은 '취소'로 닫아요 (확인을 눌러 이동하지 않게)
      return JsConfirmResponse(
          handledByClient: true, action: JsConfirmResponseAction.CANCEL);
    }
    return null;
  }

  Future<JsPromptResponse?> _onJsPrompt(
      InAppWebViewController c, JsPromptRequest r) async {
    if (_blockDialog(
        JsDialogKind.prompt, r.message ?? '', r.url, r.isMainFrame)) {
      return JsPromptResponse(
          handledByClient: true, action: JsPromptResponseAction.CANCEL);
    }
    return null;
  }

  Future<JsBeforeUnloadResponse?> _onJsBeforeUnload(
      InAppWebViewController c, JsBeforeUnloadRequest r) async {
    if (_blockDialog(JsDialogKind.beforeUnload, r.message ?? '', r.url, null)) {
      // '이 페이지를 나가시겠습니까?' 붙잡기는 묻지 않고 나가기 허용
      return JsBeforeUnloadResponse(
          handledByClient: true, action: JsBeforeUnloadResponseAction.CONFIRM);
    }
    return null;
  }

  Future<void> _showBlockLog() => showModalBottomSheet(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (ctx) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          builder: (ctx, scroll) => ListView(controller: scroll, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                '지금 설정: ${_policyFor(_url).level.label} 단계 · 알림창 '
                '${AdBlockStore.instance.config.dialogMode.label}'
                '${_bypassOnce ? ' · 이 페이지 일시 우회 중' : ''}'
                '${_dialogAllowKey == historyKey(_url) ? ' · 이 페이지 알림창 허용 중' : ''}',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ),
            for (final (t, what) in _blockLog)
              ListTile(
                dense: true,
                leading: Text(
                    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}'),
                title: Text(what),
              ),
          ]),
        ),
      );

  Future<void> _cleanPopupsNow() async {
    final r = await _c
        ?.evaluateJavascript(source: popupCleanerJs(aggressive: true))
        .catchError((_) => null);
    final n = (r is num) ? r.toInt() : 0;
    if (n > 0) _log('가운데 팝업 레이어 $n개 치움 (직접)');
    _toast(n > 0 ? '가운데 팝업 $n개를 치웠어요.' : '치울 팝업 레이어를 찾지 못했어요.');
  }

  Future<void> _pickDialogMode() async {
    final store = AdBlockStore.instance;
    final m = await showModalBottomSheet<DialogMode>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('사이트가 띄우는 알림창(alert · confirm · prompt) 처리'),
          ),
          for (final m in DialogMode.values)
            ListTile(
              title: Text(m.label),
              subtitle: Text(switch (m) {
                DialogMode.off => '사이트의 모든 알림창을 그대로 보여요',
                DialogMode.smart =>
                  '광고 칸 · 다른 사이트에서 띄운 것, 도배, 페이지 나가기 붙잡기를 막아요. '
                      '강화 단계는 빈 메시지 · 광고성 문구도',
                DialogMode.all => '광고 차단이 켜진 페이지의 알림창을 모두 막아요 '
                    '(확인창은 취소로 닫힘)',
              }),
              selected: store.config.dialogMode == m,
              trailing:
                  store.config.dialogMode == m ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(ctx, m),
            ),
          if (_dialogAllowKey == historyKey(_url))
            ListTile(
              leading: const Icon(Icons.undo),
              title: const Text('이 페이지 허용 취소'),
              onTap: () {
                _dialogAllowKey = null;
                _onAdblockChanged();
                Navigator.pop(ctx);
              },
            ),
        ]),
      ),
    );
    if (m != null) store.setDialogMode(m);
  }

  static const _adblockGroup = 'toonhub-adblock';

  BlockPolicy _policyFor(String url) => AdBlockStore.instance.policyFor(url,
      bypassOnce: (_bypassKey != null && _bypassKey == historyKey(url)) ||
          _relaxed(url));

  // ---------- 보안 확인 (Cloudflare Turnstile 등) ----------
  /// 보안 확인 화면이 뜬 사이트 (이번 앱 실행 동안). 이 사이트에서는 광고 차단 ·
  /// 리다이렉트 막기 · 주입 스크립트를 쉬고, PC 보기의 꾸민 UA 대신 웹뷰 기본 UA를 써서
  /// 사용자가 확인을 직접 통과할 수 있게 비켜 줘요. (확인 자체를 건너뛰지는 않아요)
  static final Set<String> _securitySites = {};
  static final _securityLoops = SecurityLoopCounter();
  static final Set<String> _securityReloaded = {};
  bool _securityCheck = false; // 지금 화면이 보안 확인 중
  bool _securityBannerClosed = false;
  int _securityRepeats = 0;

  static String _siteOf(String url) =>
      baseDomain(Uri.tryParse(url)?.host ?? '');
  bool _relaxed(String url) {
    final site = _siteOf(url);
    return site.isNotEmpty && _securitySites.contains(site);
  }

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// 이 주소에 쓸 UA. PC 보기는 안드로이드에서만 '데스크톱 사이트' UA로 바꾸고
  /// (애플 기기는 preferredContentMode로), 보안 확인이 뜬 사이트는 기본 UA 그대로.
  String _userAgentFor(String url) =>
      _desktop && _isAndroid && !_relaxed(url) ? (_desktopUA ?? '') : '';

  /// 보안 확인 화면을 봤을 때: 끼어드는 것을 쉬고, 필요하면 한 번만 새로 열기
  Future<void> _onSecurityCheckSeen() async {
    final site = _siteOf(_url);
    if (site.isEmpty) return;
    final first = !_securityCheck;
    if (first) {
      _securityRepeats =
          _securityLoops.hit(site, DateTime.now().millisecondsSinceEpoch);
      _log('보안 확인 화면: $site (${_securityRepeats}번째)');
    }
    if (mounted) {
      setState(() {
        _securityCheck = true;
        if (first && _securityRepeats >= 3) _securityBannerClosed = false;
      });
    }
    if (_securitySites.contains(site)) return;
    // 지금 페이지에 끼어든 것이 있었는지 (문서 시작에 넣는 알림창 막기 · 꾸민 UA)
    final interfered = _guardDialogs(_url) || _userAgentFor(_url).isNotEmpty;
    _securitySites.add(site);
    _appliedSig = null;
    await _applyPolicy(_url);
    final c = _c;
    if (c == null) return;
    try {
      final st = await c.getSettings();
      if (st != null && (st.userAgent ?? '').isNotEmpty) {
        st.userAgent = ''; // 웹뷰 기본 UA (기기 정보와 어긋나지 않게)
        await c.setSettings(settings: st);
      }
    } catch (_) {}
    if (interfered && _securityReloaded.add(site)) {
      _log('보안 확인을 위해 차단 · 꾸민 UA 없이 한 번 다시 열어요: $site');
      await c.reload();
    }
  }

  void _onSecurityPassed() {
    if (!_securityCheck) return;
    _securityLoops.clear(_siteOf(_url));
    _log('보안 확인 통과: ${_siteOf(_url)}');
    if (mounted) setState(() => _securityCheck = false);
  }

  /// 페이지가 다 열렸을 때 보안 확인 화면인지 (제목 · 챌린지 표시 요소)
  Future<void> _checkSecurity(InAppWebViewController c) async {
    var hit = looksLikeSecurityCheckTitle(_title) || isSecurityCheckUrl(_url);
    if (!hit) {
      try {
        hit = await c.evaluateJavascript(source: securityCheckJsExpr) == true;
      } catch (_) {}
    }
    if (hit) {
      await _onSecurityCheckSeen();
    } else {
      _onSecurityPassed();
    }
  }

  Future<void> _openExternal() async {
    final url = cleanSecurityParams(_url);
    try {
      final ok =
          await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      if (!ok) _toast('외부 브라우저를 열지 못했어요.');
    } catch (_) {
      _toast('외부 브라우저를 열지 못했어요.');
    }
  }

  /// 보안 확인 중 안내: 기다리기 · 다시 시도 · 외부 브라우저로 열기
  Widget _securityBanner() {
    final looping = _securityRepeats >= 3;
    final cs = Theme.of(context).colorScheme;
    return Positioned(
      left: 12,
      right: 12,
      bottom: 16,
      child: SafeArea(
        child: Material(
          key: const Key('security-banner'),
          elevation: 6,
          borderRadius: BorderRadius.circular(14),
          color: looping ? cs.errorContainer : cs.surfaceContainerHigh,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 4, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(children: [
                  Icon(Icons.verified_user_outlined,
                      color: looping ? cs.onErrorContainer : cs.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      looping
                          ? '보안 확인이 계속 반복돼요 ($_securityRepeats번). '
                              '외부 브라우저(Chrome)에서 열면 바로 될 수 있어요.'
                          : '사이트 보안 확인 중이에요. 확인 상자가 보이면 눌러 주세요. '
                              '계속 반복되면 외부 브라우저로 열어 보세요.',
                      style: TextStyle(
                          color: looping ? cs.onErrorContainer : null),
                    ),
                  ),
                  IconButton(
                    tooltip: '닫기',
                    icon: const Icon(Icons.close),
                    onPressed: () =>
                        setState(() => _securityBannerClosed = true),
                  ),
                ]),
                Wrap(alignment: WrapAlignment.end, spacing: 4, children: [
                  TextButton.icon(
                    key: const Key('security-retry'),
                    icon: const Icon(Icons.refresh),
                    label: const Text('다시 시도'),
                    onPressed: () => _c?.reload(),
                  ),
                  FilledButton.icon(
                    key: const Key('security-open-external'),
                    icon: const Icon(Icons.open_in_browser),
                    label: const Text('외부 브라우저로 열기'),
                    onPressed: _openExternal,
                  ),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<ContentBlocker> _blockersFor(BlockPolicy p) => [
        for (final f in contentBlockerFilters(p))
          ContentBlocker(
            trigger: ContentBlockerTrigger(urlFilter: f),
            action: ContentBlockerAction(type: ContentBlockerActionType.BLOCK),
          ),
      ];

  /// 페이지 주소에 맞게 웹뷰의 차단 목록 · 넣을 스크립트를 바꿔요 (바뀐 경우만)
  /// 이 페이지에서 alert · confirm · prompt를 페이지 안에서부터 막을지
  bool _guardDialogs(String url) =>
      !_relaxed(url) &&
      _dialogAllowKey != historyKey(url) &&
      pageBlocksAllDialogs(
          _policyFor(url), AdBlockStore.instance.config.dialogMode,
          blockAllApplies: _featureOn(url));

  /// 페이지에 넣을 광고 차단 스크립트들 (다음에 열리는 페이지부터 · 모든 프레임 포함)
  List<UserScript> _adblockScripts(String url) {
    final p = _policyFor(url);
    return [
      if (p.active)
        UserScript(
          groupName: _adblockGroup,
          source: adblockPageJs(p),
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_END,
        ),
      // '모두 막기': 페이지 스크립트가 실행되기 전에, iframe까지 alert/confirm/prompt 막기
      if (_guardDialogs(url))
        UserScript(
          groupName: _adblockGroup,
          source: dialogGuardJs(block: true),
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
          forMainFrameOnly: false,
        ),
    ];
  }

  /// 설정 서명: 이 중 하나라도 바뀌면 웹뷰에 다시 적용 (우회 강도 · 차단 목록 ·
  /// 숨김 선택자 · 알림창 모드 · 이 페이지 허용)
  String _policySig(String url) {
    final p = _policyFor(url);
    return [
      p.level.name,
      p.blocks.join(','),
      p.selectors.join(','),
      AdBlockStore.instance.config.dialogMode.name,
      _guardDialogs(url),
    ].join('|');
  }

  Future<void> _applyPolicy(String url) async {
    final c = _c;
    if (c == null) return;
    final sig = _policySig(url);
    if (sig == _appliedSig) return;
    _appliedSig = sig;
    try {
      final st = await c.getSettings();
      if (st != null) {
        st.contentBlockers = _blockersFor(_policyFor(url));
        await c.setSettings(settings: st);
      }
      await c.removeUserScriptsByGroupName(groupName: _adblockGroup);
      final scripts = _adblockScripts(url);
      if (scripts.isNotEmpty) await c.addUserScripts(userScripts: scripts);
    } catch (_) {
      _appliedSig = null; // 다음에 다시 시도
    }
  }

  /// 지금 페이지에 숨김 CSS · (강화) 스크립트를 바로 적용
  void _applyPageAdblock() {
    _c
        ?.evaluateJavascript(source: adblockPageJs(_policyFor(_url)))
        .catchError((_) => null);
    // 지금 페이지(메인 프레임)의 alert/confirm/prompt 막기 · 되돌리기도 바로
    _c
        ?.evaluateJavascript(source: dialogGuardJs(block: _guardDialogs(_url)))
        .catchError((_) => null);
  }

  void _onAdblockChanged() {
    _appliedSig = null;
    _applyPolicy(_url);
    _applyPageAdblock();
    if (mounted) setState(() {});
  }

  /// 막은 것을 알리고, 필요하면 '열기'로 한 번 허용
  void _notifyBlocked(String msg, {VoidCallback? open}) {
    _blockedCount++;
    _log(msg);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 4),
        content: Text(msg),
        action:
            open == null ? null : SnackBarAction(label: '열기', onPressed: open),
      ));
  }

  void _openAllowed(InAppWebViewController c, Uri uri) {
    _allowOnceKey = historyKey(uri.toString());
    c.loadUrl(urlRequest: URLRequest(url: WebUri(uri.toString())));
  }

  /// 메인 화면이 막을 주소로 넘어가기 시작했을 때(서버 · 스크립트 리다이렉트 등):
  /// 멈추고 직전 정상 페이지로 바로 돌아가요. 짧은 시간에 반복되면 그만둬요.
  Future<void> _onLoadStart(InAppWebViewController c, WebUri? url) async {
    if (url == null) return;
    _showBar(); // 새 페이지는 바를 보이며 시작
    final s = url.toString();
    // 다른 페이지로 가면 '일시 우회' · 대화상자 '이 페이지 허용'은 끝
    if (_bypassKey != null && historyKey(s) != _bypassKey) _bypassKey = null;
    if (_dialogAllowKey != null && historyKey(s) != _dialogAllowKey) {
      _dialogAllowKey = null;
    }
    if (historyKey(s) != historyKey(_url)) _dialogGuard.reset();
    // 보안 확인 주소 · 보안 확인이 뜬 사이트는 막지 않고 그대로 열어요
    if (isSecurityCheckUrl(s) || _relaxed(s)) {
      await _applyPolicy(s);
      return;
    }
    final key = historyKey(s);
    if (key == _allowOnceKey) {
      _allowOnceKey = null;
    } else if (_lastGoodUrl.isNotEmpty) {
      final p = _policyFor(_lastGoodUrl);
      if (blockReason(s, p) != null) {
        _bad.add(key);
        await c.stopLoading();
        // 멈춘 뒤 웹뷰가 아직 원래(정상) 페이지에 있으면 그대로 둬요.
        // 예전엔 여기서 무조건 '뒤로' 가서, 광고가 기록에 들어가기 전이면
        // 보던 페이지보다 한 칸 더 뒤(중간 주소 → 404)로 가 버렸어요.
        final cur = (await c.getUrl())?.toString();
        final stillGood = cur == null ||
            historyKey(cur) != key &&
                !_skipKeys.contains(historyKey(cur)) &&
                blockReason(cur, p) == null;
        if (stillGood) {
          _notifyBlocked('광고 페이지로 넘어가는 것을 막았어요.',
              open: () => _openAllowed(c, url));
        } else if (_guard.tryReturn(DateTime.now().millisecondsSinceEpoch)) {
          await _recover(s, '광고 이동을 막고');
          _blockedCount++;
        } else {
          _notifyBlocked('광고 이동이 계속돼서 되돌리기를 멈췄어요.');
        }
        return;
      }
    }
    await _applyPolicy(s);
  }

  void _toggleDesktop() {
    final next = !_desktop;
    store.setDesktop(widget.site.id, next);
    setState(() {
      _desktop = next;
      _startUrl = next ? _desktopUrl(_url) : _url;
      _url = _startUrl;
      _c = null;
      _progress = 0;
      _canBack = false;
      _canFwd = false;
    });
  }

  @override
  void dispose() {
    rs.removeListener(_onSettings);
    AdBlockStore.instance.removeListener(_onAdblockChanged);
    _autoScroll?.cancel();
    _turnTimer?.cancel();
    _novelDetectTimer?.cancel();
    if (_isMobile) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }

  void _setImmersive(bool v) {
    setState(() {
      _immersive = v;
      if (!v) _autoHide.show(); // 전체화면을 끄면 하단 바는 보이는 상태로
    });
    if (_isMobile) {
      SystemChrome.setEnabledSystemUIMode(
          v ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
    }
  }

  // ---------- 사이트 안 기록 이동 ----------
  /// 자동으로 다른 주소로 넘겨 버린 중간 페이지들 (뒤로 갈 때 건너뜀)
  final Set<String> _bouncers = {};
  DateTime? _loadStoppedAt;

  /// '목록으로 돌아가기'가 작품 목록으로 갈 수 있는지 (아이콘 · 안내에 표시)
  bool _canReturnToList = false;

  /// 웹뷰 기록 전체와 현재 위치
  Future<({List<String> urls, List<String?> titles, int current})?>
      _history() async {
    final c = _c;
    if (c == null) return null;
    try {
      final h = await c.getCopyBackForwardList();
      final list = h?.list;
      final cur = h?.currentIndex;
      if (list == null || cur == null || list.isEmpty) return null;
      return (
        urls: [
          for (final it in list) (it.url ?? it.originalUrl)?.toString() ?? ''
        ],
        titles: [for (final it in list) it.title],
        current: cur.clamp(0, list.length - 1),
      );
    } catch (_) {
      return null;
    }
  }

  /// 방금 뒤로 떠난 주소 (열리자마자 그 주소로 되돌아가는 '튕김' 막기용)
  String _leftUrl = '';

  /// ‹ 사이트 안 이전 페이지: 방문 기록 순서대로 딱 한 칸
  /// (광고 · 특정 주소를 건너뛰며 여러 칸 점프하지 않아요)
  Future<void> _webBack() async {
    final c = _c;
    if (c == null || !await c.canGoBack()) return;
    _backIntentAt = DateTime.now();
    _leftUrl = _url;
    await c.goBack();
  }

  /// › 사이트 안 다음 페이지: 한 칸
  Future<void> _webForward() async {
    final c = _c;
    if (c == null || !await c.canGoForward()) return;
    _backIntentAt = DateTime.now();
    _leftUrl = _url;
    await c.goForward();
  }

  /// 방문 순서 표시 (왼쪽 위): 지금 몇 번째 / 전체
  int _navIndex = 0, _navTotal = 0;
  List<String> _navUrls = const [];
  List<String?> _navTitles = const [];

  /// '돌아가기' 버튼 이름 (작품 목록 페이지 이름 또는 앱의 이전 화면 이름)
  String _returnLabel = '';

  /// 방문 기록 보기: 순서대로, 누르면 그 페이지로
  Future<void> _showNavHistory() async {
    await _refreshNav();
    if (!mounted || _navUrls.isEmpty) return;
    final cur = _navIndex - 1;
    final i = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        builder: (ctx, scroll) => ListView.builder(
          controller: scroll,
          itemCount: _navUrls.length,
          itemBuilder: (_, k) {
            final idx = _navUrls.length - 1 - k; // 최근 것이 위
            final bad = _skipKeys.contains(historyKey(_navUrls[idx]));
            return ListTile(
              dense: true,
              selected: idx == cur,
              leading: Text('${idx + 1}'),
              title: Text(pageLabel(_navTitles[idx], _navUrls[idx]),
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                  '${idx == cur ? '지금 · ' : ''}${bad ? '깨진/광고 주소 · ' : ''}'
                  '${Uri.tryParse(_navUrls[idx])?.host ?? ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
              onTap: () => Navigator.pop(ctx, idx),
            );
          },
        ),
      ),
    );
    if (i != null && i != cur) {
      _backIntentAt = DateTime.now();
      _leftUrl = _url;
      await _c?.goBackOrForward(steps: i - cur);
    }
  }

  /// 목록으로 돌아가기: 회차 화면이면 직전 작품 목록으로, 아니면 뷰어 닫기
  Future<void> _backToList() async {
    final c = _c;
    final h = await _history();
    if (c != null && h != null) {
      final t = listReturnTarget(
        h.urls,
        h.current,
        accept: (u) => isResumableUrl(widget.site.url, u),
        skip: _skipKeys,
        rules: store.rulesFor(widget.site.id),
      );
      if (t != null) {
        await c.goBackOrForward(steps: t - h.current);
        return;
      }
    }
    _close();
  }

  Future<void> _refreshNav() async {
    final c = _c;
    if (c == null) return;
    final h = await _history();
    final b = await c.canGoBack();
    final f = await c.canGoForward();
    int? listIdx;
    if (h != null) {
      listIdx = listReturnTarget(h.urls, h.current,
          accept: (u) => isResumableUrl(widget.site.url, u),
          skip: _skipKeys,
          rules: store.rulesFor(widget.site.id));
    }
    final label = returnButtonLabel(
      targetTitle: listIdx == null ? null : h!.titles[listIdx],
      targetUrl: listIdx == null ? null : h!.urls[listIdx],
      previousScreen: widget.returnLabel,
    );
    if (mounted) {
      setState(() {
        _canBack = b;
        _canFwd = f;
        _canReturnToList = listIdx != null;
        _returnLabel = label;
        _navIndex = h == null ? 0 : h.current + 1;
        _navTotal = h?.urls.length ?? 0;
        _navUrls = h?.urls ?? const [];
        _navTitles = h?.titles ?? const [];
      });
    }
  }

  /// 뒤로가기(기기 버튼 · 제스처)
  /// - '뒤로가기로 바로 닫기' 켬(기본): PopScope가 바로 화면을 닫아요(canPop: true).
  ///   웹뷰 기록을 확인하거나 되감지 않습니다. 아이패드의 가장자리 밀기 제스처도
  ///   웹뷰가 가로채지 않게 꺼 둡니다(allowsBackForwardNavigationGestures).
  /// - 끔: 전체화면 해제 → 사이트 안 뒤로 → 더 없으면 닫기
  bool get _closeOnBack => rs.backClosesViewer;

  Future<void> _handleBack() async {
    final c = _c;
    final action = webBackAction(
      closeOnBack: _closeOnBack,
      immersive: _immersive,
      canGoBack: c != null && await c.canGoBack(),
    );
    switch (action) {
      case WebBackAction.exitImmersive:
        _setImmersive(false);
      case WebBackAction.webBack:
        await _webBack();
      case WebBackAction.close:
        _close();
    }
  }

  /// 화면이 닫힐 때 정리 (자동 스크롤·넘기기, 전체화면)
  void _cleanup() {
    _autoScroll?.cancel();
    _autoScroll = null;
    _turnTimer?.cancel();
    _turnTimer = null;
    if (_immersive && _isMobile) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  void _close() {
    _cleanup();
    if (mounted) Navigator.of(context).pop();
  }

  Future<NavigationActionPolicy> _onNavigate(
      InAppWebViewController c, NavigationAction action) async {
    final uri = action.request.url;
    if (uri == null) return NavigationActionPolicy.ALLOW;
    // 보안 확인(Cloudflare · reCAPTCHA · hCaptcha)의 요청 · 리다이렉트 · iframe, 그리고
    // 보안 확인 화면에서 일어나는 이동은 그대로 통과 (되돌이 · 광고 이동 막기가 끼지 않게)
    if (_webSchemes.contains(uri.scheme) &&
        (isSecurityCheckUrl(uri.toString()) ||
            _securityCheck ||
            (!action.isForMainFrame && _relaxed(_url)))) {
      return NavigationActionPolicy.ALLOW;
    }
    // 지금 페이지가 열리자마자 사용자 조작 없이 다른 주소로 넘어가면
    // 지금 페이지는 '거쳐 가는 페이지' → 뒤로 갈 때 건너뛰고 이어보기에도 안 남김
    final since = _loadStoppedAt == null
        ? -1
        : DateTime.now().difference(_loadStoppedAt!).inMilliseconds;
    // 한 칸 뒤로 간 직후, 열리자마자 방금 떠난 주소로 튕겨 보내는 중간 페이지면
    // 그 이동만 막고 머물러요 (되돌이 반복 방지). ‹를 한 번 더 누르면 그 앞으로.
    if (action.isForMainFrame &&
        isBounceBack(
          msSinceBackIntent: _msSinceBackIntent,
          hasGesture: action.hasGesture,
          targetUrl: uri.toString(),
          leftUrl: _leftUrl,
        )) {
      _leftUrl = '';
      _log('뒤로 간 페이지가 다시 앞으로 튕기는 것을 막음: ${uri.host}');
      _toast('이 페이지는 열리자마자 다음 페이지로 넘어가요. '
          '‹를 한 번 더 누르면 그 앞 페이지로 가요.');
      return NavigationActionPolicy.CANCEL;
    }
    // 광고 차단: 광고 주소 이동, 저절로 열리는 앱 링크, (강화) 광고성 리다이렉트
    if (action.isForMainFrame && historyKey(uri.toString()) != _allowOnceKey) {
      final verdict = decideNavigation(
        url: uri.toString(),
        currentUrl: _url,
        hasGesture: action.hasGesture,
        msSinceLoad: since,
        policy: _policyFor(_url),
      );
      if (verdict == NavVerdict.block) {
        _notifyBlocked('광고성 이동을 막았어요: ${uri.host}',
            open: () => _openAllowed(c, uri));
        return NavigationActionPolicy.CANCEL;
      }
      if (verdict == NavVerdict.blockAppLink) {
        _notifyBlocked('저절로 앱을 여는 링크를 막았어요.',
            open: () => _handleAppLink(c, uri.toString()));
        return NavigationActionPolicy.CANCEL;
      }
    }
    if (action.isForMainFrame && _webSchemes.contains(uri.scheme)) {
      if (_url.isNotEmpty &&
          historyKey(_url) != historyKey(uri.toString()) &&
          looksLikeAutoRedirect(
              hasGesture: action.hasGesture, msSinceLoadStop: since)) {
        _bouncers.add(historyKey(_url));
      }
    }
    // 애플 기기만 http → https (안드로이드는 http 허용으로 빌드돼 그대로 엶)
    if (uri.scheme == 'http' && action.isForMainFrame && _mustUpgradeHttp) {
      await c.loadUrl(urlRequest: URLRequest(url: _toHttps(uri)));
      return NavigationActionPolicy.CANCEL;
    }
    if (_webSchemes.contains(uri.scheme)) {
      return NavigationActionPolicy.ALLOW;
    }
    await _handleAppLink(c, uri.toString());
    return NavigationActionPolicy.CANCEL;
  }

  /// 포트는 지정된 경우만 유지 (기본 포트 80을 443으로 바꾸면 주소가 'x.com:443'이 되지 않게)
  WebUri _toHttps(Uri u) {
    final keepPort = u.hasPort && u.port != 80;
    return WebUri(Uri(
      scheme: 'https',
      userInfo: u.userInfo,
      host: u.host,
      port: keepPort ? u.port : null,
      path: u.path,
      query: u.hasQuery ? u.query : null,
      fragment: u.hasFragment ? u.fragment : null,
    ).toString());
  }

  Future<bool> _tryLaunch(String s) async {
    try {
      return await launchUrl(Uri.parse(s),
          mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  /// 앱 전용 링크(intent://, naverwebtoon:// 등) 처리.
  /// 웹 주소로 대신 열 수 있으면 앱 안에서 열고, 아니면 설치된 앱으로 넘긴다.
  Future<void> _handleAppLink(InAppWebViewController c, String s) async {
    if (s.startsWith('intent:')) {
      final t = parseIntentUrl(s);
      // 앱이 있으면 앱으로, 없으면 웹 대체 주소로
      if (t?.appUrl != null && await _tryLaunch(t!.appUrl!)) return;
      if (t?.webUrl != null) {
        await c.loadUrl(urlRequest: URLRequest(url: WebUri(t!.webUrl!)));
        return;
      }
      _toast('이 링크는 앱 전용이라 열 수 없어요.');
      return;
    }
    if (!await _tryLaunch(s)) {
      _toast('이 링크는 앱 전용이라 열 수 없어요.');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  /// target="_blank" / window.open 링크를 새 창 대신 현재 화면에서 연다.
  Future<bool?> _onCreateWindow(
      InAppWebViewController c, CreateWindowAction action) async {
    final uri = action.request.url;
    // window.open('') / about:blank 로 먼저 창을 만들고 나중에 주소를 넣는 경우,
    // 빈 페이지로 현재 화면을 덮지 않도록 무시합니다.
    if (uri == null ||
        uri.toString().isEmpty ||
        uri.scheme == 'about' ||
        uri.scheme == 'javascript') {
      return false;
    }
    // 보안 확인 위젯이 여는 새 창(개인정보 · 도움말 링크)은 확인 화면을 덮지 않게 바깥 브라우저로
    if (isSecurityCheckUrl(uri.toString())) {
      if (!await _tryLaunch(uri.toString())) {
        await c.loadUrl(urlRequest: URLRequest(url: uri));
      }
      return false;
    }
    // 광고 차단: 광고 · 누르지 않은 새 창은 막고, (강화) 다른 사이트 새 창은 묻기
    final verdict = decidePopup(
      url: uri.toString(),
      currentUrl: _url,
      hasGesture: action.hasGesture,
      policy: _policyFor(_url),
    );
    if (verdict == PopupVerdict.block) {
      _notifyBlocked('팝업 창을 막았어요: ${uri.host}',
          open: () => _openAllowed(c, uri));
      return false;
    }
    if (verdict == PopupVerdict.ask) {
      _notifyBlocked('다른 사이트 새 창: ${uri.host}',
          open: () => _openAllowed(c, uri));
      return false;
    }
    if (uri.scheme == 'http' && _mustUpgradeHttp) {
      await c.loadUrl(urlRequest: URLRequest(url: _toHttps(uri)));
    } else if (_webSchemes.contains(uri.scheme)) {
      await c.loadUrl(urlRequest: URLRequest(url: uri));
    } else {
      await _handleAppLink(c, uri.toString());
    }
    return false;
  }

  /// 페이지가 404·410이면: 이어보기 위치였다면 지우고, 첫 화면으로 갈 수 있게 안내
  void _onHttpError(InAppWebViewController c, WebResourceRequest req,
      WebResourceResponse res) {
    if (req.isForMainFrame == false) return;
    final code = res.statusCode ?? 0;
    if (code != 404 && code != 410) return;
    final url = req.url.toString();
    final key = historyKey(url);
    final knownBad = _skipKeys.contains(key);
    _bad.add(key); // 다음부터 뒤로/앞으로 · 목록 복귀에서 건너뜀
    if (store.lastUrl[widget.site.id] == url) {
      store.forgetLastUrl(widget.site.id);
    }
    store.removeHistoryUrl(url);
    // 뒤로/앞으로 한 칸 간 결과라면 자동으로 더 움직이지 않고 알려만 줘요
    // (방문 순서대로 한 칸씩: 여러 칸 점프하지 않음)
    final fromStep = _msSinceBackIntent >= 0 && _msSinceBackIntent < 8000;
    if (fromStep) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          duration: const Duration(seconds: 6),
          content: Text('이 기록은 더 이상 열리지 않아요 ($code). '
              '광고나 중간 주소였을 수 있어요.'),
          action: SnackBarAction(
            label: _canBack ? '한 칸 더 뒤로' : '첫 화면',
            onPressed: _canBack
                ? _webBack
                : () => c.loadUrl(
                    urlRequest: URLRequest(url: WebUri(widget.site.url))),
          ),
        ));
      return;
    }
    // 광고/중간 주소 · 다른 사이트 · 전에 열렸던 일회용 주소면 바로 앞 페이지로 복구
    if (shouldAutoRecover(
      msSinceBackIntent: -1,
      knownBad: knownBad,
      loadedOkBefore: _okKeys.contains(key),
      crossSite: !sameSite(widget.site.url, url),
    )) {
      _recover(url, '페이지를 찾을 수 없어서($code)');
      return;
    }
    if (!mounted) return;
    final back = _lastGoodUrl.isNotEmpty && historyKey(_lastGoodUrl) != key;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 6),
        content: Text('페이지를 찾을 수 없어요 ($code). '
            '주소가 바뀌었거나 없어진 페이지예요.'),
        action: SnackBarAction(
          label: back ? '이전 페이지로' : '첫 화면',
          onPressed: back
              ? () => _recover(url, '없는 페이지라서')
              : () => c.loadUrl(
                  urlRequest: URLRequest(url: WebUri(widget.site.url))),
        ),
      ));
  }

  void _onError(
      InAppWebViewController c, WebResourceRequest req, WebResourceError err) {
    if (req.isForMainFrame == false) return;
    final s = req.url.toString();
    if (req.url.scheme == 'http' && err.description.contains('CLEARTEXT')) {
      c.loadUrl(urlRequest: URLRequest(url: _toHttps(req.url)));
      return;
    }
    if (err.type == WebResourceErrorType.UNSUPPORTED_SCHEME ||
        !_webSchemes.contains(req.url.scheme)) {
      // 앱 링크가 오류 페이지로 기록에 들어간 경우에만 그 한 칸을 되돌려요.
      // (예전엔 무조건 goBack 해서 보던 페이지보다 한 칸 더 뒤로 가기도 했어요)
      () async {
        final cur = await c.getUrl();
        if (cur != null &&
            !_webSchemes.contains(cur.scheme) &&
            await c.canGoBack()) {
          await c.goBack();
        }
      }();
      _handleAppLink(c, s);
      return;
    }
    if (err.type == WebResourceErrorType.CANCELLED) return;
    // 광고 차단기가 막은 주소 · 광고 · 거쳐 가는 주소로 갔다가 생긴 오류는 조용히 복구
    final blockedByUs = err.description.contains('BLOCKED_BY_CLIENT') ||
        blockReason(s, _policyFor(_lastGoodUrl.isEmpty ? s : _lastGoodUrl)) !=
            null;
    final fromStep = _msSinceBackIntent >= 0 && _msSinceBackIntent < 8000;
    if (fromStep) {
      // 한 칸 이동한 결과면 더 움직이지 않고 알려만 줘요
      _bad.add(historyKey(s));
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(blockedByUs
              ? '이 기록은 막힌 광고 주소예요.'
              : '이 기록은 열 수 없어요: ${err.description}'),
          action: SnackBarAction(
            label: _canBack ? '한 칸 더 뒤로' : '첫 화면',
            onPressed: _canBack
                ? _webBack
                : () => c.loadUrl(
                    urlRequest: URLRequest(url: WebUri(widget.site.url))),
          ),
        ));
      return;
    }
    if (blockedByUs ||
        shouldAutoRecover(
          msSinceBackIntent: -1,
          knownBad: _skipKeys.contains(historyKey(s)),
          loadedOkBefore: false,
          crossSite: false,
        )) {
      _recover(s, blockedByUs ? '막힌 광고 주소라서' : '열 수 없는 주소라서');
      return;
    }
    _toast('페이지를 열지 못했어요: ${err.description}\n$s');
  }

  // ---------- 소설 리더 모드 ----------
  /// 페이지가 다 열릴 때까지 기다리는 중 (리더에서 이전/다음 화를 불러올 때)
  Completer<String?>? _novelLoad;

  /// 지금 페이지가 소설 본문처럼 보이면 '소설 리더' 빠른 버튼을 보여 줘요
  bool _novelDetected = false;
  bool _inNovelReader = false;
  Timer? _novelDetectTimer;

  Future<WebNovelPage?> _extractNovel() async {
    final c = _c;
    if (c == null) return null;
    try {
      final raw = await c.evaluateJavascript(source: webNovelExtractJs);
      return WebNovelPage.parse(raw, pageUrl: _url);
    } catch (_) {
      return null;
    }
  }

  void _scheduleNovelDetect() {
    _novelDetectTimer?.cancel();
    if (_inNovelReader) return;
    _novelDetectTimer = Timer(const Duration(milliseconds: 700), () async {
      final page = await _extractNovel();
      if (!mounted || _inNovelReader) return;
      final found = page?.looksLikeNovel ?? false;
      if (found != _novelDetected) setState(() => _novelDetected = found);
    });
  }

  /// 리더에서 이전/다음 화: 살아 있는 웹뷰로 그 주소를 열고, 다 열리면 본문을 다시 뽑아요.
  /// (광고 차단 · 우회 · 알림창 차단은 웹 뷰어 그대로 적용)
  Future<WebNovelPage?> _openNovelUrl(String url) async {
    final c = _c;
    if (c == null) return null;
    final wait = _novelLoad = Completer<String?>();
    await c.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
    try {
      await wait.future.timeout(const Duration(seconds: 25));
    } on TimeoutException {
      return null;
    } finally {
      if (identical(_novelLoad, wait)) _novelLoad = null;
    }
    // 글을 늦게 그리는 사이트를 위해 잠깐 기다렸다가 뽑고, 비었으면 한 번 더
    await Future<void>.delayed(const Duration(milliseconds: 300));
    var page = await _extractNovel();
    if (page == null || page.paragraphs.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 900));
      page = await _extractNovel();
    }
    return page;
  }

  Future<void> _openNovelReader() async {
    final page = await _extractNovel();
    if (!mounted) return;
    if (page == null || page.paragraphs.isEmpty) {
      _toast('이 페이지에서 소설 본문을 찾지 못했어요.');
      return;
    }
    _novelDetectTimer?.cancel();
    setState(() => _inNovelReader = true);
    final source = WebNovelSource(page, _openNovelUrl);
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => NovelReaderScreen(
        book: page.toBook(),
        source: source,
        closeLabel: '원본 웹페이지',
        isBookmarked: (b) => store.isBookmarked(b.path),
        onToggleBookmark: (b) =>
            store.toggleBookmark(widget.site.id, source.bookmarkTitle, b.path),
      ),
    ));
    if (!mounted) return;
    setState(() => _inNovelReader = false);
    // 원본 웹페이지로 돌아오면 리더에서 읽던 곳 근처로 스크롤
    final pos = NovelSettings.instance.position(source.page.url);
    if (pos.offset > 0) {
      _c?.evaluateJavascript(
          source: '(function(){var h=document.documentElement.scrollHeight-'
              'innerHeight;window.scrollTo(0,Math.max(0,h*${pos.offset}));})()');
    }
    _refreshNav();
    _scheduleNovelDetect();
  }

  void _menu(String v) async {
    switch (v) {
      case 'novel':
        await _openNovelReader();
      case 'full':
        _setImmersive(true);
      case 'home':
        _c?.loadUrl(urlRequest: URLRequest(url: WebUri(widget.site.url)));
      case 'copy':
        await Clipboard.setData(ClipboardData(text: _url));
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('주소를 복사했어요.')));
        }
      case 'external':
        await _openExternal();
      case 'desktop':
        _toggleDesktop();
      case 'auto':
        _toggleAutoScroll();
      case 'reload':
        await _c?.reload();
      case 'bypass':
        _bypassKey = _bypassOnce ? null : historyKey(_url);
        _appliedSig = null;
        await _applyPolicy(_url);
        await _c?.reload();
        setState(() {});
        _toast(_bypassOnce
            ? '이 페이지만 광고 차단을 껐어요. 다른 페이지로 가면 다시 켜져요.'
            : '광고 차단을 다시 켰어요.');
      case 'dialogs':
        await _pickDialogMode();
      case 'cleanpopups':
        await _cleanPopupsNow();
      case 'blocklog':
        await _showBlockLog();
      case 'adrules':
        await showAdblockRulesSheet(context, _url);
      case 'turn':
        _toggleTurn();
      case 'awake':
        ReaderSettings.instance.update((s) => s.keepScreenOn = !s.keepScreenOn);
      case 'assist':
        showQuickAssistSheet(context, showAutoTurn: true);
      case 'top':
        _c?.evaluateJavascript(
            source: 'window.scrollTo({top:0,behavior:"smooth"})');
    }
  }

  /// 하단 바 (예전 상단 바의 버튼을 모두 아래로). 위쪽은 상태바만 비우고 깔끔하게.
  Widget _bottomBar() {
    // 기록을 아직 못 읽었을 때도 같은 규칙(진입 화면 이름 → '이전 화면')
    final label = _returnLabel.isEmpty
        ? returnButtonLabel(previousScreen: widget.returnLabel)
        : _returnLabel;
    return ViewerBottomBar(
      navCurrent: _navIndex,
      navTotal: _navTotal,
      onNavTap: _showNavHistory,
      canBack: _canBack,
      canForward: _canFwd,
      onBack: _webBack,
      onForward: _webForward,
      // 돌아가기: 회차면 기록 안의 작품 목록으로, 아니면 뷰어를 닫고 앱의 이전 화면으로
      returnLabel: label,
      returnToList: _canReturnToList,
      onReturn: _backToList,
      onRefresh: () => _c?.reload(),
      bookmarked: store.isBookmarked(_url),
      onBookmark: () =>
          setState(() => store.toggleBookmark(widget.site.id, _title, _url)),
      menu: _menuButton,
    );
  }

  /// ⋮ 메뉴. [refreshInMenu]: 좁은 화면이라 새로고침을 메뉴로 옮겼는지
  Widget _menuButton(bool refreshInMenu) {
    final host = Uri.tryParse(_url)?.host ?? '';
    return PopupMenuButton<String>(
      key: const ValueKey('viewer-menu'),
      tooltip: '메뉴',
      onSelected: _menu,
      itemBuilder: (_) => [
        // 상단 바가 없어져서 지금 페이지 제목 · 주소는 메뉴 맨 위에
        PopupMenuItem<String>(
          enabled: false,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(_title.isEmpty ? widget.site.name : _title,
                maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: host.isEmpty
                ? null
                : Text(host, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
        const PopupMenuDivider(),
        if (refreshInMenu)
          const PopupMenuItem(value: 'reload', child: Text('새로고침')),
        if (_isMobile)
          CheckedPopupMenuItem(
            value: 'desktop',
            checked: _desktop,
            child: const Text('PC 버전으로 보기'),
          ),
        const PopupMenuItem(value: 'full', child: Text('전체화면으로 보기')),
        PopupMenuItem(
          value: 'novel',
          child: Row(children: [
            const Expanded(child: Text('소설 리더 모드')),
            if (_novelDetected)
              const Icon(Icons.auto_stories_outlined, size: 18),
          ]),
        ),
        CheckedPopupMenuItem(
          value: 'auto',
          checked: _autoScroll != null,
          child: const Text('자동 스크롤'),
        ),
        CheckedPopupMenuItem(
          value: 'bypass',
          checked: _bypassOnce,
          enabled: _bypassOnce || _policyFor(_url).active,
          child: const Text('일시 우회 (이 페이지만 차단 끄기)'),
        ),
        PopupMenuItem(
          value: 'blocklog',
          enabled: _blockLog.isNotEmpty,
          child: Text('막은 기록 (${_blockLog.length})'),
        ),
        PopupMenuItem(
          value: 'cleanpopups',
          enabled: _c != null,
          child: const Text('지금 화면 가운데 팝업 치우기'),
        ),
        PopupMenuItem(
          value: 'dialogs',
          child: Text('알림창 차단: '
              '${AdBlockStore.instance.config.dialogMode.label}'
              '${_dialogAllowKey == historyKey(_url) ? ' (이 페이지 허용 중)' : ''}'),
        ),
        PopupMenuItem(
          value: 'adrules',
          child: Text('이 사이트 광고 차단 · 우회 규칙'
              '${_blockedCount > 0 ? ' (막은 것 $_blockedCount)' : ''}'),
        ),
        CheckedPopupMenuItem(
          value: 'turn',
          checked: _turnTimer != null,
          child: Text('자동 넘기기 (${_forward ? '앞장' : '뒷장'} · '
              '${rs.autoTurnSeconds}초)'),
        ),
        CheckedPopupMenuItem(
          value: 'awake',
          checked: ReaderSettings.instance.keepScreenOn,
          child: const Text('화면 켜짐 유지'),
        ),
        const PopupMenuItem(value: 'assist', child: Text('밝기 · 보기 보조')),
        PopupMenuItem(value: 'top', child: Text('맨 위로')),
        PopupMenuItem(value: 'home', child: Text('서비스 첫 화면')),
        PopupMenuItem(value: 'copy', child: Text('주소 복사')),
        PopupMenuItem(
          value: 'external',
          child: Row(children: [
            const Expanded(child: Text('외부 브라우저(Chrome)로 열기')),
            if (_securityCheck)
              const Icon(Icons.verified_user_outlined, size: 18),
          ]),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // 바로 닫기가 켜져 있으면 프레임워크가 즉시 닫음 (웹뷰 기록과 무관)
      canPop: _closeOnBack,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _cleanup();
        } else {
          _handleBack();
        }
      },
      child: KeepScreenOn(
          child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              _setImmersive(false),
          const SingleActivator(LogicalKeyboardKey.f11): () =>
              _setImmersive(!_immersive),
          const SingleActivator(LogicalKeyboardKey.f5): () => _c?.reload(),
          // 앱 쪽에 포커스가 있을 때 (페이지 안을 누른 뒤엔 페이지가 직접 처리)
          const SingleActivator(LogicalKeyboardKey.space): () => _scrollBy(0.9),
          const SingleActivator(LogicalKeyboardKey.pageDown): () =>
              _scrollBy(0.9),
          const SingleActivator(LogicalKeyboardKey.space, shift: true): () =>
              _scrollBy(-0.9),
          const SingleActivator(LogicalKeyboardKey.pageUp): () =>
              _scrollBy(-0.9),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
              _scrollBy(0.15),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
              _scrollBy(-0.15),
          const SingleActivator(LogicalKeyboardKey.browserBack): _webBack,
          const SingleActivator(LogicalKeyboardKey.browserForward): _webForward,
          const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true):
              _webBack,
          const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true):
              _webForward,
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            // 위쪽: 앱 바 없이 상태바만 비움 · 아래쪽: 버튼 바 (내비 바 위로).
            // 웹뷰는 하단 바 바로 위에서 끝나요 (ViewerBodyLayout).
            body: SafeArea(
              bottom: false,
              left: false,
              right: false,
              child: ViewerBodyLayout(
                bottomBar: _immersive ? null : _bottomBar(),
                // 아래로 스크롤하면 숨고, 위로 스크롤 · 탭하면 다시 (설정 없이 기본)
                barVisible: _barVisible,
                onBodySize: _onWebAreaSize,
                keyboardOpen: MediaQuery.viewInsetsOf(context).bottom > 0,
                body: Stack(children: [
                  // PC 보기는 PC용 UA가 준비된 뒤에 열어야 모바일 주소로 갔다가
                  // 다시 바뀌는 일(잘못된 리다이렉트)이 없어요.
                  if (_desktop && _isAndroid && _desktopUA == null)
                    const Center(child: CircularProgressIndicator())
                  else
                    Listener(
                      // 마우스 뒤로/앞으로 버튼 = 사이트 안 이전/다음 페이지
                      onPointerDown: _onPointerDown,
                      onPointerUp: _onPointerUp,
                      onPointerCancel: (_) => _tapDown = null,
                      child: InAppWebView(
                        key: ValueKey(_desktop),
                        initialUrlRequest: URLRequest(url: WebUri(_startUrl)),
                        initialSettings: InAppWebViewSettings(
                          // 첫 페이지부터 광고 · 트래커 요청 차단
                          contentBlockers: _blockersFor(_policyFor(_startUrl)),
                          // 꾸민 UA는 안드로이드 PC 보기에서만 (기기 정보와 어긋나지 않는 모양),
                          // 보안 확인이 뜬 사이트는 웹뷰 기본 UA
                          userAgent: _userAgentFor(_startUrl),
                          preferredContentMode: _desktop
                              ? UserPreferredContentMode.DESKTOP
                              : UserPreferredContentMode.RECOMMENDED,
                          javaScriptEnabled: true,
                          domStorageEnabled: true,
                          databaseEnabled: true,
                          // 보안 확인(Turnstile)은 다른 도메인 iframe의 쿠키 · 저장소를 써요
                          thirdPartyCookiesEnabled: true,
                          sharedCookiesEnabled: true,
                          cacheEnabled: true,
                          incognito: false,
                          useShouldOverrideUrlLoading: true,
                          supportZoom: true,
                          builtInZoomControls: true,
                          displayZoomControls: false,
                          useWideViewPort: true,
                          loadWithOverviewMode: true,
                          mediaPlaybackRequiresUserGesture: false,
                          allowsInlineMediaPlayback: true,
                          // 아이패드 가장자리 밀기 = 사이트 안 뒤로. 바로 닫기일 땐 꺼서
                          // 제스처가 웹뷰 기록을 되감지 않게 해요.
                          allowsBackForwardNavigationGestures: !_closeOnBack,
                          supportMultipleWindows: true,
                          javaScriptCanOpenWindowsAutomatically: true,
                          mixedContentMode:
                              MixedContentMode.MIXED_CONTENT_COMPATIBILITY_MODE,
                        ),
                        initialUserScripts: UnmodifiableListView([
                          UserScript(
                            source: skipOnSecurityCheck(_tapZoneJs),
                            injectionTime:
                                UserScriptInjectionTime.AT_DOCUMENT_END,
                          ),
                          // 첫 페이지부터 광고 차단 · 알림창 막기 (설정은 뒤에서 바뀌면 다시 적용)
                          ..._adblockScripts(_startUrl),
                          // 스크롤 방향 알려 주기 (하단 바 자동 숨김)
                          UserScript(
                            source: scrollReportJs(),
                            injectionTime:
                                UserScriptInjectionTime.AT_DOCUMENT_START,
                          ),
                          // 아래쪽 고정 버튼(^/v 화살표 등)이 보이는 영역 밖으로 밀려나지 않게
                          UserScript(
                            source: fixedBottomGuardJs(),
                            injectionTime:
                                UserScriptInjectionTime.AT_DOCUMENT_END,
                          ),
                        ]),
                        onWebViewCreated: (c) {
                          _c = c;
                          // 처음 넣은 스크립트와 같은 설정이면 다시 넣지 않도록 서명 기록
                          _appliedSig = _policySig(_startUrl);
                          c.addJavaScriptHandler(
                            handlerName: 'toonhubTap',
                            callback: (args) => _onPageTap(args),
                          );
                          c.addJavaScriptHandler(
                            handlerName: 'glScroll',
                            callback: (args) => _onPageScroll(args),
                          );
                        },
                        shouldOverrideUrlLoading: _onNavigate,
                        onCreateWindow: _onCreateWindow,
                        onReceivedError: _onError,
                        onReceivedHttpError: _onHttpError,
                        onProgressChanged: (c, p) =>
                            setState(() => _progress = p / 100),
                        onTitleChanged: (c, t) {
                          if (t == null) return;
                          setState(() => _title = t);
                          if (looksLikeSecurityCheckTitle(t)) {
                            _onSecurityCheckSeen();
                            return;
                          }
                          _record();
                        },
                        onUpdateVisitedHistory: (c, url, _) {
                          if (url == null) return;
                          setState(() => _url = url.toString());
                          _record();
                          _refreshNav();
                        },
                        onLoadStart: (c, url) => _onLoadStart(c, url),
                        onJsAlert: _onJsAlert,
                        onJsConfirm: _onJsConfirm,
                        onJsPrompt: _onJsPrompt,
                        onJsBeforeUnload: _onJsBeforeUnload,
                        onLoadStop: (c, url) async {
                          _loadStoppedAt = DateTime.now();
                          _applyPageSettings(force: true); // 새 페이지에 필터 · 터치존
                          if (url != null &&
                              !_skipKeys.contains(historyKey(url.toString())) &&
                              blockReason(
                                      url.toString(),
                                      _policyFor(_lastGoodUrl.isEmpty
                                          ? url.toString()
                                          : _lastGoodUrl)) ==
                                  null) {
                            _lastGoodUrl = url.toString();
                            _okKeys.add(historyKey(url.toString()));
                          }
                          _applyPageAdblock(); // 광고 자리 숨기기 · (강화) 안내 막 치우기
                          _sendWebArea(); // 새 페이지에 보이는 웹뷰 크기 알려 주기

                          final t = await c.getTitle();
                          if (url != null) {
                            _url = url.toString();
                            if (t != null) _title = t;
                            await _checkSecurity(c); // 보안 확인 화면인지 먼저
                            _record();
                          }
                          _refreshNav();
                          final wait = _novelLoad;
                          if (wait != null && !wait.isCompleted) {
                            wait.complete(url?.toString());
                          }
                          if (_novelDetected)
                            setState(() => _novelDetected = false);
                          _scheduleNovelDetect();
                        },
                      ),
                    ),
                  const Positioned.fill(child: NightFilterOverlay()),
                  if (_autoScroll != null) _autoScrollPill(),
                  if (_turnTimer != null) _autoTurnPill(),
                  if (_securityCheck && !_securityBannerClosed)
                    _securityBanner(),
                  if (_novelDetected &&
                      !_inNovelReader &&
                      _autoScroll == null &&
                      _turnTimer == null)
                    _novelQuickAction(),
                  if (_progress < 1)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: LinearProgressIndicator(value: _progress),
                    ),
                  // 전체화면 끄기는 오른쪽 위 (오른쪽 아래 페이지 화살표를 가리지 않게)
                  if (_immersive)
                    Positioned(
                      right: 12,
                      top: 12,
                      child: SafeArea(
                        child: Opacity(
                          opacity: 0.6,
                          child: FloatingActionButton.small(
                            tooltip: '전체화면 끄기',
                            onPressed: () => _setImmersive(false),
                            child: const Icon(Icons.fullscreen_exit),
                          ),
                        ),
                      ),
                    ),
                ]),
              ),
            ),
          ),
        ),
      )),
    );
  }

  /// 웹뷰가 실제로 보이는 크기 (페이지 고정 버튼 지키기에 알려 줌)
  Size _webArea = Size.zero;

  void _onWebAreaSize(Size s) {
    if (!mounted || s == _webArea) return;
    _webArea = s;
    _sendWebArea();
  }

  void _sendWebArea() {
    final s = _webArea;
    if (s.isEmpty) return;
    _c?.evaluateJavascript(source: setViewJs(s.width, s.height));
  }

  /// 빠른 액션: 소설 본문 페이지면 왼쪽 아래에 '소설 리더' 버튼
  // (오른쪽 아래는 페이지의 위/아래 이동 화살표 자리라 왼쪽에 둬요)
  Widget _novelQuickAction() => Positioned(
        left: 16,
        bottom: 16,
        child: SafeArea(
          child: FloatingActionButton.extended(
            key: const Key('novel-quick-action'),
            heroTag: 'novel-reader',
            tooltip: '소설 리더 모드',
            onPressed: _openNovelReader,
            icon: const Icon(Icons.auto_stories_outlined),
            label: const Text('소설 리더'),
          ),
        ),
      );

  /// 자동 스크롤 중임을 알려 주는 알약 모양 표시 (속도 조절 · 멈춤)
  Widget _autoScrollPill() {
    final rs = ReaderSettings.instance;
    void speed(double d) => rs.update(
        (s) => s.autoScrollSpeed = (s.autoScrollSpeed + d).clamp(10.0, 400.0));
    return Positioned(
      left: 0,
      right: 0,
      bottom: 16,
      child: SafeArea(
        child: Center(
          child: ListenableBuilder(
            listenable: rs,
            builder: (context, _) => Material(
              color: Colors.black.withValues(alpha: 0.7),
              shape: const StadiumBorder(),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  tooltip: '자동 스크롤 멈추기',
                  color: Colors.white,
                  icon: const Icon(Icons.pause),
                  onPressed: _toggleAutoScroll,
                ),
                Text('자동 스크롤 ${rs.autoScrollSpeed.round()}px/초',
                    style: const TextStyle(color: Colors.white, fontSize: 13)),
                IconButton(
                  tooltip: '느리게',
                  color: Colors.white70,
                  icon: const Icon(Icons.remove),
                  onPressed: () => speed(-10),
                ),
                IconButton(
                  tooltip: '빠르게',
                  color: Colors.white70,
                  icon: const Icon(Icons.add),
                  onPressed: () => speed(10),
                ),
                if (rs.keepScreenOn)
                  const Padding(
                    padding: EdgeInsets.only(right: 12),
                    child: Tooltip(
                      message: '화면 켜짐 유지 중',
                      child: Icon(Icons.light_mode,
                          size: 16, color: Color(0xFF8BD5A8)),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  /// 자동 넘기기 조절 막대: [정지] 앞장·5초 [방향] [− 간격 +] [반복] [한 화면 ↑/↓]
  Widget _autoTurnPill() {
    const on = Color(0xFF8BD5A8);
    Widget btn(IconData icon, String tip, VoidCallback onTap,
            {Color color = Colors.white70}) =>
        IconButton(
          tooltip: tip,
          color: color,
          visualDensity: VisualDensity.compact,
          icon: Icon(icon),
          onPressed: onTap,
        );
    return Positioned(
      left: 0,
      right: 0,
      bottom: 16,
      child: SafeArea(
        child: Center(
          child: Material(
            color: Colors.black.withValues(alpha: 0.75),
            borderRadius: BorderRadius.circular(24),
            clipBehavior: Clip.antiAlias,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(
                width: 340,
                child: LinearProgressIndicator(
                  value: _turnProgress,
                  minHeight: 2,
                  backgroundColor: Colors.white12,
                  color: on,
                ),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  btn(Icons.pause, '자동 넘기기 멈추기', _stopTurn,
                      color: Colors.white),
                  Text(
                    '자동 넘김 ${_forward ? '앞장 ↓' : '뒷장 ↑'} · '
                    '${rs.autoTurnSeconds}초',
                    style: const TextStyle(color: on, fontSize: 13),
                  ),
                  btn(
                      _forward ? Icons.fast_forward : Icons.fast_rewind,
                      _forward
                          ? '앞장(아래) → 뒷장(위)으로 바꾸기'
                          : '뒷장(위) → 앞장(아래)으로 바꾸기',
                      _flipTurnDirection),
                  btn(Icons.remove, '간격 짧게', () => _stepTurnSeconds(-1)),
                  btn(Icons.add, '간격 길게', () => _stepTurnSeconds(1)),
                  btn(
                    rs.autoTurnLoop ? Icons.repeat_on : Icons.repeat,
                    rs.autoTurnLoop
                        ? '끝에 닿으면 반대쪽 끝으로 (누르면: 멈춤)'
                        : '끝에 닿으면 멈춤 (누르면: 반복)',
                    () => rs.update((s) => s.autoTurnLoop = !s.autoTurnLoop),
                    color: rs.autoTurnLoop ? on : Colors.white70,
                  ),
                  btn(Icons.keyboard_arrow_up, '지금 한 화면 위로',
                      () => _turnOnce(forward: false)),
                  btn(Icons.keyboard_arrow_down, '지금 한 화면 아래로',
                      () => _turnOnce(forward: true)),
                  const SizedBox(width: 4),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
