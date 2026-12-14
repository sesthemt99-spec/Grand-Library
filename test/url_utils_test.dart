import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/models.dart';
import 'package:toonhub/store.dart';
import 'package:toonhub/web/url_utils.dart';

void main() {
  group('normalizeUserUrl (서비스 추가 주소)', () {
    test('스킴 없는 주소, 공백, 대문자', () {
      expect(normalizeUserUrl('comic.naver.com'), 'https://comic.naver.com/');
      expect(normalizeUserUrl('  HTTPS://Comic.Naver.com/webtoon '),
          'https://comic.naver.com/webtoon');
      expect(normalizeUserUrl('//page.kakao.com'), 'https://page.kakao.com/');
    });
    test('미리 채워진 https:// 뒤에 붙여 넣은 주소', () {
      expect(normalizeUserUrl('https://https://comic.naver.com/webtoon'),
          'https://comic.naver.com/webtoon');
      expect(normalizeUserUrl('https://http://example.com'),
          'http://example.com/');
    });
    test('쓸 수 없는 주소', () {
      expect(normalizeUserUrl(''), isNull);
      expect(normalizeUserUrl('https://'), isNull);
      expect(normalizeUserUrl('naver'), isNull);
    });
  });

  test('baseDomain / sameSite', () {
    expect(baseDomain('comic.naver.com'), 'naver.com');
    expect(baseDomain('m.comic.naver.com'), 'naver.com');
    expect(baseDomain('mangaplus.shueisha.co.jp'), 'shueisha.co.jp');
    expect(baseDomain('www.lezhin.com'), 'lezhin.com');
    expect(sameSite('https://webtoon.kakao.com', 'https://page.kakao.com/x'),
        isTrue);
    expect(sameSite('https://comic.naver.com', 'https://accounts.google.com'),
        isFalse);
  });

  group('isResumableUrl (이어보기 저장)', () {
    const naver = 'https://comic.naver.com/webtoon';
    test('같은 서비스의 일반 페이지는 저장', () {
      expect(
          isResumableUrl(naver,
              'https://comic.naver.com/webtoon/detail?titleId=1&no=2'),
          isTrue);
      expect(isResumableUrl(naver, 'https://m.comic.naver.com/webtoon/list'),
          isTrue);
    });
    test('로그인 · 콜백 · 결제 · 다른 도메인은 저장 안 함', () {
      expect(
          isResumableUrl(naver,
              'https://nid.naver.com/nidlogin.login?url=https%3A%2F%2Fcomic.naver.com'),
          isFalse);
      expect(
          isResumableUrl('https://webtoon.kakao.com',
              'https://webtoon.kakao.com/oauth/callback?code=abc&state=x'),
          isFalse);
      expect(
          isResumableUrl('https://webtoon.kakao.com',
              'https://webtoon.kakao.com/?code=abc&state=x'),
          isFalse);
      expect(isResumableUrl(naver, 'https://accounts.kakao.com/login'),
          isFalse);
      expect(isResumableUrl(naver, 'about:blank'), isFalse);
    });
  });

  test('desktopUrlFor: 첫 화면만 m. 제거, 나머지 경로는 그대로', () {
    expect(desktopUrlFor('https://m.comic.naver.com/'),
        'https://comic.naver.com/');
    expect(desktopUrlFor('https://m.comic.naver.com'),
        'https://comic.naver.com/');
    // 예전엔 series.naver.com/comic/home 으로 바꿔 404가 났던 경우
    expect(desktopUrlFor('https://m.series.naver.com/comic/home'),
        'https://m.series.naver.com/comic/home');
    expect(desktopUrlFor('https://page.kakao.com/content/1'),
        'https://page.kakao.com/content/1');
  });

  group('parseIntentUrl', () {
    test('https 스킴 intent → 웹 주소', () {
      final t = parseIntentUrl(
          'intent://comic.naver.com/webtoon/list?titleId=1#Intent;scheme=https;package=com.nhn.android.webtoon;end');
      expect(t?.webUrl, 'https://comic.naver.com/webtoon/list?titleId=1');
      expect(t?.appUrl, isNull);
    });
    test('// 가 빠진 intent도 절대 주소로', () {
      final t = parseIntentUrl(
          'intent:comic.naver.com/webtoon#Intent;scheme=https;end');
      expect(t?.webUrl, 'https://comic.naver.com/webtoon');
    });
    test('앱 스킴 + 대체 주소', () {
      final t = parseIntentUrl(
          'intent://login?x=1#Intent;scheme=kakaotalk;package=com.kakao.talk;'
          'S.browser_fallback_url=https%3A%2F%2Faccounts.kakao.com%2Flogin;end');
      expect(t?.appUrl, 'kakaotalk://login?x=1');
      expect(t?.webUrl, 'https://accounts.kakao.com/login');
    });
    test('상대 경로 대체 주소는 버림', () {
      final t = parseIntentUrl(
          'intent://a#Intent;scheme=foo;S.browser_fallback_url=%2Fpath;end');
      expect(t?.webUrl, isNull);
      expect(t?.appUrl, 'foo://a');
    });
    test('intent가 아니거나 해석 불가', () {
      expect(parseIntentUrl('https://x.com'), isNull);
      expect(parseIntentUrl('intent:#Intent;end'), isNull);
    });
  });

  test('desktopUserAgentFrom: 기기 Chrome 버전 사용', () {
    const mobile = 'Mozilla/5.0 (Linux; Android 15; SM-X910 Build/AP3A; wv) '
        'AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 '
        'Chrome/143.0.7499.40 Safari/537.36';
    final ua = desktopUserAgentFrom(mobile);
    // 안드로이드 Chrome '데스크톱 사이트'와 같은 X11; Linux (기기 정보와 어긋나지 않게)
    expect(ua, startsWith('Mozilla/5.0 (X11; Linux x86_64)'));
    expect(ua, isNot(contains('Windows')));
    expect(ua, contains('Chrome/143.0.7499.40'));
    expect(ua, isNot(contains('wv')));
    expect(ua, isNot(contains('Android')));
    expect(desktopUserAgentFrom(''), contains('Chrome/'));
  });

  test('기본 서비스 주소는 모두 https 절대 주소', () {
    for (final s in builtInSites) {
      final u = Uri.parse(s.url);
      expect(u.scheme, 'https', reason: s.name);
      expect(u.host, isNotEmpty, reason: s.name);
      expect(normalizeUserUrl(s.url), isNotNull, reason: s.name);
    }
  });

  test('저장된 잘못된 주소 자동 복구', () async {
    SharedPreferences.setMockInitialValues({
      'customSites':
          '[{"id":"custom_1","name":"테스트","url":"https://https://example.com/a"}]',
      'lastUrl':
          '{"naver":"https://nid.naver.com/nidlogin.login","kakao":"https://webtoon.kakao.com/content/1"}',
    });
    final store = AppStore();
    await store.load();
    expect(store.customSites.single.url, 'https://example.com/a');
    expect(store.lastUrl.containsKey('naver'), isFalse);
    expect(store.lastUrl['kakao'], 'https://webtoon.kakao.com/content/1');

    store.forgetLastUrl('kakao');
    expect(store.lastUrl, isEmpty);
  });
}
