/// 사이트의 '보안 확인'(Cloudflare Turnstile · 'Just a moment…' · hCaptcha · reCAPTCHA)
/// 호환을 위한 판단 · 예외 규칙 모음.
///
/// 이 앱은 보안 확인을 '건너뛰지' 않아요. 사용자가 직접 확인을 통과할 수 있도록
/// 우리 쪽 기능(광고 차단 · 리다이렉트 막기 · 팝업 치우기 · 알림창 막기 스크립트 ·
/// 꾸민 브라우저 정보)이 확인 과정에 끼어들지 않게 비켜 주는 것만 해요.
library;

/// 보안 확인 제공자 주소인지 (요청 · 리다이렉트 · iframe 모두)
/// - challenges.cloudflare.com (Turnstile · 관리형 챌린지)
/// - 사이트의 /cdn-cgi/ 경로 (Cloudflare 챌린지 스크립트 · 확인 처리), __cf_chl_ 매개변수
/// - hCaptcha · reCAPTCHA
bool isSecurityCheckUrl(String url) {
  final u = Uri.tryParse(url);
  if (u == null || !(u.scheme == 'http' || u.scheme == 'https')) return false;
  final h = u.host.toLowerCase();
  bool under(String d) => h == d || h.endsWith('.$d');
  if (under('challenges.cloudflare.com') ||
      under('hcaptcha.com') ||
      under('recaptcha.net')) {
    return true;
  }
  if ((h == 'www.google.com' || h == 'www.gstatic.com') &&
      u.path.startsWith('/recaptcha/')) {
    return true;
  }
  if (u.path.startsWith('/cdn-cgi/')) return true;
  if (u.query.contains('__cf_chl_')) return true;
  return false;
}

final _checkTitle = RegExp(
  r'just a moment|잠시만 기다리|보안 확인|attention required|checking your browser|'
  r'verify(ing)? (that )?you are (a )?human|사람인지 확인|ddos-guard|'
  r'please wait while we verify|one more step',
  caseSensitive: false,
);

/// 보안 확인 페이지 제목처럼 보이는지 ("Just a moment...", "잠시만 기다리십시오…", "보안 확인 수행 중")
bool looksLikeSecurityCheckTitle(String? title) =>
    title != null && _checkTitle.hasMatch(title);

/// 웹뷰 차단 규칙(정규식)에 붙일 예외: 보안 확인 주소는 어떤 규칙에도 걸리지 않게.
/// 안드로이드 웹뷰는 '이전 규칙 무시(ignore-previous-rules)'를 지원하지 않아서
/// 규칙마다 앞에 부정 전방탐색을 붙여요. (Java 정규식 · matches()로 전체 비교)
const String securityExemptPrefix =
    r'(?!https?://(?:[^/?#]*\.)?(?:challenges\.cloudflare\.com|hcaptcha\.com|recaptcha\.net)(?:[:/?#]|$))'
    r'(?!https?://[^/?#]+/cdn-cgi/)'
    r'(?!https?://(?:www\.google\.com|www\.gstatic\.com)/recaptcha/)'
    r'(?![^#]*[?&]__cf_chl_)';

/// 차단 규칙 [filter] 앞에 보안 확인 예외를 붙여요 ('^'는 하나로)
String exemptSecurityChecks(String filter) {
  final body = filter.startsWith('^') ? filter.substring(1) : filter;
  return '^$securityExemptPrefix$body';
}

/// 지금 문서가 보안 확인 화면(또는 그 iframe)인지 JS로 판단하는 식.
/// 문서 시작 시점(아직 DOM 없음)에도 주소만으로 판단할 수 있게 짰어요.
const String securityCheckJsExpr = r'''(function(){try{
var h=(location.hostname||'').toLowerCase(),p=location.pathname||'',q=location.search||'';
if(/(^|\.)(challenges\.cloudflare\.com|hcaptcha\.com|recaptcha\.net)$/.test(h))return true;
if(/^\/(cdn-cgi\/|recaptcha\/)/.test(p))return true;
if(/[?&]__cf_chl_/.test(q))return true;
if(window._cf_chl_opt)return true;
var d=document;
if(d&&d.querySelector&&d.querySelector('#challenge-form,#challenge-stage,#challenge-running,#cf-challenge-running,script[src*="/cdn-cgi/challenge-platform/"]'))return true;
if(/just a moment|잠시만 기다리|보안 확인|checking your browser|attention required/i.test(d&&d.title||''))return true;
}catch(e){}return false;})()''';

/// 우리 스크립트를 보안 확인 화면 · iframe에서는 실행하지 않게 감싸요.
/// (내장 함수 alert · confirm · window.open 등을 바꾸면 봇 검사에서 자동화로 보일 수 있어요)
/// 블록 문이라 evaluateJavascript의 결과값(마지막 식)은 그대로 돌아와요.
String skipOnSecurityCheck(String js) => 'if (!$securityCheckJsExpr) {\n$js\n}';

