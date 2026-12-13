import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';

import '../assist/assist_overlay.dart';
import '../models.dart';
import '../reader/reader_settings.dart';
import '../store.dart';
import '../web/url_utils.dart';

/// 각 서비스의 공식 웹사이트를 앱 안에서 여는 뷰어.
/// 로그인 쿠키는 기기에 유지되므로 한 번 로그인하면 계속 유지돼요.
class ViewerScreen extends StatefulWidget {
  final AppStore store;
  final Site site;
  final String initialUrl;

  const ViewerScreen({
    super.key,
    required this.store,
    required this.site,
    required this.initialUrl,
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

  // 웹 페이지를 JS로 조금씩 내립니다. (사이트 내용은 건드리지 않고 스크롤만)
  void _toggleAutoScroll() {
    if (_autoScroll != null) {
      _autoScroll!.cancel();
      setState(() => _autoScroll = null);
      return;
    }
    const tick = Duration(milliseconds: 50);
    _autoScroll = Timer.periodic(tick, (_) {
      final px = ReaderSettings.instance.autoScrollSpeed * 0.05;
      _c?.evaluateJavascript(source: 'window.scrollBy(0, $px)');
    });
    setState(() {});
  }

  AppStore get store => widget.store;

  bool get _isMobile =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static const _webSchemes = {
    'http', 'https', 'about', 'data', 'javascript', 'blob', 'file'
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
    if (isResumableUrl(widget.site.url, _url)) {
      store.recordVisit(widget.site.id, _title, _url);
    }
  }

  @override
  void initState() {
    super.initState();
    _desktop = _isMobile &&
        (store.desktopPref[widget.site.id] ?? _isTablet);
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
    _autoScroll?.cancel();
    if (_isMobile) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }

  void _setImmersive(bool v) {
    setState(() => _immersive = v);
    if (_isMobile) {
      SystemChrome.setEnabledSystemUIMode(
          v ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
    }
  }

  Future<void> _refreshNav() async {
    final c = _c;
    if (c == null) return;
    final b = await c.canGoBack();
    final f = await c.canGoForward();
    if (mounted) {
      setState(() {
        _canBack = b;
        _canFwd = f;
      });
    }
  }

  /// 뒤로가기(기기 버튼 · 제스처 · Esc 아님):
  /// 기본은 페이지 기록을 되감지 않고 바로 뷰어를 닫아 이전 화면(서비스 목록 ·
  /// 책갈피 · 기록)으로 돌아가요. 설정에서 '웹 페이지 뒤로 먼저'를 켜면 예전처럼
  /// 사이트 안에서 한 단계씩 뒤로 갑니다. 사이트 안 뒤로는 상단 ← 버튼으로.
  Future<void> _handleBack() async {
    if (!ReaderSettings.instance.backClosesViewer) {
      if (_immersive) {
        _setImmersive(false);
        return;
      }
      final c = _c;
      if (c != null && await c.canGoBack()) {
        await c.goBack();
        return;
      }
    }
    _close();
  }

  void _close() {
    _autoScroll?.cancel();
    if (_immersive) _setImmersive(false);
    if (mounted) Navigator.of(context).pop();
  }

  Future<NavigationActionPolicy> _onNavigate(
      InAppWebViewController c, NavigationAction action) async {
    final uri = action.request.url;
    if (uri == null) return NavigationActionPolicy.ALLOW;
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
    if (store.lastUrl[widget.site.id] == url) {
      store.forgetLastUrl(widget.site.id);
    }
    store.removeHistoryUrl(url);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 6),
        content: Text('페이지를 찾을 수 없어요 ($code). '
            '주소가 바뀌었거나 없어진 페이지예요.'),
        action: SnackBarAction(
          label: '첫 화면',
          onPressed: () => c.loadUrl(
              urlRequest: URLRequest(url: WebUri(widget.site.url))),
        ),
      ));
  }

  void _onError(InAppWebViewController c, WebResourceRequest req,
      WebResourceError err) {
    if (req.isForMainFrame == false) return;
    final s = req.url.toString();
    if (req.url.scheme == 'http' &&
        err.description.contains('CLEARTEXT')) {
      c.loadUrl(urlRequest: URLRequest(url: _toHttps(req.url)));
      return;
    }
    if (err.type == WebResourceErrorType.UNSUPPORTED_SCHEME ||
        !_webSchemes.contains(req.url.scheme)) {
      c.goBack();
      _handleAppLink(c, s);
      return;
    }
    if (err.type == WebResourceErrorType.CANCELLED) return;
    _toast('페이지를 열지 못했어요: ${err.description}\n$s');
  }

