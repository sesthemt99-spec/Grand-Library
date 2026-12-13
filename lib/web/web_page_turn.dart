import 'dart:convert';

/// 웹 뷰어 뒤로가기에서 할 일
enum WebBackAction { close, exitImmersive, webBack }

/// 뒤로가기(기기 버튼 · 제스처)를 눌렀을 때 할 일.
/// - '뒤로가기로 바로 닫기'가 켜져 있으면 무조건 닫기 (전체화면이어도, 기록이 있어도)
/// - 꺼져 있으면: 전체화면 해제 → 사이트 안 뒤로 → 더 없으면 닫기
WebBackAction webBackAction({
  required bool closeOnBack,
  required bool immersive,
  required bool canGoBack,
}) {
  if (closeOnBack) return WebBackAction.close;
  if (immersive) return WebBackAction.exitImmersive;
  if (canGoBack) return WebBackAction.webBack;
  return WebBackAction.close;
}

/// 화면(뷰포트) 단위 자동 넘기기에서 다음에 스크롤할 위치. null이면 멈춤.
/// - [top] 지금 스크롤 위치, [maxTop] 맨 아래 위치, [viewport] 화면 높이
/// - 한 번에 화면 높이에서 [overlap] 비율만큼 겹치게 이동 (줄이 잘려 놓치지 않게)
/// - 앞장: 맨 아래면 반복이면 맨 위로, 아니면 멈춤
/// - 뒷장: 맨 위면 반복이면 맨 아래로, 아니면 멈춤
double? webPageTurnTarget({
  required double top,
  required double maxTop,
  required double viewport,
  required bool forward,
  required bool loop,
  double overlap = 0.05,
}) {
  const edge = 2.0; // 소수점 오차
  if (maxTop <= edge || viewport <= 0) return null; // 스크롤할 게 없음
  final step = viewport * (1 - overlap);
  if (forward) {
    if (top >= maxTop - edge) return loop ? 0 : null;
    return (top + step).clamp(0, maxTop).toDouble();
  }
  if (top <= edge) return loop ? maxTop : null;
  return (top - step).clamp(0, maxTop).toDouble();
}

/// 페이지에서 실제로 스크롤되는 요소를 찾아 위치를 알려 주는 스크립트.
/// 문서 전체가 스크롤되지 않고 안쪽 상자(웹툰 뷰어 등)가 스크롤되는 사이트도 처리해요.
const webScrollMetricsJs = r'''
(function(){
  function scrollable(e){ return e && (e.scrollHeight - e.clientHeight) > 2; }
  var doc = document.scrollingElement || document.documentElement;
  var el = doc;
  if (!scrollable(doc)) {
    var best = null, bh = 0, all = document.querySelectorAll('body *');
    for (var i = 0; i < all.length; i++) {
      var e = all[i];
      if (!scrollable(e) || e.clientHeight <= bh) continue;
      var oy = getComputedStyle(e).overflowY;
      if (oy === 'auto' || oy === 'scroll' || oy === 'overlay') { best = e; bh = e.clientHeight; }
    }
    if (best) el = best;
  }
  window.__toonhubScroller = el;
  var isDoc = (el === doc || el === document.body || el === document.documentElement);
  var vh = isDoc ? window.innerHeight : el.clientHeight;
  return JSON.stringify({ top: el.scrollTop, max: el.scrollHeight - vh, vh: vh });
})()
''';

/// 찾아 둔 스크롤 요소를 [top] 위치로 부드럽게 옮기는 스크립트
String webScrollToJs(double top) => '''
(function(){
  var el = window.__toonhubScroller || document.scrollingElement || document.documentElement;
  el.scrollTo({ top: ${top.toStringAsFixed(1)}, behavior: 'smooth' });
})()
''';

/// [webScrollMetricsJs] 결과 해석. 형식이 이상하면 null.
({double top, double max, double viewport})? parseScrollMetrics(Object? raw) {
  try {
    final m = (raw is String ? jsonDecode(raw) : raw) as Map;
    double n(Object? v) => (v as num).toDouble();
    return (top: n(m['top']), max: n(m['max']), viewport: n(m['vh']));
  } catch (_) {
    return null;
  }
}
