import 'package:flutter_test/flutter_test.dart';
import 'package:toonhub/web/adblock.dart';
import 'package:toonhub/web/history_nav.dart';

void main() {
  const home = 'https://comic.example.com/';
  const list = 'https://comic.example.com/series/1';
  const bridge = 'https://comic.example.com/go?ad=77'; // 광고가 거쳐 가는 일회용 주소
  const ep4 = 'https://comic.example.com/series/1/ep/4';
  const ep5 = 'https://comic.example.com/series/1/ep/5';
  const ad = 'https://win.adnetwork.biz/landing';

  group('깨진 주소 복구 위치 (recoveryDestination, 한 단계씩)', () {
    test('광고가 기록에 들어가기 전이면 그대로 머묾 (예전엔 한 칸 더 뒤로 가서 404)', () {
      final d = recoveryDestination(
          urls: [list, bridge, ep5],
          current: 2,
          lastGood: ep5,
          home: home,
          badUrl: ad);
      expect(d.steps, 0);
    });
    test('깨진 주소가 지금 위치면 바로 앞 한 칸만 (여러 칸 점프 안 함)', () {
      final d = recoveryDestination(
          urls: [list, ep5, ad],
          current: 2,
          lastGood: ep5,
          home: home,
          badUrl: ad);
      expect(d.steps, -1);
      // 앞 칸도 중간 주소여도 한 칸만 (다음은 사용자가 ‹로 직접)
      final d2 = recoveryDestination(
          urls: [list, bridge, ad],
          current: 2,
          lastGood: list,
          home: home,
          badUrl: ad);
      expect(d2.steps, -1);
    });
    test('앞 칸이 없으면 마지막 정상 페이지, 그것도 없으면 첫 화면', () {
      final noHist = recoveryDestination(
          urls: const [],
          current: -1,
          lastGood: ep5,
          home: home,
          badUrl: bridge);
      expect(noHist.url, ep5);
      final onlyBad = recoveryDestination(
          urls: [bridge],
          current: 0,
          lastGood: bridge,
          home: home,
          badUrl: bridge);
      expect(onlyBad.url, home);
    });
  });

  group('뒤로 한 칸 뒤 튕김 막기 (isBounceBack)', () {
    test('뒤로 간 직후 조작 없이 방금 떠난 주소로 가면 튕김', () {
      expect(
          isBounceBack(
              msSinceBackIntent: 300,
              hasGesture: false,
              targetUrl: '$ep5#top',
              leftUrl: ep5),
          isTrue);
    });
    test('사용자가 누른 이동 · 다른 주소 · 시간이 지난 뒤는 아님', () {
      bool b({int ms = 300, bool? g = false, String t = ep5}) => isBounceBack(
          msSinceBackIntent: ms, hasGesture: g, targetUrl: t, leftUrl: ep5);
      expect(b(g: true), isFalse);
      expect(b(t: ep4), isFalse);
      expect(b(ms: 5000), isFalse);
      expect(b(ms: -1), isFalse);
      expect(
          isBounceBack(
              msSinceBackIntent: 100,
              hasGesture: false,
              targetUrl: ep5,
              leftUrl: ''),
          isFalse);
    });
  });

  group('돌아가기 버튼 이름', () {
    test('기록 안 작품 목록으로 갈 때는 그 페이지 이름', () {
      expect(returnButtonLabel(targetTitle: '원피스 - 목록', targetUrl: list),
          '원피스 - 목록');
      // 제목이 없으면 도메인/경로
      expect(returnButtonLabel(targetTitle: null, targetUrl: list),
          'comic.example.com/1');
      expect(returnButtonLabel(targetTitle: list, targetUrl: list),
          'comic.example.com/1');
    });
    test('뷰어를 닫을 때는 앱의 이전 화면 이름, 모를 때만 기본값', () {
      expect(returnButtonLabel(previousScreen: '북마크'), '북마크');
      expect(returnButtonLabel(previousScreen: '서비스 목록'), '서비스 목록');
      expect(returnButtonLabel(previousScreen: '외부 링크: 공지'), '외부 링크: 공지');
      expect(returnButtonLabel(previousScreen: '  '), '이전 화면');
      expect(returnButtonLabel(), '이전 화면');
    });
    test('페이지 이름', () {
      expect(pageLabel('  제목  ', 'https://a.com/x'), '제목');
      expect(pageLabel('', 'https://www.a.com/'), 'a.com');
      expect(pageLabel(null, 'https://a.com/%EB%A7%8C%ED%99%94'), 'a.com/만화');
      // '%'가 든 경로도 오류 없이 (두 번 풀다가 죽던 것)
      expect(pageLabel(null, 'https://a.com/100%25-free'), 'a.com/100%-free');
    });
  });

  group('‹ 뒤로 이동은 깨진 · 광고 주소를 건너뜀', () {
    test('404였던 중간 주소와 광고 주소 건너뛰기', () {
      final urls = [list, bridge, ep4, ad, ep5];
      final skip = {historyKey(bridge), historyKey(ad)};
      expect(smartHistoryTarget(urls, 4, back: true, skip: skip), 2);
      expect(smartHistoryTarget(urls, 2, back: true, skip: skip), 0);
      // 목록으로 돌아가기도 같은 규칙
      expect(
          listReturnTarget(urls, 4,
              accept: (u) => !u.contains('adnetwork'), skip: skip),
          0);
    });
  });

  test('자동 복구 조건', () {
    bool r(
            {int back = -1,
            bool bad = false,
            bool ok = false,
            bool cross = false}) =>
        shouldAutoRecover(
            msSinceBackIntent: back,
            knownBad: bad,
            loadedOkBefore: ok,
            crossSite: cross);
    expect(r(back: 500), isTrue); // 뒤로가기 직후
    expect(r(back: 20000), isFalse);
    expect(r(bad: true), isTrue);
    expect(r(ok: true), isTrue); // 전에 열렸던 일회용 주소
    expect(r(cross: true), isTrue); // 광고 등 바깥 주소
    expect(r(), isFalse); // 처음 누른 링크의 404는 안내만
  });

  group("알림창 '모두 막기'는 우회 강도와 상관없이", () {
    const page = 'https://comic.example.com/series/1/ep/5';
    test('강도가 끄기여도, 차단 기능이 켜져 있으면 막음', () {
      const c =
          AdBlockConfig(level: BypassLevel.off, dialogMode: DialogMode.all);
      final p = c.policyFor(page);
      expect(p.active, isFalse);
      expect(c.featureOnFor(page), isTrue);
      expect(
          shouldBlockDialog(
              kind: JsDialogKind.confirm,
              message: 'OK를 누르면 이동합니다',
              frameUrl: page,
              pageUrl: page,
              isMainFrame: true,
              policy: p,
              mode: DialogMode.all,
              recentCount: 1,
              blockAllApplies: c.featureOnFor(page)),
          isTrue);
      expect(pageBlocksAllDialogs(p, DialogMode.all, blockAllApplies: true),
          isTrue);
    });
    test('전역 끔 · 사이트 예외 · 일시 우회면 차단 안 함', () {
      expect(const AdBlockConfig(enabled: false).featureOnFor(page), isFalse);
      expect(
          const AdBlockConfig(
                  domains: {'example.com': DomainBlockSettings(enabled: false)})
              .featureOnFor(page),
          isFalse);
      expect(
          const AdBlockConfig().featureOnFor(page, bypassOnce: true), isFalse);
      expect(
          const AdBlockConfig(
                  enabled: false,
                  domains: {'example.com': DomainBlockSettings(enabled: true)})
              .featureOnFor(page),
          isTrue);
      expect(
          shouldBlockDialog(
              kind: JsDialogKind.alert,
              message: 'x',
              frameUrl: page,
              pageUrl: page,
              isMainFrame: true,
              policy: BlockPolicy.none,
              mode: DialogMode.all,
              recentCount: 1,
              blockAllApplies: false),
          isFalse);
    });
  });
}
