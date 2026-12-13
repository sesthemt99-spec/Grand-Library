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

  group('깨진 주소 복구 위치 (recoveryDestination)', () {
    test('광고가 기록에 들어가기 전이면 그대로 머묾 (예전엔 한 칸 더 뒤로 가서 404)', () {
      final d = recoveryDestination(
          urls: [list, bridge, ep5],
          current: 2,
          skip: const {},
          lastGood: ep5,
          home: home,
          badUrl: ad);
      expect(d.steps, 0);
    });
    test('광고 페이지가 이미 기록에 들어왔으면 바로 앞 정상 페이지로', () {
      final d = recoveryDestination(
          urls: [list, ep5, ad],
          current: 2,
          skip: {historyKey(ad)},
          lastGood: ep5,
          home: home,
          badUrl: ad);
      expect(d.steps, -1);
    });
    test('뒤로가기로 중간 주소(404)에 닿으면 그것을 건너뛰고 더 앞 정상 페이지로', () {
      // [목록, 중간(404), 4화, 5화]에서 5화 → 뒤로 → 4화 → 뒤로 → 중간(404)
      final d = recoveryDestination(
          urls: [list, bridge, ep4, ep5],
          current: 1,
          skip: {historyKey(bridge)},
          lastGood: ep4,
          home: home,
          badUrl: bridge);
      expect(d.steps, -1); // 목록으로
    });
    test('앞쪽에 정상 페이지가 없으면 다음 정상 페이지, 그것도 없으면 마지막 정상 · 첫 화면', () {
      expect(
          recoveryDestination(
                  urls: [bridge, ep5],
                  current: 0,
                  skip: {historyKey(bridge)},
                  lastGood: ep5,
                  home: home,
                  badUrl: bridge)
              .steps,
          1);
      final noHist = recoveryDestination(
          urls: const [],
          current: -1,
          skip: const {},
          lastGood: ep5,
          home: home,
          badUrl: bridge);
      expect(noHist.url, ep5);
      final onlyBad = recoveryDestination(
          urls: [bridge],
          current: 0,
          skip: {historyKey(bridge)},
          lastGood: bridge,
          home: home,
          badUrl: bridge);
      expect(onlyBad.url, home);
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
