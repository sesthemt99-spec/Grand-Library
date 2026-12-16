import 'security_check.dart';

/// 하단 바 자동 숨김 판단 (설정 없이 기본 동작).
/// - 아래로 [hideAfter] 이상 스크롤하면 숨김 (세로 화면을 넓게)
/// - 위로 [showAfter] 이상 스크롤하거나, 페이지 맨 위에 닿거나, 화면을 탭하면 다시 표시
/// - 바가 나타나고 사라지며 웹뷰 높이가 바뀔 때 생기는 스크롤(맨 아래에서 밀려 올라감 등)에
///   다시 반응해 깜빡이지 않도록, 바뀐 직후 [cooldown] 동안은 스크롤을 무시해요.
class BarAutoHide {
  static const double hideAfter = 48; // 논리 픽셀(dp)
  static const double showAfter = 24;
  static const Duration cooldown = Duration(milliseconds: 450);

  final DateTime Function() _now;
  BarAutoHide({DateTime Function()? now}) : _now = now ?? DateTime.now;

  bool visible = true;
  double _acc = 0; // 같은 방향으로 쌓인 거리 (+ 아래, - 위)
  DateTime? _changedAt;

  bool get _cooling =>
      _changedAt != null && _now().difference(_changedAt!) < cooldown;

  bool _set(bool v) {
    _acc = 0;
    if (visible == v) return false;
    visible = v;
    _changedAt = _now();
    return true;
  }

  /// 스크롤 [dy](dp, 아래가 +). [atTop]: 맨 위에 닿음. 보임 상태가 바뀌면 true.
  bool onScroll(double dy, {bool atTop = false}) {
    if (atTop) return _set(true);
    if (_cooling || dy == 0) return false;
    if ((dy > 0) != (_acc > 0) && _acc != 0) _acc = 0; // 방향이 바뀌면 새로 셈
    _acc += dy;
    if (visible && _acc >= hideAfter) return _set(false);
    if (!visible && _acc <= -showAfter) return _set(true);
    return false;
  }

  /// 탭 · 새 페이지 · 뒤로가기 등: 다시 보이기. 바뀌면 true.
  bool show() => _set(true);
}

/// 페이지 스크롤을 앱에 알려 주는 스크립트.
/// 문서 전체뿐 아니라 웹툰 사이트가 자주 쓰는 '안쪽 스크롤 상자'도 잡아요.
/// 보내는 값: [움직인 거리(CSS px), 맨 위인지, 페이지 폭(CSS px), 확대 배율]
const String scrollReportCore = r'''
(function(){
  if (window.__glScrollReport) return;
  window.__glScrollReport = true;
  var last = new WeakMap(), pend = 0, top = false, raf = 0;
  function yOf(t){
    if (t === document || t === document.documentElement || t === document.body || t === window)
      return window.scrollY || (document.scrollingElement || document.documentElement).scrollTop || 0;
    return t.scrollTop || 0;
  }
  function send(){
    raf = 0;
    if (!window.flutter_inappwebview || (!pend && !top)) return;
    var vv = window.visualViewport;
    window.flutter_inappwebview.callHandler('glScroll', pend, top,
      window.innerWidth || 0, vv ? vv.scale : 1);
    pend = 0; top = false;
  }
  document.addEventListener('scroll', function(e){
    var t = e.target, key = (t === document || t === document.documentElement || t === document.body) ? document : t;
    var y = yOf(t), p = last.get(key);
    last.set(key, y);
    if (p === undefined) return;
    pend += y - p;
    if (y <= 1 && key === document) top = true;
    if (!raf) raf = requestAnimationFrame(send);
  }, {capture: true, passive: true});
})();
''';

String scrollReportJs() => skipOnSecurityCheck(scrollReportCore);

/// CSS px 이동 거리 → 화면 dp (PC판처럼 축소해 보는 페이지도 같은 손가락 거리로)
double cssToDp(double css,
    {required double pageWidth,
    required double scale,
    required double viewWidth}) {
  if (pageWidth <= 0 || viewWidth <= 0) return css;
  return css * (scale <= 0 ? 1 : scale) * viewWidth / pageWidth;
}
