import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/screens/adblock_rules_sheet.dart';
import 'package:toonhub/web/adblock.dart';
import 'package:toonhub/web/adblock_store.dart';

void main() {
  const page = 'https://comic.example.com/webtoon/1';

  group('규칙 (전역 · 사이트별 · 일시 우회)', () {
    test('기본값: 켜짐, 기본 단계', () {
      final p = const AdBlockConfig().policyFor(page);
      expect(p.level, BypassLevel.basic);
      expect(p.blocks, contains('doubleclick.net'));
      expect(p.selectors, isNot(contains('.fc-ab-root'))); // 강화 전용
    });
    test('전역 끔 / 사이트 예외 / 사이트만 켬', () {
      expect(
          const AdBlockConfig(enabled: false).policyFor(page).active, isFalse);
      const exc = AdBlockConfig(
          domains: {'example.com': DomainBlockSettings(enabled: false)});
      expect(exc.policyFor(page).active, isFalse);
      expect(exc.policyFor(page).reason, '이 사이트는 예외');
      expect(exc.policyFor('https://other.com/').active, isTrue);
      const onlyHere = AdBlockConfig(
          enabled: false,
          domains: {'example.com': DomainBlockSettings(enabled: true)});
      expect(onlyHere.policyFor(page).active, isTrue);
      expect(onlyHere.policyFor('https://other.com/').active, isFalse);
    });
    test('사이트별 강도 · 추가 차단 · 숨김 · 허용 경로', () {
      const c = AdBlockConfig(domains: {
        'example.com': DomainBlockSettings(
          level: BypassLevel.strong,
          extraBlocks: ['ads.example.net', 'popunder'],
          hideSelectors: ['.top-banner'],
          allowPaths: ['/login'],
        ),
      });
      final p = c.policyFor(page);
      expect(p.strong, isTrue);
      expect(p.selectors, containsAll(['.top-banner', '.fc-ab-root']));
      expect(
          blockReason('https://x.ads.example.net/a.js', p), 'ads.example.net');
      expect(blockReason('https://cdn.com/js/popunder.js', p), 'popunder');
      expect(
          c.policyFor('https://comic.example.com/login/kakao').active, isFalse);
      expect(c.policyFor('https://comic.example.com/login/kakao').reason,
          '허용 경로 /login');
    });
    test('일시 우회는 그 페이지만', () {
      const c = AdBlockConfig();
      expect(c.policyFor(page, bypassOnce: true).active, isFalse);
      expect(c.policyFor(page).active, isTrue);
    });
    test('JSON 왕복 · 기본값인 사이트 설정은 저장 안 함', () {
      const c =
          AdBlockConfig(enabled: false, level: BypassLevel.strong, domains: {
        'a.com': DomainBlockSettings(enabled: true, extraBlocks: ['x.net']),
        'b.com': DomainBlockSettings(),
      });
      final back = AdBlockConfig.fromJson(c.toJson());
      expect(back.enabled, isFalse);
      expect(back.level, BypassLevel.strong);
      expect(back.domains.keys, ['a.com']);
      expect(back.domains['a.com']!.extraBlocks, ['x.net']);
    });
  });

  group('주소 판정', () {
    final basic = const AdBlockConfig().policyFor(page);
    test('광고 도메인은 하위 도메인까지, 비슷한 이름은 아님', () {
      expect(blockReason('https://securepubads.g.doubleclick.net/x', basic),
          'doubleclick.net');
      expect(blockReason('https://notdoubleclick.net/x', basic), isNull);
      expect(blockReason('https://comic.example.com/ad.png', basic), isNull);
      expect(blockReason('https://doubleclick.net/', BlockPolicy.none), isNull);
    });
    test('콘텐츠 차단기 정규식', () {
      final fs = contentBlockerFilters(basic);
      final re = RegExp(fs.firstWhere((f) => f.contains(r'doubleclick\.net')));
      expect(re.hasMatch('https://ad.doubleclick.net/x'), isTrue);
      expect(re.hasMatch('https://doubleclick.net:443/'), isTrue);
      expect(re.hasMatch('https://notdoubleclick.net/'), isFalse);
      expect(re.hasMatch('https://example.com/?u=doubleclick.net'), isFalse);
      expect(contentBlockerFilters(BlockPolicy.none), isEmpty);
    });
  });

  group('이동 · 새 창 판단 (끄기 / 기본 / 강화)', () {
    final off = const AdBlockConfig(level: BypassLevel.off).policyFor(page);
    final basic = const AdBlockConfig().policyFor(page);
    final strong =
        const AdBlockConfig(level: BypassLevel.strong).policyFor(page);
    NavVerdict nav(String url, BlockPolicy p,
            {bool? gesture = false, int ms = 300}) =>
        decideNavigation(
            url: url,
            currentUrl: page,
            hasGesture: gesture,
            msSinceLoad: ms,
            policy: p);

    test('끄기: 다 허용', () {
      expect(nav('https://ad.doubleclick.net/', off), NavVerdict.allow);
      expect(nav('intent://x#Intent;end', off), NavVerdict.allow);
    });
    test('기본: 광고 이동 · 저절로 열리는 앱 링크 차단, 누른 앱 링크는 허용', () {
      expect(nav('https://ad.doubleclick.net/', basic), NavVerdict.block);
      expect(nav('intent://x#Intent;end', basic), NavVerdict.blockAppLink);
      expect(nav('kakaotalk://login', basic, gesture: true), NavVerdict.allow);
      // 기본은 다른 사이트로의 빠른 이동을 막지 않음
      expect(nav('https://other.com/', basic), NavVerdict.allow);
    });
    test('강화: 열리자마자 다른 사이트로 넘기면 차단, 누르거나 늦으면 허용', () {
      expect(nav('https://other.com/', strong), NavVerdict.block);
      expect(
          nav('https://other.com/', strong, gesture: true), NavVerdict.allow);
      expect(nav('https://other.com/', strong, ms: 9000), NavVerdict.allow);
      expect(nav('https://www.example.com/next', strong), NavVerdict.allow);
      expect(nav('https://other.com/', strong, ms: -1), NavVerdict.allow);
    });
    test('새 창', () {
      PopupVerdict pop(String url, BlockPolicy p, {bool? gesture = true}) =>
          decidePopup(
              url: url, currentUrl: page, hasGesture: gesture, policy: p);
      expect(pop('https://ad.doubleclick.net/', off), PopupVerdict.openHere);
      expect(pop('https://ad.doubleclick.net/', basic), PopupVerdict.block);
      expect(pop('https://comic.example.com/2', basic, gesture: false),
          PopupVerdict.block);
      expect(pop('https://accounts.google.com/', basic), PopupVerdict.openHere);
      expect(pop('https://accounts.google.com/', strong), PopupVerdict.ask);
      expect(pop('https://comic.example.com/2', strong), PopupVerdict.openHere);
    });
  });

  test('되돌리기 반복 방지', () {
    final g = RedirectGuard(windowMs: 8000, maxReturns: 2);
    expect(g.tryReturn(0), isTrue);
    expect(g.tryReturn(1000), isTrue);
    expect(g.tryReturn(2000), isFalse); // 짧은 시간에 세 번째
    expect(g.tryReturn(20000), isTrue); // 시간이 지나면 다시
  });

  test('숨김 CSS · 페이지 스크립트', () {
    const c = AdBlockConfig(domains: {
      'example.com': DomainBlockSettings(
          hideSelectors: ['.top-banner', 'bad { x }'],
          level: BypassLevel.strong),
    });
    final p = c.policyFor(page);
    final css = cosmeticCss(p);
    expect(
        css,
        contains(
            '.top-banner:not([data-toonhub-keep]) { display: none !important; }'));
    expect(css, isNot(contains('bad { x }'))); // 잘못된 선택자는 빼기
    expect('{ display'.allMatches(css).length, p.selectors.length - 1);
    expect(adblockPageJs(p), contains('__toonhubOpenGuard')); // 강화 전용
    final basicJs = adblockPageJs(const AdBlockConfig().policyFor(page));
    expect(basicJs, isNot(contains('__toonhubOpenGuard')));
    expect(adblockPageJs(BlockPolicy.none), contains('remove()'));
    expect(parseLines('a.com\n\n# 주석\n  b.net  '), ['a.com', 'b.net']);
  });

  group('저장소 · 편집기', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await AdBlockStore.instance.load();
    });

    test('전역 · 사이트 설정 저장 후 다시 읽기', () async {
      final s = AdBlockStore.instance;
      s.setLevel(BypassLevel.strong);
      s.setDomain('example.com',
          const DomainBlockSettings(enabled: false, allowPaths: ['/pay']));
      await s.load();
      expect(s.config.level, BypassLevel.strong);
      expect(s.domain('example.com').enabled, isFalse);
      s.removeDomain('example.com');
      expect(s.config.domains, isEmpty);
    });

    testWidgets('편집기: 프리셋 · 추가 차단 · 시험 · 저장', (t) async {
      // 편집기는 길어서(목록은 보이는 만큼만 그림) 테스트 화면을 세로로 길게
      t.view.physicalSize = const Size(900, 2400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: AdblockRulesEditor(
            domainKey: 'example.com',
            sampleUrl: 'https://comic.example.com/webtoon/1',
          ),
        ),
      ));
      expect(find.text('example.com 광고 차단 · 우회'), findsOneWidget);
      expect(find.textContaining('이 페이지에서: 기본 단계'), findsOneWidget);

      await t.tap(find.text('강화'));
      await t.pump();
      expect(find.textContaining('이 페이지에서: 강화 단계'), findsOneWidget);

      await t.enterText(
          find.widgetWithText(TextField, '더 막을 도메인 · 키워드 (한 줄에 하나)'),
          'ads.example.net');
      await t.enterText(
          find.widgetWithText(TextField, '시험해 볼 주소 (페이지 또는 광고 주소)'),
          'https://x.ads.example.net/banner.js');
      await t.pump();
      expect(find.textContaining('이 주소 요청: 차단 (일치: ads.example.net)'),
          findsOneWidget);

      await t.ensureVisible(find.text('저장'));
      await t.tap(find.text('저장'));
      await t.pump();
      final d = AdBlockStore.instance.domain('example.com');
      expect(d.level, BypassLevel.strong);
      expect(d.extraBlocks, ['ads.example.net']);
    });
  });

  group('JS 알림창 (alert · confirm · prompt)', () {
    final basic = const AdBlockConfig().policyFor(page);
    final strong =
        const AdBlockConfig(level: BypassLevel.strong).policyFor(page);
    bool block(String msg,
            {BlockPolicy? p,
            DialogMode mode = DialogMode.smart,
            JsDialogKind kind = JsDialogKind.confirm,
            String frame = page,
            bool? main = true,
            int recent = 1}) =>
        shouldBlockDialog(
            kind: kind,
            message: msg,
            frameUrl: frame,
            pageUrl: page,
            isMainFrame: main,
            policy: p ?? basic,
            mode: mode,
            recentCount: recent);

    test('보통 사이트 안내는 그대로 보임', () {
      expect(block('로그인이 필요합니다.'), isFalse);
      expect(block('정말 삭제할까요?', p: strong), isFalse);
      expect(block('저장되었습니다', kind: JsDialogKind.alert, p: strong), isFalse);
    });
    test('의심만: 다른 사이트 · 광고 칸 · 하위 프레임 · 도배 · 나가기 붙잡기', () {
      expect(block('확인', frame: 'https://ads.other.net/f'), isTrue);
      expect(block('확인', frame: 'https://ad.doubleclick.net/f'), isTrue);
      expect(block('확인', main: false), isTrue);
      expect(block('확인', recent: 3), isTrue);
      expect(block('', kind: JsDialogKind.beforeUnload), isTrue);
      expect(block('확인', frame: 'https://m.comic.example.com/x'), isFalse);
    });
    test('강화: 빈 메시지 · 광고성 문구 · 주소가 든 것', () {
      expect(block('', p: strong), isTrue);
      expect(block('축하합니다! 당첨되셨습니다', p: strong), isTrue);
      expect(block('앱을 설치하시겠습니까?', p: strong), isTrue);
      expect(block('Visit https://win.example now', p: strong), isTrue);
      expect(block('광고 차단을 해제해 주세요', p: strong), isTrue);
      // 기본 단계에서는 문구만으로 막지 않음
      expect(block('축하합니다! 당첨되셨습니다'), isFalse);
    });
    test('모드: 보이기 / 모두 막기, 차단 꺼짐 · 일시 우회는 항상 보임', () {
      expect(block('x', frame: 'https://ads.other.net/', mode: DialogMode.off),
          isFalse);
      expect(block('로그인이 필요합니다', mode: DialogMode.all), isTrue);
      expect(block('', p: BlockPolicy.none, mode: DialogMode.all), isFalse);
      final bypass = const AdBlockConfig().policyFor(page, bypassOnce: true);
      expect(block('', p: bypass, kind: JsDialogKind.beforeUnload), isFalse);
    });
    test('도배 세기 · 설정 저장', () {
      final g = DialogGuard(windowMs: 10000);
      expect(g.record(0), 1);
      expect(g.record(2000), 2);
      expect(g.record(4000), 3);
      expect(g.record(30000), 1);
      final c = AdBlockConfig.fromJson(
          const AdBlockConfig(dialogMode: DialogMode.all).toJson());
      expect(c.dialogMode, DialogMode.all);
      expect(AdBlockConfig.fromJson(const {}).dialogMode, DialogMode.smart);
    });
  });

  test('팝업 레이어 치우기 스크립트 (실제 브라우저 시험은 tool/popup_cleaner_check.py)', () {
    final js = popupCleanerJs(aggressive: true);
    expect(js, contains(r'/(광고|'));
    expect(js, contains(r'바로\s*가기')); // 정규식 이스케이프 유지
    expect(js, contains(r'$/.test('));
    // 보안 확인 화면에서는 건너뛰도록 감싸져 있어요
    expect(js, startsWith('if (!(function(){try{'));
    expect(js, contains('})(true, false)\n'));
    expect(popupCleanerJs(watch: true), contains('MutationObserver'));
    final strongJs = adblockPageJs(
        const AdBlockConfig(level: BypassLevel.strong).policyFor(page));
    expect(strongJs, contains('__toonhubPopupWatch'));
    expect(adblockPageJs(const AdBlockConfig().policyFor(page)),
        isNot(contains('__toonhubPopupWatch')));
    // 레이어형 광고 선택자 (기본 단계부터)
    expect(const AdBlockConfig().policyFor(page).selectors,
        containsAll(['[class~="ad-popup"]', '[id^="ad_layer"]']));
  });

  group('알림창 \'모두 막기\' — 네이티브 + 페이지 안 이중 차단', () {
    final strong =
        const AdBlockConfig(level: BypassLevel.strong).policyFor(page);
    test('모두 막기는 보통 안내도 막음 (네이티브 처리기)', () {
      for (final kind in JsDialogKind.values) {
        expect(
            shouldBlockDialog(
                kind: kind,
                message: '로그인이 필요합니다',
                frameUrl: page,
                pageUrl: page,
                isMainFrame: true,
                policy: strong,
                mode: DialogMode.all,
                recentCount: 1),
            isTrue,
            reason: kind.name);
      }
    });
    test('페이지 안 막기 스크립트는 모두 막기 + 차단 켜진 페이지에서만', () {
      expect(pageBlocksAllDialogs(strong, DialogMode.all), isTrue);
      expect(pageBlocksAllDialogs(strong, DialogMode.smart), isFalse);
      expect(pageBlocksAllDialogs(BlockPolicy.none, DialogMode.all), isFalse);
      final on = dialogGuardJs(block: true);
      expect(on, contains('window.confirm = function(){ return false; }'));
      expect(on, contains('window.prompt = function(){ return null; }'));
      expect(on, startsWith('if (!(function(){try{'));
      expect(on, contains('})(true)\n'));
      expect(dialogGuardJs(block: false), contains('window.confirm = o.c'));
    });
    test('가운데 레이어 찾기는 깊이와 상관없이 (elementsFromPoint)', () {
      final js = popupCleanerJs();
      expect(js, contains('elementsFromPoint'));
      expect(js, contains("dialog[open]"));
      expect(js, contains("el.tagName === 'IFRAME' && foreign(el.src)"));
    });
  });
}
