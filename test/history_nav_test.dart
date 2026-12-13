import 'package:flutter_test/flutter_test.dart';
import 'package:toonhub/web/history_nav.dart';
import 'package:toonhub/web/url_utils.dart';

void main() {
  test('historyKey: #조각 · 끝 / · 호스트 대소문자 무시', () {
    expect(historyKey('https://Comic.Naver.com/webtoon/#top'),
        historyKey('https://comic.naver.com/webtoon'));
    expect(historyKey('https://a.com/x?q=1#f'), 'https://a.com/x?q=1');
  });

  group('isEpisodeUrl (회차 화면 / 목록 화면)', () {
    test('네이버웹툰', () {
      expect(
          isEpisodeUrl('https://comic.naver.com/webtoon/detail?titleId=1&no=5'),
          isTrue);
      expect(
          isEpisodeUrl(
              'https://m.comic.naver.com/webtoon/detail?titleId=1&no=5'),
          isTrue);
      expect(isEpisodeUrl('https://comic.naver.com/webtoon/list?titleId=1'),
          isFalse);
      expect(isEpisodeUrl('https://comic.naver.com/webtoon'), isFalse);
    });
    test('카카오웹툰 · 카카오페이지 · 레진 · MANGA Plus · 리디', () {
      expect(isEpisodeUrl('https://webtoon.kakao.com/viewer/abc/123'), isTrue);
      expect(isEpisodeUrl('https://webtoon.kakao.com/content/abc/1'), isFalse);
      expect(isEpisodeUrl('https://page.kakao.com/content/1/viewer/2'), isTrue);
      expect(isEpisodeUrl('https://page.kakao.com/content/1'), isFalse);
      expect(isEpisodeUrl('https://www.lezhin.com/ko/comic/title/12'), isTrue);
      expect(isEpisodeUrl('https://www.lezhin.com/ko/comic/title'), isFalse);
      expect(
          isEpisodeUrl('https://mangaplus.shueisha.co.jp/viewer/100'), isTrue);
      expect(
          isEpisodeUrl('https://mangaplus.shueisha.co.jp/titles/100'), isFalse);
      expect(isEpisodeUrl('https://view.ridibooks.com/books/1'), isTrue);
      expect(isEpisodeUrl('https://ridibooks.com/books/1'), isFalse);
    });
  });

  group('listReturnTarget (목록으로 돌아가기)', () {
    bool naver(String u) => isResumableUrl('https://comic.naver.com', u);
    const home = 'https://comic.naver.com/webtoon';
    const list = 'https://comic.naver.com/webtoon/list?titleId=1';
    String ep(int n) =>
        'https://comic.naver.com/webtoon/detail?titleId=1&no=$n';

    test('회차를 여러 개 넘겨 봤어도 직전 작품 목록으로', () {
      final urls = [home, list, ep(1), ep(2), ep(3)];
      expect(listReturnTarget(urls, 4, accept: naver), 1);
    });
    test('목록 · 홈 화면에서는 null (뷰어 닫기)', () {
      expect(listReturnTarget([home, list], 1, accept: naver), isNull);
      expect(listReturnTarget([home], 0, accept: naver), isNull);
    });
    test('이어보기로 회차부터 열었으면(앞에 목록 없음) null', () {
      expect(listReturnTarget([ep(3), ep(4)], 1, accept: naver), isNull);
    });
    test('다른 사이트(로그인 등) · 거쳐 가는 페이지는 건너뜀', () {
      final urls = [
        list,
        'https://nid.naver.com/nidlogin.login',
        'https://comic.naver.com/webtoon/list?titleId=2',
        ep(1),
      ];
      expect(listReturnTarget(urls, 3, accept: naver), 2);
      expect(
          listReturnTarget(urls, 3, accept: naver, skip: {
            historyKey('https://comic.naver.com/webtoon/list?titleId=2')
          }),
          0);
    });
    test('기록 중간(앞으로 갈 기록이 있음)에서도 앞쪽만 봄', () {
      final urls = [list, ep(1), ep(2)];
      expect(listReturnTarget(urls, 1, accept: naver), 0);
    });
  });

  group('smartHistoryTarget (‹ › 사이트 안 이동)', () {
    const a = 'https://x.com/a', b = 'https://x.com/b', c = 'https://x.com/c';
    test('보통: 한 칸씩', () {
      expect(smartHistoryTarget([a, b, c], 2, back: true), 1);
      expect(smartHistoryTarget([a, b, c], 0, back: false), 1);
      expect(smartHistoryTarget([a, b, c], 0, back: true), isNull);
      expect(smartHistoryTarget([a, b, c], 2, back: false), isNull);
    });
    test('같은 주소(#만 다름) · 빈 페이지 · 거쳐 가는 페이지는 건너뜀', () {
      final urls = [a, 'about:blank', b, '$c#1', c];
      expect(smartHistoryTarget(urls, 4, back: true), 2);
      expect(smartHistoryTarget(urls, 4, back: true, skip: {historyKey(b)}), 0);
      expect(smartHistoryTarget(urls, 0, back: false), 2);
    });
    test('리다이렉트 페이지만 남았으면 갈 곳 없음 (막힘 대신 버튼 비활성)', () {
      expect(smartHistoryTarget([a, b], 1, back: true, skip: {historyKey(a)}),
          isNull);
    });
    test('잘못된 위치', () {
      expect(smartHistoryTarget([a], 5, back: true), isNull);
      expect(smartHistoryTarget([], 0, back: true), isNull);
    });
  });

  test('looksLikeAutoRedirect', () {
    expect(
        looksLikeAutoRedirect(hasGesture: true, msSinceLoadStop: 100), isFalse);
    expect(
        looksLikeAutoRedirect(hasGesture: false, msSinceLoadStop: 300), isTrue);
    expect(
        looksLikeAutoRedirect(hasGesture: null, msSinceLoadStop: 300), isTrue);
    expect(looksLikeAutoRedirect(hasGesture: false, msSinceLoadStop: 5000),
        isFalse);
    expect(
        looksLikeAutoRedirect(hasGesture: false, msSinceLoadStop: -1), isFalse);
  });
}
