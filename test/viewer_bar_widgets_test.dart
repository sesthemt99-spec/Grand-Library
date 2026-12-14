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
      expect(find.byIcon(Icons.exit_to_app_rounded), findsNothing);
      expect(find.byTooltip('작품 목록 "원피스 목록"(으)로 돌아가기'), findsOneWidget);

      await t.pumpWidget(_wrap(ReturnButton(
          label: '북마크', toList: false, showText: false, onPressed: () {})));
      expect(find.byIcon(Icons.exit_to_app_rounded), findsOneWidget);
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
}
