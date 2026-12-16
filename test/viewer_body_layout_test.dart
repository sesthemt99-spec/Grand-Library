import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toonhub/screens/viewer_bar_widgets.dart';
import 'package:toonhub/web/fixed_bottom.dart';

/// (이름, 물리 크기, dpr, 위 인셋, 아래 인셋(물리))
const screens = [
  ('폰 (3버튼 내비)', Size(1080, 2400), 2.75, 110.0, 132.0),
  ('폰 (제스처)', Size(1080, 2400), 2.75, 110.0, 66.0),
  ('폴드 전면', Size(1080, 2520), 2.625, 110.0, 126.0),
  ('폴드 펼침', Size(2184, 1968), 2.625, 100.0, 63.0),
  ('태블릿 가로', Size(2560, 1600), 2.0, 48.0, 96.0),
  ('인셋 없음', Size(1080, 2400), 2.75, 0.0, 0.0),
];

void main() {
  var taps = 0;
  Size? reported;

  Future<void> pump(WidgetTester t,
      {required bool bar, double keyboard = 0}) async {
    await t.pumpWidget(MaterialApp(
      home: Builder(builder: (context) {
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(viewInsets: EdgeInsets.only(bottom: keyboard)),
          child: Scaffold(
            body: SafeArea(
              bottom: false,
              left: false,
              right: false,
              child: ViewerBodyLayout(
                onBodySize: (s) => reported = s,
                keyboardOpen: keyboard > 0,
                bottomBar: bar
                    ? ViewerBottomBar(
                        navCurrent: 1,
                        navTotal: 1,
                        canBack: false,
                        canForward: false,
                        onBack: () {},
                        onForward: () {},
                        returnLabel: '서비스 목록',
                        returnToList: false,
                        onReturn: () {},
                        onRefresh: () {},
                        bookmarked: false,
                        onBookmark: () {},
                        menu: (_) => const Icon(Icons.more_vert),
                      )
                    : null,
                // 웹페이지 대신: 화면 전체 + 오른쪽 아래 고정 ^/v 화살표
                body: Stack(children: [
                  const Positioned.fill(
                      child: ColoredBox(
                          key: ValueKey('page'), color: Color(0xFFEEEEEE))),
                  Positioned(
                    right: 12,
                    bottom: 12,
                    child: GestureDetector(
                      key: const ValueKey('page-arrows'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => taps++,
                      child: const SizedBox(width: 44, height: 88),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        );
      }),
    ));
    await t.pump();
  }

  void setScreen(
      WidgetTester t, Size size, double dpr, double top, double bottom) {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = dpr;
    t.view.padding = FakeViewPadding(top: top, bottom: bottom);
    t.view.viewPadding = FakeViewPadding(top: top, bottom: bottom);
  }

  for (final (name, size, dpr, top, bottom) in screens) {
    testWidgets('$name: 웹뷰는 하단 바 바로 위에서 끝나고 화살표가 가리지 않음', (t) async {
      addTearDown(t.view.reset);
      setScreen(t, size, dpr, top, bottom);
      final h = size.height / dpr, inset = bottom / dpr;

      // 1) 하단 바 표시
      await pump(t, bar: true);
      expect(t.takeException(), isNull);
      final web = t.getRect(find.byKey(const ValueKey('viewer-web-area')));
      final bar = t.getRect(find.byKey(const ValueKey('viewer-bottom-bar')));
      expect(web.top, closeTo(top / dpr, 0.01)); // 상태바 바로 아래
      expect(web.bottom, closeTo(bar.top, 0.01)); // 바 바로 위 (겹침 · 틈 없음)
      expect(bar.bottom, closeTo(h, 0.01)); // 바 배경은 화면 끝까지
      final row = t.getRect(find.byKey(const ValueKey('bottom-bar-actions')));
      expect(row.bottom, closeTo(h - inset, 0.01)); // 버튼은 내비 바 위
      expect(find.byKey(const ValueKey('viewer-bottom-gap')), findsNothing);
      final arrows = t.getRect(find.byKey(const ValueKey('page-arrows')));
      expect(arrows.bottom, lessThanOrEqualTo(bar.top - 12 + 0.01));
      expect(reported!.height, closeTo(web.height, 0.01));
      taps = 0;
      await t.tap(find.byKey(const ValueKey('page-arrows')));
      expect(taps, 1); // 온전히 보이고 눌림

      // 2) 하단 바 숨김 (전체화면): 내비/제스처 영역만큼만 비우고 빈 여백 없음
      await pump(t, bar: false);
      expect(t.takeException(), isNull);
      final web2 = t.getRect(find.byKey(const ValueKey('viewer-web-area')));
      expect(web2.bottom, closeTo(h - inset, 0.01));
      expect(find.byKey(const ValueKey('viewer-bottom-gap')),
          inset > 0 ? findsOneWidget : findsNothing);
      final arrows2 = t.getRect(find.byKey(const ValueKey('page-arrows')));
      expect(arrows2.bottom, closeTo(h - inset - 12, 0.01));
      await t.tap(find.byKey(const ValueKey('page-arrows')));
      expect(taps, 2);

      // 3) 다시 표시해도 원래대로
      await pump(t, bar: true);
      expect(t.getRect(find.byKey(const ValueKey('viewer-web-area'))).bottom,
          closeTo(bar.top, 0.01));
    });
  }

  testWidgets('키보드가 뜨면 바를 숨기고 웹뷰는 키보드 바로 위까지', (t) async {
    addTearDown(t.view.reset);
    setScreen(t, const Size(1080, 2400), 2.75, 110, 132);
    final h = 2400 / 2.75;
    await pump(t, bar: true, keyboard: 300);
    expect(t.takeException(), isNull);
    expect(find.byKey(const ValueKey('viewer-bottom-bar')), findsNothing);
    expect(find.byKey(const ValueKey('viewer-bottom-gap')), findsNothing);
    expect(t.getRect(find.byKey(const ValueKey('viewer-web-area'))).bottom,
        closeTo(h - 300, 0.01));
  });

  test('페이지에 웹뷰 크기 알려 주는 호출', () {
    expect(setViewJs(392.7, 760.04),
        'window.__glSetView&&window.__glSetView(392.7,760.0);');
    final js = fixedBottomGuardJs();
    expect(js, contains('__glSetView'));
    expect(js, contains("position === 'fixed'"));
    // 확대 중이거나 어긋남이 없으면 손대지 않음
    expect(js, contains('vv.scale > 1.01'));
    expect(js, contains('if (e <= 4) return 0;'));
  });
}