  void _menu(String v) async {
    switch (v) {
      case 'full':
        _setImmersive(true);
      case 'home':
        _c?.loadUrl(urlRequest: URLRequest(url: WebUri(widget.site.url)));
      case 'copy':
        await Clipboard.setData(ClipboardData(text: _url));
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('주소를 복사했어요.')));
        }
      case 'external':
        try {
          await launchUrl(Uri.parse(_url),
              mode: LaunchMode.externalApplication);
        } catch (_) {}
      case 'desktop':
        _toggleDesktop();
      case 'auto':
        _toggleAutoScroll();
      case 'awake':
        ReaderSettings.instance.update((s) => s.keepScreenOn = !s.keepScreenOn);
      case 'assist':
        showQuickAssistSheet(context);
      case 'top':
        _c?.evaluateJavascript(
            source: 'window.scrollTo({top:0,behavior:"smooth"})');
    }
  }

  PreferredSizeWidget _appBar() {
    final bookmarked = store.isBookmarked(_url);
    final host = Uri.tryParse(_url)?.host ?? '';
    return AppBar(
      leading: IconButton(
        tooltip: '닫기',
        icon: const Icon(Icons.close),
        onPressed: _close,
      ),
      titleSpacing: 0,
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _title.isEmpty ? widget.site.name : _title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16),
          ),
          Text(host,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
      actions: [
        IconButton(
          tooltip: '뒤로',
          icon: const Icon(Icons.arrow_back),
          onPressed: _canBack ? () => _c?.goBack() : null,
        ),
        IconButton(
          tooltip: '앞으로',
          icon: const Icon(Icons.arrow_forward),
          onPressed: _canFwd ? () => _c?.goForward() : null,
        ),
        IconButton(
          tooltip: '새로고침',
          icon: const Icon(Icons.refresh),
          onPressed: () => _c?.reload(),
        ),
        IconButton(
          tooltip: bookmarked ? '책갈피 해제' : '책갈피',
          icon: Icon(bookmarked ? Icons.star : Icons.star_border),
          onPressed: () => setState(
              () => store.toggleBookmark(widget.site.id, _title, _url)),
        ),
        PopupMenuButton<String>(
          onSelected: _menu,
          itemBuilder: (_) => [
            if (_isMobile)
              CheckedPopupMenuItem(
                value: 'desktop',
                checked: _desktop,
                child: const Text('PC 버전으로 보기'),
              ),
            const PopupMenuItem(value: 'full', child: Text('전체화면으로 보기')),
            CheckedPopupMenuItem(
              value: 'auto',
              checked: _autoScroll != null,
              child: const Text('자동 스크롤'),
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
            PopupMenuItem(value: 'external', child: Text('브라우저로 열기')),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: KeepScreenOn(child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              _setImmersive(false),
          const SingleActivator(LogicalKeyboardKey.f11): () =>
              _setImmersive(!_immersive),
          const SingleActivator(LogicalKeyboardKey.f5): () => _c?.reload(),
          const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true):
              () => _c?.goBack(),
          const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true):
              () => _c?.goForward(),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            appBar: _immersive ? null : _appBar(),
            body: Stack(children: [
              // PC 보기는 PC용 UA가 준비된 뒤에 열어야 모바일 주소로 갔다가
              // 다시 바뀌는 일(잘못된 리다이렉트)이 없어요.
              if (_desktop && _desktopUA == null)
                const Center(child: CircularProgressIndicator())
              else
              InAppWebView(
                key: ValueKey(_desktop),
                initialUrlRequest: URLRequest(url: WebUri(_startUrl)),
                initialSettings: InAppWebViewSettings(
                  userAgent: _desktop ? (_desktopUA ?? '') : '',
                  preferredContentMode: _desktop
                      ? UserPreferredContentMode.DESKTOP
                      : UserPreferredContentMode.RECOMMENDED,
                  javaScriptEnabled: true,
                  domStorageEnabled: true,
                  databaseEnabled: true,
                  thirdPartyCookiesEnabled: true,
                  useShouldOverrideUrlLoading: true,
                  supportZoom: true,
                  builtInZoomControls: true,
                  displayZoomControls: false,
                  useWideViewPort: true,
                  loadWithOverviewMode: true,
                  mediaPlaybackRequiresUserGesture: false,
                  allowsInlineMediaPlayback: true,
                  allowsBackForwardNavigationGestures: true,
                  supportMultipleWindows: true,
                  javaScriptCanOpenWindowsAutomatically: true,
                  mixedContentMode: MixedContentMode.MIXED_CONTENT_COMPATIBILITY_MODE,
                ),
                onWebViewCreated: (c) => _c = c,
                shouldOverrideUrlLoading: _onNavigate,
                onCreateWindow: _onCreateWindow,
                onReceivedError: _onError,
                onReceivedHttpError: _onHttpError,
                onProgressChanged: (c, p) =>
                    setState(() => _progress = p / 100),
                onTitleChanged: (c, t) {
                  if (t == null) return;
                  setState(() => _title = t);
                  _record();
                },
                onUpdateVisitedHistory: (c, url, _) {
                  if (url == null) return;
                  setState(() => _url = url.toString());
                  _record();
                  _refreshNav();
                },
                onLoadStop: (c, url) async {
                  final t = await c.getTitle();
                  if (url != null) {
                    _url = url.toString();
                    if (t != null) _title = t;
                    _record();
                  }
                  _refreshNav();
                },
              ),
              const Positioned.fill(child: NightFilterOverlay()),
              if (_autoScroll != null) _autoScrollPill(),
              if (_progress < 1)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: LinearProgressIndicator(value: _progress),
                ),
              if (_immersive)
                Positioned(
                  right: 12,
                  bottom: 12,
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
      )),
    );
  }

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
}
