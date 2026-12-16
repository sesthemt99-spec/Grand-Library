import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toonhub/screens/viewer_bar_widgets.dart';

Widget _wrap(Widget child, {double width = 400}) => MaterialApp(
      home: Scaffold(
        body: Center(
            child: SizedBox(width: width, child: Row(children: [child]))),
      ),
    );

String _badgeText(WidgetTester t) => t
    .widget<Text>(find.byKey(const ValueKey('nav-position-text')))
    .textSpan!
    .toPlainText();

void main() {
  group('방문 순서 표시 (현재 / 전체)', () {
    testWidgets('형식 · 누르기 · 터치 영역', (t) async {
      var taps = 0;
      await t.pumpWidget(
          _wrap(NavPositionBadge(current: 3, total: 5, onTap: () => taps++)));
      expect(_badgeText(t), '3 / 5');
      final size = t.getSize(find.byType(NavPositionBadge));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(40));
      await t.tap(find.byType(NavPositionBadge));
      expect(taps, 1);
      expect(find.bySemanticsLabel(RegExp('방문 순서 3번째, 전체 5개')), findsOneWidget);
    });

    testWidgets('기록을 아직 못 읽었으면 1 / 1, 범위를 벗어난 값은 맞춤', (t) async {
      await t.pumpWidget(_wrap(const NavPositionBadge(current: 0, total: 0)));
      expect(_badgeText(t), '1 / 1');
      await t.pumpWidget(_wrap(const NavPositionBadge(current: 9, total: 4)));
      expect(_badgeText(t), '4 / 4');
    });

    testWidgets('큰 숫자도 76px 칸 안에서 넘치지 않음', (t) async {
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            leadingWidth: 76,
            leading: const Center(
                child: NavPositionBadge(current: 128, total: 1024)),
            title: const Text('아주 긴 제목이 들어가는 웹툰 페이지 이름입니다 정말 길어요'),
          ),
        ),
      ));
      expect(t.takeException(), isNull); // 넘침(overflow) 없음
      expect(_badgeText(t), '128 / 1024');
    });
  });

  group('돌아가기 버튼', () {
    testWidgets('작품 목록 / 사이트 밖 이전 화면 아이콘이 다름', (t) async {
      await t.pumpWidget(_wrap(ReturnButton(
          label: '원피스 목록', toList: true, showText: false, onPressed: () {})));
      expect(find.byIcon(Icons.view_list_rounded), findsOneWidget);
      expect(find.byIcon(Icons.arrow_circle_left_outlined), findsNothing);
      expect(find.byTooltip('작품 목록 "원피스 목록"(으)로 돌아가기'), findsOneWidget);

      await t.pumpWidget(_wrap(ReturnButton(
          label: '북마크', toList: false, showText: false, onPressed: () {})));
      expect(find.byIcon(Icons.arrow_circle_left_outlined), findsOneWidget);
      expect(find.byIcon(Icons.view_list_rounded), findsNothing);
      expect(find.byIcon(Icons.close), findsNothing);
      expect(find.byTooltip('뷰어를 닫고 "북마크"(으)로 나가기'), findsOneWidget);
    });

    testWidgets('넓은 화면은 이름까지, 긴 이름은 말줄임', (t) async {
      var pressed = 0;
      await t.pumpWidget(_wrap(
        ReturnButton(
            label: '서비스 목록 아주 아주 아주 아주 긴 이름입니다 정말로',
            toList: false,
            showText: true,
            onPressed: () => pressed++),
        width: 800,
      ));
      expect(t.takeException(), isNull);
      final text = t.widget<Text>(find.textContaining('서비스 목록'));
      expect(text.overflow, TextOverflow.ellipsis);
      expect(t.getSize(find.byType(ReturnButton)).width, lessThan(240));
      await t.tap(find.byType(ReturnButton));
      expect(pressed, 1);
    });
  });

  group('하단 바 배치 (ViewerBottomBar)', () {
    test('폭이 줄어들 때 줄이는 순서', () {
      final p1280 = planBottomBar(1280), p440 = planBottomBar(440);
      final p360 = planBottomBar(360), p300 = planBottomBar(300);
      expect(
          p1280.returnText && !p1280.compact && !p1280.refreshInMenu, isTrue);
      // 1) 이름 글자부터 숨김
      expect(p440.returnText, isFalse);
      expect(p440.compact, isFalse);
      // 2) 그다음 촘촘하게
      expect(p360.compact, isTrue);
      expect(p360.refreshInMenu, isFalse);
      // 3) 마지막에 새로고침을 메뉴로
      expect(p300.refreshInMenu, isTrue);
    });

    Future<void> pumpBar(WidgetTester t, double width,
        {bool toList = false, double bottomInset = 0}) async {
      t.view.physicalSize = Size(width, 800);
      t.view.devicePixelRatio = 1;
      t.view.padding = FakeViewPadding(top: 24, bottom: bottomInset);
      t.view.viewPadding = FakeViewPadding(top: 24, bottom: bottomInset);
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: const SizedBox.expand(key: ValueKey('page')),
          bottomNavigationBar: ViewerBottomBar(
            navCurrent: 12,
            navTotal: 128,
            canBack: true,
            canForward: true,
            onBack: () {},
            onForward: () {},
            returnLabel: '서비스 목록',
            returnToList: toList,
            onReturn: () {},
            onRefresh: () {},
            bookmarked: false,
            onBookmark: () {},
            menu: (inMenu) => PopupMenuButton<String>(
              key: ValueKey('menu-$inMenu'),
              itemBuilder: (_) => const [],
            ),
          ),
        ),
      ));
    }

    for (final w in [
      300.0,
      320.0,
      360.0,
      400.0,
      600.0,
      800.0,
      1024.0,
      1280.0
    ]) {
      testWidgets('폭 ${w.toInt()}: 넘침 없음 · 버튼끼리 겹치지 않음', (t) async {
        await pumpBar(t, w);
        expect(t.takeException(), isNull);
        final row = find.byKey(const ValueKey('bottom-bar-actions'));
        // 줄의 칸들(배지 · 버튼 · 돌아가기 · 메뉴) 각각의 자리
        final rects = [
          for (final child in t.widget<Row>(row).children)
            t.getRect(find.byWidget(child)),
        ]..sort((a, b) => a.left.compareTo(b.left));
        for (var i = 1; i < rects.length; i++) {
          expect(rects[i - 1].right, lessThanOrEqualTo(rects[i].left + 0.5));
        }
        expect(rects.first.left, greaterThanOrEqualTo(0));
        expect(rects.last.right, lessThanOrEqualTo(w));
        // 버튼 터치 영역: 넓으면 48, 좁으면 40 이상
        final min = planBottomBar(w).compact ? 40.0 : 48.0;
        for (final e in find
            .descendant(of: row, matching: find.byType(IconButton))
            .evaluate()) {
          expect(t.getRect(find.byWidget(e.widget)).height,
              greaterThanOrEqualTo(min - 0.5));
        }
        expect(find.byTooltip('새로고침'),
            planBottomBar(w).refreshInMenu ? findsNothing : findsOneWidget);
      });
    }

    for (final inset in [0.0, 24.0, 48.0]) {
      testWidgets('아래 인셋 ${inset.toInt()}: 버튼이 내비게이션 바 위에, 잘리지 않음', (t) async {
        await pumpBar(t, 400, bottomInset: inset);
        final bar = t.getRect(find.byKey(const ValueKey('viewer-bottom-bar')));
        final row = t.getRect(find.byKey(const ValueKey('bottom-bar-actions')));
        expect(bar.bottom, 800); // 바 배경은 화면 끝까지
        expect(row.bottom, closeTo(800 - inset, 0.01)); // 버튼 줄은 인셋 위
        expect(row.height, ViewerBottomBar.height);
        for (final e in find.byType(IconButton).evaluate()) {
          final r = t.getRect(find.byWidget(e.widget));
          expect(r.bottom, lessThanOrEqualTo(800 - inset + 0.01));
          expect(r.top, greaterThanOrEqualTo(row.top - 0.01));
        }
        // 본문은 바 위에서 끝남
        expect(t.getRect(find.byKey(const ValueKey('page'))).bottom,
            lessThanOrEqualTo(bar.top + 0.01));
      });
    }

    testWidgets('아이콘 크기 통일 (24)과 돌아가기 아이콘 구분', (t) async {
      await pumpBar(t, 1280);
      final icons = t
          .widgetList<IconButton>(find.descendant(
              of: find.byKey(const ValueKey('bottom-bar-actions')),
              matching: find.byType(IconButton)))
          .toList();
      expect(icons, isNotEmpty);
      for (final b in icons) {
        expect(b.iconSize, ViewerBottomBar.iconSize);
      }
      final exit =
          t.widget<Icon>(find.byIcon(Icons.arrow_circle_left_outlined));
      expect(exit.size, ViewerBottomBar.iconSize);
      expect(find.text('서비스 목록'), findsOneWidget); // 넓은 화면은 이름까지

      await pumpBar(t, 1280, toList: true);
      expect(find.byIcon(Icons.view_list_rounded), findsOneWidget);
      expect(find.byIcon(Icons.arrow_circle_left_outlined), findsNothing);
    });
  });
}
