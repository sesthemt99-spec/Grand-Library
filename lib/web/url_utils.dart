/// 웹 뷰어의 주소 처리 규칙을 한곳에 모은 순수 함수들 (테스트 가능).
///
/// 404의 주된 원인이던 것들:
/// 1) PC 보기에서 m.주소의 'm.'만 떼어 내 경로가 다른 PC 사이트로 보내던 것
///    (예: m.series.naver.com/comic/home → series.naver.com/comic/home ✗)
/// 2) 로그인 콜백·일회용 주소까지 '이어보기' 위치로 저장해 다시 열던 것
/// 3) intent:// 링크를 조합할 때 '//'가 빠지면 상대 경로가 되던 것
/// 4) http 링크를 무조건 https로 바꾸던 것 (https가 없는 리다이렉트 주소는 404)
library;

/// 사용자가 입력한 주소를 정리합니다. 쓸 수 없는 주소면 null.
/// 'comic.naver.com', ' https://x.com ', 'HTTPS://X.COM/a b' 등을 받아 줍니다.
String? normalizeUserUrl(String input) {
  var s = input.trim().replaceAll(' ', '%20');
  // 입력칸에 미리 있던 'https://' 뒤에 주소를 붙여 넣은 경우: https://https://x.com
  final dup = RegExp(r'^https?://(?=https?://)', caseSensitive: false);
  while (dup.hasMatch(s)) {
    s = s.replaceFirst(dup, '');
  }
  if (s.isEmpty) return null;
  final lower = s.toLowerCase();
  if (lower == 'https://' || lower == 'http://') return null;
  if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
    if (s.startsWith('//')) s = s.substring(2);
    s = 'https://$s';
  }
  final u = Uri.tryParse(s);
  if (u == null || u.host.isEmpty || !u.host.contains('.')) return null;
  // 스킴과 호스트는 소문자로, 경로가 없으면 '/'
  return u
      .replace(
        scheme: u.scheme.toLowerCase(),
        host: u.host.toLowerCase(),
        path: u.path.isEmpty ? '/' : u.path,
      )
      .toString();
}

/// 'comic.naver.com' → 'naver.com', 'mangaplus.shueisha.co.jp' → 'shueisha.co.jp'
String baseDomain(String host) {
  final parts = host.toLowerCase().split('.');
  if (parts.length <= 2) return host.toLowerCase();
  // co.jp, co.kr, com.au 같은 2단계 국가 도메인
  final secondLevel = {'co', 'or', 'ne', 'go', 'ac', 'com', 'net', 'org'};
  final n = parts.length;
  if (parts[n - 1].length == 2 && secondLevel.contains(parts[n - 2])) {
    return parts.sublist(n - 3).join('.');
  }
  return parts.sublist(n - 2).join('.');
}

bool sameSite(String a, String b) {
  final ua = Uri.tryParse(a), ub = Uri.tryParse(b);
  if (ua == null || ub == null || ua.host.isEmpty || ub.host.isEmpty) {
    return false;
  }
  return baseDomain(ua.host) == baseDomain(ub.host);
}

final _transientPath = RegExp(
  r'(login|logout|signin|signup|oauth|callback|authorize|auth/|/auth$|'
  r'nidlogin|sso|certification|verify|payment|checkout|/pay/)',
  caseSensitive: false,
);

/// '이어보기'·최근 기록으로 저장해도 되는 주소인지.
/// 서비스 도메인 밖(로그인·결제 대행 등)이나 로그인 콜백처럼 한 번만 쓰는
/// 주소는 다시 열면 404·오류가 나므로 저장하지 않습니다.
bool isResumableUrl(String siteUrl, String url) {
  final u = Uri.tryParse(url);
  if (u == null || (u.scheme != 'https' && u.scheme != 'http')) return false;
  if (!sameSite(siteUrl, url)) return false;
  if (_transientPath.hasMatch(u.path)) return false;
  final q = u.queryParameters.keys.map((k) => k.toLowerCase());
  if (q.contains('code') && q.contains('state')) return false; // OAuth 응답
  return true;
}

