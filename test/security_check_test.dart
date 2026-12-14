import 'package:flutter_test/flutter_test.dart';
import 'package:toonhub/web/adblock.dart';
import 'package:toonhub/web/security_check.dart';
import 'package:toonhub/web/url_utils.dart';

/// 안드로이드 플러그인처럼 '주소 전체'와 비교 (Java matcher().matches(), 대소문자 무시)
bool javaMatches(String pattern, String url) =>
    RegExp('^(?:$pattern)\$', caseSensitive: false).hasMatch(url);

void main() {
  const page = 'https://comic.example.com/webtoon/1';

  group('보안 확인 주소 · 제목', () {
    test('Cloudflare · reCAPTCHA · hCaptcha 주소', () {
      for (final u in [
        'https://challenges.cloudflare.com/turnstile/v0/api.js',
        'https://challenges.cloudflare.com/cdn-cgi/challenge-platform/h/b/x',
        'https://comic.example.com/cdn-cgi/challenge-platform/h/g/orchestrate/chl_page/v1',
        'https://comic.example.com/list?__cf_chl_tk=abc',
        'https://www.google.com/recaptcha/api2/anchor?k=1',
        'https://www.gstatic.com/recaptcha/releases/x/recaptcha__ko.js',
        'https://js.hcaptcha.com/1/api.js',
        'https://www.recaptcha.net/recaptcha/api.js',
      ]) {
        expect(isSecurityCheckUrl(u), isTrue, reason: u);
      }
      for (final u in [
        page,
        'https://www.google.com/search?q=recaptcha',
        'https://cloudflare.com/',
        'https://example.com/cdn/cgi.js',
        'intent://x#Intent;end',
        'not a url',
      ]) {
        expect(isSecurityCheckUrl(u), isFalse, reason: u);
      }
    });

    test('확인 화면 제목 (영어 · 한국어)', () {
      for (final t in [
        'Just a moment...',
        '잠시만 기다리십시오…',
        '보안 확인 수행 중',
        'Attention Required! | Cloudflare',
        'Checking your browser before accessing',
        'Verifying you are human. This may take a few seconds.',
      ]) {
        expect(looksLikeSecurityCheckTitle(t), isTrue, reason: t);
      }
      for (final t in ['원피스 1화', 'Moment of truth', '', null]) {
        expect(looksLikeSecurityCheckTitle(t), isFalse, reason: '$t');
      }
    });

    test('외부 브라우저로 넘길 주소: 일회용 확인 매개변수만 빼기', () {
      expect(cleanSecurityParams('https://a.com/x?__cf_chl_tk=1'),
          'https://a.com/x');
      expect(cleanSecurityParams('https://a.com/x?page=2&__cf_chl_rt_tk=z'),
          'https://a.com/x?page=2');
      expect(cleanSecurityParams('https://a.com/x?page=2'),
          'https://a.com/x?page=2');
      expect(cleanSecurityParams('https://a.com/x'), 'https://a.com/x');
      expect(cleanSecurityParams('https://a.com/x?__cf_chl_tk=1#top'),
          'https://a.com/x#top');
    });

    test('같은 사이트에서 짧은 시간에 반복되면 반복으로 봄', () {
      final c = SecurityLoopCounter(windowMs: 90000, threshold: 3);
      expect(c.hit('a.com', 0), 1);
      expect(c.hit('a.com', 10000), 2);
      expect(c.looping('a.com', 10000), isFalse);
      expect(c.hit('a.com', 20000), 3);
      expect(c.looping('a.com', 20000), isTrue);
      expect(c.hit('b.com', 20000), 1); // 다른 사이트는 따로
      expect(c.looping('a.com', 200000), isFalse); // 시간이 지나면 풀림
      c.clear('a.com');
      expect(c.hit('a.com', 200000), 1);
    });
  });

  group('광고 차단이 보안 확인에 끼어들지 않음', () {
    final strong =
        const AdBlockConfig(level: BypassLevel.strong).policyFor(page);
    // 일부러 겹칠 만한 키워드 · 도메인을 더한 정책
    final risky = BlockPolicy(
        strong.level,
        [
          ...strong.blocks,
          'cloudflare',
          'challenge',
          'cdn-cgi',
          'captcha',
          'google.com',
        ],
        strong.selectors,
        strong.reason);
    const secUrls = [
      'https://challenges.cloudflare.com/turnstile/v0/api.js?onload=x',
      'https://comic.example.com/cdn-cgi/challenge-platform/scripts/jsd/main.js',
      'https://comic.example.com/?__cf_chl_rt_tk=xyz',
      'https://www.google.com/recaptcha/api2/anchor?k=1',
      'https://newassets.hcaptcha.com/captcha/v1/a/static/hcaptcha.html',
    ];

    test('웹뷰 차단 규칙: 보안 확인 주소는 어떤 규칙에도 안 걸림 (주소 전체 비교)', () {
      final fs = contentBlockerFilters(risky);
      for (final u in secUrls) {
        expect(fs.where((f) => javaMatches(f, u)), isEmpty, reason: u);
      }
    });

    test('웹뷰 차단 규칙: 경로가 붙은 광고 주소도 막음 (예전엔 도메인만 있을 때만)', () {
      final fs = contentBlockerFilters(strong);
      bool blocked(String u) => fs.any((f) => javaMatches(f, u));
      expect(
          blocked('https://ad.doubleclick.net/ddm/adj/x;sz=300x250'), isTrue);
      expect(
          blocked('https://pagead2.googlesyndication.com/pagead/js/a.js?c=1'),
          isTrue);
      expect(blocked('https://doubleclick.net'), isTrue);
      expect(blocked('https://doubleclick.net:443/x'), isTrue);
      expect(blocked('https://notdoubleclick.net/x'), isFalse);
      expect(blocked('https://example.com/?u=doubleclick.net'), isFalse);
      expect(blocked(page), isFalse);
    });

    test('blockReason · 이동 · 새 창 판단: 보안 확인은 항상 허용', () {
      for (final u in secUrls) {
        expect(blockReason(u, risky), isNull, reason: u);
        expect(
            decideNavigation(
                url: u,
                currentUrl: page,
                hasGesture: false,
                msSinceLoad: 100, // 열리자마자 다른 사이트로 (강화에선 원래 막힘)
                policy: risky),
            NavVerdict.allow,
            reason: u);
        expect(
            decidePopup(
                url: u, currentUrl: page, hasGesture: false, policy: risky),
            PopupVerdict.openHere,
            reason: u);
      }
      // 보통 광고는 여전히 막음
      expect(blockReason('https://ad.doubleclick.net/x', risky), isNotNull);
    });

    test('주입 스크립트는 보안 확인 화면에서 건너뛰게 감싸져 있음', () {
      expect(
          dialogGuardJs(block: true), startsWith('if (!$securityCheckJsExpr)'));
      expect(popupCleanerJs(), startsWith('if (!$securityCheckJsExpr)'));
      final pageJs = adblockPageJs(strong);
      expect(pageJs, startsWith('if (!$securityCheckJsExpr)'));
      expect(pageJs, contains("data-toonhub-keep"));
      expect(skipOnSecurityCheck('1+1'), endsWith('{\n1+1\n}'));
    });

    test('숨김 CSS는 보안 확인 위젯과 그 조상을 비켜 감', () {
      expect(exceptKept('.a'), '.a:not([data-toonhub-keep])');
      expect(exceptKept('.a, div.b > span'),
          '.a:not([data-toonhub-keep]), div.b > span:not([data-toonhub-keep])');
      expect(splitSelectorList('a[title="x,y"], :is(.p, .q), b'),
          ['a[title="x,y"]', ':is(.p, .q)', 'b']);
      final css = cosmeticCss(strong);
      for (final line in css.split('\n').where((l) => l.isNotEmpty)) {
        expect(line, contains(':not([data-toonhub-keep]) {'), reason: line);
      }
    });
  });

  test('PC 보기 UA는 안드로이드 Chrome의 데스크톱 사이트 모양 (기기 정보와 어긋나지 않게)', () {
    const mobile = 'Mozilla/5.0 (Linux; Android 15; SM-X910; wv) '
        'AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 '
        'Chrome/143.0.7499.40 Safari/537.36';
    final ua = desktopUserAgentFrom(mobile);
    expect(
        ua,
        'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/143.0.7499.40 Safari/537.36');
  });
}