/// 팝업 치우기에서 절대 숨기지 않을 요소 (JS 선택자)
const String securityWidgetSelector =
    '.cf-turnstile,iframe[src*="challenges.cloudflare.com"],.g-recaptcha,'
    'iframe[src*="/recaptcha/"],.h-captcha,iframe[src*="hcaptcha.com"],'
    '#challenge-form,#challenge-stage';

/// 우리 숨김 규칙이 건너뛸 표시 (보안 확인 위젯과 그 조상에 붙여요)
const String keepAttr = 'data-toonhub-keep';

/// 보안 확인 위젯과 그 조상에 [keepAttr]를 붙여, 우리 숨김 CSS(광고 이름처럼 보이는
/// 레이어 등)에 함께 가려지지 않게 해요. 사이트가 스스로 숨긴 것(보이지 않는 모드 등)은
/// 건드리지 않아요 — 우리 규칙만 비켜 가요. 늦게 그려지는 위젯도 지켜봐요.
const String keepSecurityWidgetsJs = r'''
(function(){
  var SEL = '.cf-turnstile,iframe[src*="challenges.cloudflare.com"],.g-recaptcha,iframe[src*="/recaptcha/"],.h-captcha,iframe[src*="hcaptcha.com"]';
  function mark(){
    var w = document.querySelectorAll(SEL);
    for (var i = 0; i < w.length; i++) {
      for (var e = w[i]; e && e !== document.documentElement; e = e.parentElement) {
        if (!e.hasAttribute('data-toonhub-keep')) e.setAttribute('data-toonhub-keep', '');
      }
    }
  }
  mark();
  if (!window.__toonhubKeepWatch && window.MutationObserver) {
    window.__toonhubKeepWatch = 1;
    var t = null;
    new MutationObserver(function(){
      if (t) return;
      t = setTimeout(function(){ t = null; mark(); }, 150);
    }).observe(document.documentElement, { childList: true, subtree: true });
  }
})();
''';

/// CSS 선택자 목록을 맨 바깥 쉼표로 나누기 (괄호 · 대괄호 · 따옴표 안 쉼표는 그대로)
List<String> splitSelectorList(String s) {
  final out = <String>[];
  var depth = 0;
  String? quote;
  var start = 0;
  for (var i = 0; i < s.length; i++) {
    final ch = s[i];
    if (quote != null) {
      if (ch == quote) quote = null;
      continue;
    }
    if (ch == '"' || ch == "'") {
      quote = ch;
    } else if (ch == '(' || ch == '[') {
      depth++;
    } else if (ch == ')' || ch == ']') {
      depth--;
    } else if (ch == ',' && depth == 0) {
      out.add(s.substring(start, i).trim());
      start = i + 1;
    }
  }
  out.add(s.substring(start).trim());
  return [for (final x in out) if (x.isNotEmpty) x];
}

/// 숨김 선택자 하나에 '보안 확인 위젯과 그 조상은 빼기'를 붙여요
String exceptKept(String selector) => [
      for (final part in splitSelectorList(selector)) '$part:not([$keepAttr])'
    ].join(', ');

/// 같은 사이트에서 보안 확인이 짧은 시간에 반복되는지 세요 (무한 반복 감지)
class SecurityLoopCounter {
  final int windowMs;
  final int threshold;
  final Map<String, List<int>> _hits = {};
  SecurityLoopCounter({this.windowMs = 90000, this.threshold = 3});

  /// [site]에서 보안 확인 화면이 한 번 더 떴다고 기록. 반복 횟수를 돌려줘요.
  int hit(String site, int nowMs) {
    final l = _hits.putIfAbsent(site, () => [])
      ..removeWhere((t) => nowMs - t > windowMs)
      ..add(nowMs);
    return l.length;
  }

  bool looping(String site, int nowMs) =>
      (_hits[site]?.where((t) => nowMs - t <= windowMs).length ?? 0) >=
      threshold;

  void clear(String site) => _hits.remove(site);
}

/// 외부 브라우저로 넘길 주소: 챌린지 일회용 매개변수(__cf_chl_…)는 빼요
/// (그대로 넘기면 만료된 확인 토큰으로 다시 확인 화면이 떠요)
String cleanSecurityParams(String url) {
  final u = Uri.tryParse(url);
  if (u == null || !u.hasQuery) return url;
  final keep = <String, List<String>>{
    for (final e in u.queryParametersAll.entries)
      if (!e.key.startsWith('__cf_chl_')) e.key: e.value
  };
  if (keep.length == u.queryParametersAll.length) return url;
  if (keep.isNotEmpty) return u.replace(queryParameters: keep).toString();
  // 남는 매개변수가 없으면 '?'까지 빼기 (replace(queryParameters: null)은 그대로 둬요)
  final s = u.replace(query: '').toString();
  final q = s.indexOf('?');
  return q < 0 ? s : s.substring(0, q) + s.substring(q + 1);
}