/// PC 보기로 바꿀 때 열 주소.
/// 모바일 전용 호스트(m.)라도 경로까지 PC와 같다는 보장이 없어서,
/// 첫 화면일 때만 PC 호스트로 바꾸고 나머지는 그대로 둡니다
/// (PC 브라우저 정보로 요청하면 사이트가 알맞은 PC 주소로 보내 줘요).
String desktopUrlFor(String url) {
  final u = Uri.tryParse(url);
  if (u == null || !u.host.startsWith('m.')) return url;
  final isHome = u.path.isEmpty || u.path == '/';
  if (!isHome) return url;
  return u.replace(host: u.host.substring(2), path: '/').toString();
}

/// intent:// 링크를 해석한 결과
class IntentTarget {
  /// 앱 안에서 열 웹 주소 (있으면 이걸 엽니다)
  final String? webUrl;

  /// 설치된 앱으로 넘길 주소 (예: kakaotalk://...)
  final String? appUrl;
  const IntentTarget({this.webUrl, this.appUrl});
}

/// 안드로이드 intent:// 링크 해석.
/// 형식: intent://host/path?query#Intent;scheme=xxx;package=yyy;S.browser_fallback_url=zzz;end
IntentTarget? parseIntentUrl(String s) {
  if (!s.startsWith('intent:')) return null;
  final hash = s.indexOf('#Intent;');
  final params = <String, String>{};
  if (hash >= 0) {
    for (final kv in s.substring(hash + 8).split(';')) {
      final i = kv.indexOf('=');
      if (i > 0) params[kv.substring(0, i)] = kv.substring(i + 1);
    }
  }
  String? fallback;
  final fb = params['S.browser_fallback_url'];
  if (fb != null) {
    final decoded = Uri.decodeComponent(fb);
    final u = Uri.tryParse(decoded);
    // 절대 주소(http/https)만 받습니다. 상대 경로면 404가 나요.
    if (u != null &&
        u.hasScheme &&
        u.host.isNotEmpty &&
        (u.scheme == 'https' || u.scheme == 'http')) {
      fallback = decoded;
    }
  }
  final scheme = params['scheme'];
  var body = s.substring('intent:'.length, hash >= 0 ? hash : s.length);
  if (scheme == 'http' || scheme == 'https') {
    // 'intent:host/path' 처럼 // 가 빠진 경우도 절대 주소로 만듭니다.
    if (!body.startsWith('//')) body = '//$body';
    final web = '$scheme:$body';
    final u = Uri.tryParse(web);
    if (u != null && u.host.isNotEmpty) {
      return IntentTarget(webUrl: web);
    }
    return fallback == null ? null : IntentTarget(webUrl: fallback);
  }
  final app = (scheme != null && body.isNotEmpty) ? '$scheme:$body' : null;
  if (app == null && fallback == null) return null;
  return IntentTarget(webUrl: fallback, appUrl: app);
}

/// 웹뷰 기본 UA(모바일)에서 PC용 UA를 만듭니다.
/// 고정된 옛 Chrome 버전 대신 기기의 실제 버전을 써서, 오래된 브라우저로
/// 보고 막거나 다른 페이지로 보내는 사이트를 피합니다.
String desktopUserAgentFrom(String mobileUA) {
  final chrome = RegExp(r'Chrome/([\d.]+)').firstMatch(mobileUA)?.group(1);
  final version = chrome ?? '140.0.0.0';
  // 안드로이드 Chrome의 '데스크톱 사이트'와 같은 모양(X11; Linux). 예전엔 Windows로 꾸몄는데,
  // 웹뷰가 함께 보내는 정보(navigator.platform 'Linux …', Client Hints 'Android')와 어긋나
  // Cloudflare 같은 보안 확인이 봇으로 보고 무한 반복되곤 했어요.
  return 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/$version Safari/537.36';
}
