import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/assist/assist_overlay.dart';
import 'package:toonhub/reader/local_book.dart';
import 'package:toonhub/reader/reader_screen.dart';
import 'package:toonhub/reader/reader_settings.dart';
import 'package:toonhub/reader/spread.dart';

final _png = Uint8List.fromList(const [
  137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, //
  0, 0, 0, 1, 8, 6, 0, 0, 0, 31, 21, 196, 137, 0, 0, 0, 13, 73, 68, 65, 84,
  120, 156, 99, 248, 255, 255, 63, 0, 5, 254, 2, 254, 167, 53, 129, 132, 0, 0,
  0, 0, 73, 69, 78, 68, 174, 66, 96, 130,
]);

/// 보기 설정 시트의 아래 여백: 하단 컨트롤 바 높이 + 시스템 하단 영역(viewPadding.bottom)
void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ReaderSettings.instance.load();
    ReaderSettings.instance.update((s) => s.spreadMode = SpreadMode.off);
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['toggle', 'isEnabled']) {
      m.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.$name',
        (_) async => const StandardMessageCodec()
            .encodeMessage(<Object?>[name == 'isEnabled' ? false : null]),
      );
    }
  });

  test('계산: 바가 보이면 바 높이 + 시스템 영역, 숨기면 시스템 영역만', () {
    expect(
        sheetBottomInset(
            viewPaddingBottom: 48,
            bottomBarHeight: 110,
            bottomBarVisible: true),
        158);
    expect(
        sheetBottomInset(
            viewPaddingBottom: 48,
            bottomBarHeight: 110,
            bottomBarVisible: false),
        48);
    expect(
        sheetBottomInset(
            viewPaddingBottom: 0, bottomBarHeight: 0, bottomBarVisible: true),
        0);
    expect(
        sheetBottomInset(
            viewPaddingBottom: 24, bottomBarHeight: -5, bottomBarVisible: true),
        24);
  });

  void setScreen(WidgetTester t, Size size, double navBar) {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    t.view.viewPadding = FakeViewPadding(bottom: navBar);
    t.view.padding = FakeViewPadding(bottom: navBar);
    addTearDown(t.view.reset);
  }

  double listBottom(WidgetTester t) =>
      (t.widget<ListView>(find.byKey(const Key('quick-assist-list'))).padding
              as EdgeInsets)
          .bottom;

  Future<void> openSheet(WidgetTester t,
      {required double bar, required bool visible}) async {
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => showQuickAssistSheet(ctx,
                  showReaderOptions: true,
                  bottomBarHeight: bar,
                  bottomBarVisible: visible),
              child: const Text('열기'),
            ),
          ),
        ),
      ),
    ));
    await t.tap(find.text('열기'));
    await t.pumpAndSettle();
  }

  testWidgets('하단바 표시: 시트 아래 여백 = 24 + 바 높이 + viewPadding.bottom', (t) async {
    setScreen(t, const Size(412, 915), 48);
    await openSheet(t, bar: 110, visible: true);
    expect(listBottom(t), 24 + 110 + 48);
  });

  testWidgets('하단바 숨김: 시스템 영역만 (빈 공간 없음)', (t) async {
    setScreen(t, const Size(412, 915), 48);
    await openSheet(t, bar: 110, visible: false);
    expect(listBottom(t), 24 + 48);
  });

  for (final (name, size) in [
    ('가로 폰', const Size(915, 412)),
    ('접힌 폴더블', const Size(360, 560)),
    ('태블릿', const Size(1280, 800)),
  ]) {
    testWidgets('$name: 맨 아래 "끝에 닿으면 반복"까지 스크롤해 탭할 수 있어요', (t) async {
      setScreen(t, size, 48);
      await openSheet(t, bar: 110, visible: true);
      expect(t.takeException(), isNull); // 오버플로 없음
      final loop = find.text('끝에 닿으면 반복');
      await t.scrollUntilVisible(loop, 200,
          scrollable: find.descendant(
              of: find.byKey(const Key('quick-assist-list')),
              matching: find.byType(Scrollable)));
      await t.pumpAndSettle();
      // 항목 전체가 화면 안, 시스템 영역 위에 있어요
      final rect = t.getRect(
          find.ancestor(of: loop, matching: find.byType(SwitchListTile)));
      expect(rect.bottom, lessThanOrEqualTo(size.height - 48));
      final before = ReaderSettings.instance.autoTurnLoop;
      await t.tap(loop);
      await t.pump();
      expect(ReaderSettings.instance.autoTurnLoop, !before);
    });
  }

  testWidgets('이미지 뷰어: 보기 설정 시트가 실제 하단 컨트롤 바 높이만큼 올라가요', (t) async {
    setScreen(t, const Size(412, 915), 48);
    await t.pumpWidget(MaterialApp(
        home: ReaderScreen(
            book: LocalBook('/t/inset.cbz', '여백',
                [for (var i = 0; i < 3; i++) BookPage.memory(_png)]))));
    await t.pump();
    // 하단 패널(시스템 영역 48 포함)의 실제 높이
    final panel = t.getSize(find
        .ancestor(of: find.byType(Slider), matching: find.byType(Container))
        .last);
    await t.tap(find.byTooltip('보기 설정'));
    await t.pumpAndSettle();
    expect(listBottom(t), closeTo(24 + (panel.height - 48) + 48, 0.01));
    expect(panel.height, greaterThan(48));
    await t.pumpWidget(const SizedBox());
  });
}
