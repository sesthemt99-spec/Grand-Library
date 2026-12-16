import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toonhub/screens/viewer_bar_widgets.dart';
import 'package:toonhub/web/bar_auto_hide.dart';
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
      {required bool bar, double keyboard = 0, bool visible = true}) async {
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
                barVisible: visible,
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
      // 바 뒤의 내비게이션 영역 띠는 바에 덮여 보이지 않음
      if (inset > 0) {
        final gap = t.getRect(find.byKey(const ValueKey('viewer-bottom-gap')));
        expect(gap.top, greaterThanOrEqualTo(bar.top));
      }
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
    await pump(t, bar: true, keyboard: 300, visible: false);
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

  for (final (name, size, dpr, top, bottom) in screens) {
    testWidgets('$name: 아래로 스크롤 → 바 숨김, 다시 보임 — 빈 틈 · 내용 튐 없음', (t) async {
      addTearDown(t.view.reset);
      setScreen(t, size, dpr, top, bottom);
      final h = size.height / dpr, inset = bottom / dpr;
      final barH = ViewerBottomBar.height + inset;
      await pump(t, bar: true);
      final web0 = t.getRect(find.byKey(const ValueKey('viewer-web-area')));
      expect(web0.bottom, closeTo(h - barH, 0.01));

      // 숨김 시작: 웹뷰가 곧바로 넓어지고(위쪽 끝은 그대로) 바가 그 위를 덮으며 내려감
      await pump(t, bar: true, visible: false);
      final mid = t.getRect(find.byKey(const ValueKey('viewer-web-area')));
      expect(mid.top, web0.top);
      expect(mid.bottom, closeTo(h - inset, 0.01));
      await t.pump(const Duration(milliseconds: 100));
      final barMid = t.getRect(find.byKey(const ValueKey('viewer-bottom-bar')));
      expect(barMid.top, greaterThan(h - barH)); // 내려가는 중
      // 바가 지나간 자리는 웹뷰 (빈 틈 없음): 바 위쪽 끝까지 웹뷰가 있음
      expect(mid.bottom, greaterThanOrEqualTo(barMid.top));
      await t.pumpAndSettle();
      final gone = t.getRect(find.byKey(const ValueKey('viewer-bottom-bar')));
      expect(gone.top, closeTo(h, 0.01)); // 화면 밖
      final arrows = t.getRect(find.byKey(const ValueKey('page-arrows')));
      expect(arrows.bottom, closeTo(h - inset - 12, 0.01)); // 고정 화살표는 내비 바 위
      taps = 0;
      await t.tap(find.byKey(const ValueKey('page-arrows')));
      expect(taps, 1);
      // 숨은 바는 눌리지 않음
      expect(find.byTooltip('새로고침').hitTestable(), findsNothing);

      // 다시 보임: 바가 먼저 올라오고, 다 올라온 뒤 웹뷰가 바 위에서 끝남
      await pump(t, bar: true, visible: true);
      await t.pump(const Duration(milliseconds: 100));
      expect(t.getRect(find.byKey(const ValueKey('viewer-web-area'))).bottom,
          closeTo(h - inset, 0.01));
      await t.pumpAndSettle();
      final web1 = t.getRect(find.byKey(const ValueKey('viewer-web-area')));
      final bar1 = t.getRect(find.byKey(const ValueKey('viewer-bottom-bar')));
      expect(web1.bottom, closeTo(bar1.top, 0.01));
      expect(bar1.bottom, closeTo(h, 0.01));
      final arrows1 = t.getRect(find.byKey(const ValueKey('page-arrows')));
      expect(arrows1.bottom, lessThanOrEqualTo(bar1.top - 12 + 0.01));
      expect(find.byTooltip('새로고침').hitTestable(), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  group('BarAutoHide (스크롤 방향)', () {
    var now = DateTime(2026);
    BarAutoHide make() => BarAutoHide(now: () => now);
    void later([int ms = 500]) => now = now.add(Duration(milliseconds: ms));

    test('아래로 일정 거리 이상 → 숨김, 조금은 그대로', () {
      final a = make();
      expect(a.onScroll(20), isFalse);
      expect(a.visible, isTrue);
      expect(a.onScroll(30), isTrue); // 50 ≥ 48
      expect(a.visible, isFalse);
    });

    test('위로 스크롤 · 맨 위 · 탭이면 다시 보임', () {
      final a = make();
      a.onScroll(100);
      later();
      expect(a.onScroll(-10), isFalse);
      expect(a.onScroll(-20), isTrue);
      expect(a.visible, isTrue);
      later();
      a.onScroll(100);
      later();
      expect(a.onScroll(-5, atTop: true), isTrue);
      later();
      a.onScroll(100);
      later();
      expect(a.show(), isTrue);
      expect(a.show(), isFalse);
    });

    test('방향이 바뀌면 새로 셈 (흔들림에 반응 안 함)', () {
      final a = make();
      a.onScroll(40);
      a.onScroll(-10);
      expect(a.onScroll(40), isFalse); // 40 < 48 (앞의 40은 버림)
      expect(a.visible, isTrue);
    });

    test('바뀐 직후 레이아웃 변화로 생긴 스크롤은 무시 (깜빡임 방지)', () {
      final a = make();
      a.onScroll(60); // 숨김
      // 웹뷰가 넓어지며 맨 아래에서 밀려 올라간 스크롤
      expect(a.onScroll(-100), isFalse);
      expect(a.visible, isFalse);
      later();
      expect(a.onScroll(-30), isTrue);
    });

    test('PC판처럼 축소해 본 페이지도 화면 dp로 환산', () {
      expect(cssToDp(100, pageWidth: 980, scale: 1, viewWidth: 392),
          closeTo(40, 0.01));
      expect(cssToDp(100, pageWidth: 392, scale: 2, viewWidth: 392), 200);
      expect(cssToDp(10, pageWidth: 0, scale: 1, viewWidth: 392), 10);
      expect(scrollReportJs(), contains("callHandler('glScroll'"));
    });
  });
}
