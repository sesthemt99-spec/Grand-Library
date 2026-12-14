import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/screens/adblock_rules_sheet.dart';
import 'package:toonhub/web/adblock.dart';
import 'package:toonhub/web/adblock_store.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AdBlockStore.instance.load();
  });

  /// 화면 크기 · 시스템 인셋을 정하고 시트를 열어요
  Future<void> open(WidgetTester t, Size size,
      {double top = 24, double bottom = 34, double keyboard = 0}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    t.view.viewPadding = FakeViewPadding(top: top, bottom: bottom);
    // 키보드가 뜨면 아래 시스템 인셋은 키보드가 덮어 padding에서는 0이 돼요
    t.view.padding =
        FakeViewPadding(top: top, bottom: keyboard > 0 ? 0 : bottom);
    t.view.viewInsets = FakeViewPadding(bottom: keyboard);
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showAdblockRulesSheet(
                  context, 'https://manatoki.example.net/comic/1',
                  title: '마나토끼'),
              child: const Text('열기'),
            ),
          ),
        ),
      ),
    ));
    await t.tap(find.text('열기'));
    await t.pumpAndSettle();
  }

  Rect rectOf(WidgetTester t, Finder f) => t.getRect(f);
  final save = find.widgetWithText(FilledButton, '저장');
  final clear = find.text('이 사이트 규칙 지우기');
  final sheet = find.byType(AdblockRulesEditor);

  for (final (name, size, top, bottom) in [
    ('폰 세로 (제스처 바)', const Size(390, 844), 47.0, 34.0),
    ('폰 세로 (3버튼 내비게이션 바)', const Size(412, 915), 24.0, 48.0),
    ('작은 폰', const Size(360, 600), 24.0, 48.0),
    ('태블릿 가로', const Size(1280, 800), 24.0, 24.0),
    ('태블릿 세로', const Size(800, 1280), 24.0, 24.0),
  ]) {
    testWidgets('$name: 버튼 줄이 바닥 인셋 위에 여유 있게, 잘리지 않음', (t) async {
      await open(t, size, top: top, bottom: bottom);
      expect(t.takeException(), isNull);
      final s = rectOf(t, save), c = rectOf(t, clear);
      // 저장 · 지우기 버튼이 화면 안, 내비게이션 바(인셋) 위로 8px 넘게 떨어져 있음
      for (final r in [s, c]) {
        expect(r.bottom, lessThanOrEqualTo(size.height - bottom - 8),
            reason: '$name: 버튼 바닥 ${r.bottom}, 화면 ${size.height}, 인셋 $bottom');
        expect(r.top, greaterThan(0));
      }
      // 시트 위쪽은 상태바 아래, 최대 높이 안
      final sh = rectOf(t, sheet);
      expect(sh.top, greaterThanOrEqualTo(top));
      expect(
          sh.height,
          lessThanOrEqualTo(adblockSheetMaxHeight(
                  screenHeight: size.height, topInset: top, keyboard: 0) +
              0.5));
      // 폭은 태블릿에서도 720까지
      expect(sh.width, lessThanOrEqualTo(adblockSheetMaxWidth + 0.5));
      // 저장은 오른쪽 끝, 지우기는 왼쪽
      expect(s.right, closeTo(sh.right - 16, 1));
      expect(c.left, lessThan(sh.left + 40));
    });
  }

  testWidgets('작은 화면: 내용은 스크롤되고 버튼 줄은 계속 보임', (t) async {
    await open(t, const Size(360, 600), bottom: 48);
    final scroll = find.byKey(const Key('adblock-rules-scroll'));
    final pos = t.state<ScrollableState>(
        find.descendant(of: scroll, matching: find.byType(Scrollable)).first);
    expect(pos.position.maxScrollExtent, greaterThan(0)); // 넘치는 내용은 스크롤
    await t.drag(scroll, const Offset(0, -2000));
    await t.pumpAndSettle();
    expect(find.text('시험해 볼 주소 (페이지 또는 광고 주소)'), findsOneWidget);
    expect(rectOf(t, save).bottom, lessThanOrEqualTo(600 - 48 - 8));
    expect(t.takeException(), isNull);
  });

  testWidgets('태블릿 세로: 내용이 짧으면 시트가 내용만큼 (위로 여유)', (t) async {
    await open(t, const Size(800, 1280), bottom: 24);
    final sh = rectOf(t, sheet);
    final max =
        adblockSheetMaxHeight(screenHeight: 1280, topInset: 24, keyboard: 0);
    expect(sh.height, lessThan(max)); // 빈 공간으로 늘어나지 않음
    final scroll = find.byKey(const Key('adblock-rules-scroll'));
    final st = t.state<ScrollableState>(
        find.descendant(of: scroll, matching: find.byType(Scrollable)).first);
    expect(st.position.maxScrollExtent, 0); // 다 보여서 스크롤 필요 없음
  });

  testWidgets('키보드가 떠도 버튼 줄이 키보드 위에 보임', (t) async {
    await open(t, const Size(412, 915), bottom: 48, keyboard: 320);
    final s = rectOf(t, save);
    expect(s.bottom, lessThanOrEqualTo(915 - 320 - 8));
    expect(s.top, greaterThan(24));
    expect(t.takeException(), isNull);
  });

  testWidgets('저장 · 규칙 지우기는 예전처럼 동작', (t) async {
    await open(t, const Size(412, 915), bottom: 48);
    final field = find.widgetWithText(TextField, '더 막을 도메인 · 키워드 (한 줄에 하나)');
    await t.enterText(field, 'popunder\nads.bad.example');
    await t.pump();
    await t.tap(save);
    await t.pumpAndSettle();
    expect(sheet, findsNothing);
    final key = AdBlockConfig.domainKey('https://manatoki.example.net/comic/1');
    final d = AdBlockStore.instance.domain(key);
    expect(d.extraBlocks, containsAll(['popunder', 'ads.bad.example']));

    await t.tap(find.text('열기'));
    await t.pumpAndSettle();
    await t.tap(clear);
    await t.pumpAndSettle();
    expect(AdBlockStore.instance.domain(key).extraBlocks, isEmpty);
  });

  test('최대 높이 계산: 상태바 · 키보드를 빼고 92%', () {
    expect(adblockSheetMaxHeight(screenHeight: 1000, topInset: 0, keyboard: 0),
        920);
    expect(
        adblockSheetMaxHeight(screenHeight: 1000, topInset: 50, keyboard: 450),
        460);
    expect(adblockSheetBottomPadding(const EdgeInsets.only(bottom: 34)), 50);
    expect(adblockSheetBottomPadding(EdgeInsets.zero), 16);
  });
}
