import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/novel/book_spread.dart';
import 'package:toonhub/novel/novel_book.dart';
import 'package:toonhub/novel/novel_reader_screen.dart';
import 'package:toonhub/novel/novel_settings.dart';
import 'package:toonhub/reader/page_turn.dart';
import 'package:toonhub/reader/reader_settings.dart';

void main() {
  final ns = NovelSettings.instance;
  var n = 0;
  var path = '';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ReaderSettings.instance.load();
    await ns.load();
    ns.update((s) => s
      ..flow = NovelFlow.paged
      ..pagesPerTurn = 2);
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['toggle', 'isEnabled']) {
      m.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.$name',
        (_) async => const StandardMessageCodec()
            .encodeMessage(<Object?>[name == 'isEnabled' ? false : null]),
      );
    }
  });

  NovelBook book({int paras = 200}) => NovelBook(
        path: path,
        title: '펼침',
        chapters: [
          NovelChapter('1화', [
            for (var i = 0; i < paras; i++)
              '$i번째 문단. 주인공은 천천히 길을 걸으며 오래된 기억을 떠올렸다. 바람이 불었다.'
          ]),
          const NovelChapter('2화', ['두 번째 화 첫 문단']),
        ],
      );

  Future<NovelReaderScreenState> open(WidgetTester t,
      {Size size = const Size(1280, 800), int paras = 200}) async {
    path = '/t/spread-${n++}.txt';
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
        MaterialApp(home: NovelReaderScreen(book: book(paras: paras))));
    await t.pump();
    await t.pump();
    return t.state(find.byType(NovelReaderScreen));
  }

  String label(WidgetTester t) =>
      t.widget<Text>(find.byKey(const Key('novel-page-number'))).data!;
  int total(WidgetTester t) => int.parse(label(t).split('/').last.trim());
  double pagerPos(WidgetTester t) =>
      t.widget<PageView>(find.byType(PageView)).controller!.page!;

  group('규칙', () {
    test('펼침은 좌우 페이지 + 2장 + 넓은 가로 화면에서만', () {
      bool use(NovelFlow f, bool two, double w, double h) =>
          useNovelSpread(flow: f, twoPage: two, width: w, height: h);
      expect(use(NovelFlow.paged, true, 1280, 800), isTrue); // 태블릿 가로
      expect(use(NovelFlow.paged, true, 800, 1280), isFalse); // 세로
      expect(use(NovelFlow.paged, true, 640, 360), isFalse); // 좁은 폰 가로
      expect(use(NovelFlow.paged, false, 1280, 800), isFalse); // 1장
      expect(use(NovelFlow.scroll, true, 1280, 800), isFalse); // 스크롤
    });

    test('펼침의 좌우 쪽: 왼→오 / 오→왼, 마지막 1장', () {
      expect(spreadPages(0, 5), (left: 0, right: 1));
      expect(spreadPages(1, 5, rtl: true), (left: 3, right: 2));
      expect(spreadPages(2, 5), (left: 4, right: null));
      expect(spreadPages(2, 5, rtl: true), (left: null, right: 4));
    });

    test('넘어가는 장: 앞면은 일어서고(오른쪽), 반을 넘으면 뒷면이 왼쪽으로 내려앉음', () {
      final a = bookLeaf(0.0);
      expect((a.front, a.onLeft, a.angle, a.shade), (true, false, 0.0, 0.0));
      final b = bookLeaf(0.25);
      expect(b.front, isTrue);
      expect(b.onLeft, isFalse);
      expect(b.angle, closeTo(math.pi / 4, 1e-9));
      final c = bookLeaf(0.75);
      expect(c.front, isFalse);
      expect(c.onLeft, isTrue);
      expect(c.angle, closeTo(-math.pi / 4, 1e-9));
      expect(bookLeaf(1).angle, closeTo(0, 1e-9));
      expect(bookLeaf(0.5).shade, closeTo(0.35, 1e-9)); // 세웠을 때 가장 어둡게
      // 오→왼: 좌우와 회전이 거울처럼
      final r = bookLeaf(0.25, rtl: true);
      expect(r.onLeft, isTrue);
      expect(r.angle, closeTo(-math.pi / 4, 1e-9));
      expect(bookLeaf(0.75, rtl: true).onLeft, isFalse);
    });
  });

  testWidgets('태블릿 가로: 양쪽 두 면 + 제본선, 쪽 번호 1-2', (t) async {
    final st = await open(t);
    expect(st.spread, isTrue);
    expect(find.byKey(const ValueKey('spread-0-L')), findsOneWidget);
    expect(find.byKey(const ValueKey('spread-0-R')), findsOneWidget);
    expect(find.byKey(const Key('spread-spine')), findsNWidgets(2));
    expect(label(t), startsWith('1-2 / '));
    // 제목(첫 쪽)은 왼쪽 면에
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('spread-0-L')),
            matching: find.text('1화')),
        findsOneWidget);
  });

  testWidgets('세로 화면 · 좁은 폭에선 한 쪽씩으로 자동 전환, 위치 유지', (t) async {
    final st = await open(t);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    expect(st.page, 4);
    final frac = st.offset;
    // 세로로 돌림
    t.view.physicalSize = const Size(800, 1280);
    await t.pumpAndSettle();
    expect(st.spread, isFalse);
    expect(find.byKey(const Key('spread-spine')), findsNothing);
    expect(label(t), isNot(contains('-')));
    expect((st.offset - frac).abs(), lessThan(0.1));
    // 다시 가로: 펼침, 첫 쪽은 짝수(펼침 시작)
    t.view.physicalSize = const Size(1280, 800);
    await t.pumpAndSettle();
    expect(st.spread, isTrue);
    expect(st.page.isEven, isTrue);
  });

  for (final effect in PageTurnEffect.values) {
    testWidgets('펼침 · ${effect.label}: → 연타 3번 = 3펼침, ← = 한 펼침 뒤로', (t) async {
      ns.update((s) => s.pageEffect = effect);
      final st = await open(t);
      for (var i = 0; i < 3; i++) {
        await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await t.pump(const Duration(milliseconds: 30));
      }
      expect(st.page, 6);
      await t.pumpAndSettle();
      expect(pagerPos(t), 3);
      expect(label(t), startsWith('7-8 / '));
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.pumpAndSettle();
      expect(st.page, 4);
      expect(pagerPos(t), 2);
      await t.pump(const Duration(milliseconds: 500));
      expect(ns.position(path).offset, closeTo(4 / (total(t) - 1), 1e-3));
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('책장 넘기기: 가운데 제본선을 축으로 한 장만 돌고, 손가락을 따라감', (t) async {
    ns.update((s) => s.pageEffect = PageTurnEffect.flip);
    final st = await open(t);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pump();
    await t.pump(const Duration(milliseconds: 120));
    final leaf = t.widget<Transform>(find.byKey(const Key('book-leaf')));
    expect(leaf.alignment, isIn([Alignment.centerLeft, Alignment.centerRight]));
    expect(leaf.transform.storage[0], lessThan(0.999)); // 회전 중
    // 넘기는 동안 바닥에 다음 펼침의 오른쪽 면이 드러나 있음
    expect(find.byKey(const ValueKey('spread-1-R')), findsOneWidget);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('book-leaf')), findsNothing);
    expect(st.page, 2);

    // 손가락으로 조금(반 미만) 끌면 책장이 따라 일어섰다가, 놓으면 제자리로
    var g = await t.startGesture(const Offset(1000, 400));
    await g.moveBy(const Offset(-200, 0));
    await t.pump();
    await g.moveBy(const Offset(-200, 0));
    await t.pump();
    expect(find.byKey(const Key('book-leaf')), findsOneWidget);
    await t.pump(const Duration(seconds: 1)); // 멈췄다 놓기 (빠르게 튕기지 않음)
    await g.up();
    await t.pumpAndSettle();
    expect(st.page, 2);
    // 반 넘게 끌면 넘어감 (한 번 밀면 한 펼침)
    g = await t.startGesture(const Offset(1250, 400));
    for (var i = 0; i < 6; i++) {
      await g.moveBy(const Offset(-200, 0));
      await t.pump();
    }
    await g.up();
    await t.pumpAndSettle();
    expect(st.page, 4);
  });

  testWidgets('손가락 밀기 · 탭 존 · Space · PgUp · 휠: 한 번에 한 펼침', (t) async {
    ns.update((s) => s.pageEffect = PageTurnEffect.slide);
    final st = await open(t);
    await t.fling(find.byType(PageView), const Offset(-600, 0), 1500);
    await t.pumpAndSettle();
    expect(st.page, 2);
    await t.tapAt(const Offset(1240, 400)); // 오른쪽 칸 = 다음
    await t.pumpAndSettle();
    expect(st.page, 4);
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pumpAndSettle();
    expect(st.page, 6);
    await t.sendKeyEvent(LogicalKeyboardKey.pageUp);
    await t.pumpAndSettle();
    expect(st.page, 4);
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await t.sendEventToBinding(pointer.hover(const Offset(640, 400)));
    await t.sendEventToBinding(pointer.scroll(const Offset(0, 100),
        timeStamp: const Duration(seconds: 3)));
    await t.pumpAndSettle();
    expect(st.page, 6);
    await t.fling(find.byType(PageView), const Offset(600, 0), 1500);
    await t.pumpAndSettle();
    expect(st.page, 4);
  });

  testWidgets('끝: 마지막 펼침(1장만 남아도) → 다음 화, 처음: 앞 화 마지막 펼침', (t) async {
    ns.update((s) => s.pageEffect = PageTurnEffect.flip);
    final st = await open(t);
    final count = total(t);
    await t.sendKeyEvent(LogicalKeyboardKey.end);
    await t.pumpAndSettle();
    final lastFirst = (count - 1) ~/ 2 * 2;
    expect(st.page, lastFirst);
    expect(label(t),
        count.isOdd ? '$count / $count' : '${count - 1}-$count / $count');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    expect(st.chapter, 1);
    expect(st.page, 0);
    expect(label(t), '1 / 1'); // 짧은 화: 한 면만
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.pumpAndSettle();
    expect(st.chapter, 0);
    expect(st.page, lastFirst);
    // 첫 펼침에서 ← (앞 화 없음) = 그대로
    await t.sendKeyEvent(LogicalKeyboardKey.home);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.pumpAndSettle();
    expect(st.page, 0);
    expect(st.chapter, 0);
  });

  testWidgets('홀수 쪽 수: 마지막 펼침은 한 면만, 반대쪽은 빈 종이', (t) async {
    final st = await open(t);
    // 쪽 수가 홀수가 될 때까지 문단 수를 바꿔 다시 열기
    var paras = 200;
    while (total(t).isEven && paras < 260) {
      paras += 3;
      await t.pumpWidget(const SizedBox());
      await open(t, paras: paras);
    }
    expect(total(t).isOdd, isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.end);
    await t.pumpAndSettle();
    final unit = total(t) ~/ 2;
    final right = find.byKey(ValueKey('spread-$unit-R'));
    expect(right, findsOneWidget);
    expect(
        find.descendant(of: right, matching: find.byType(Text)), findsNothing);
    expect(st.mounted, isTrue);
  });

  testWidgets('오→왼: 오른쪽 면부터, ←가 다음, 왼쪽 칸 탭이 다음, 밀기도 책 방향', (t) async {
    ns.update((s) => s
      ..rtl = true
      ..pageEffect = PageTurnEffect.flip);
    final st = await open(t);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('spread-0-R')),
            matching: find.text('1화')),
        findsOneWidget);
    expect(t.widget<PageView>(find.byType(PageView)).reverse, isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.pumpAndSettle();
    expect(st.page, 2);
    await t.tapAt(const Offset(40, 400)); // 왼쪽 칸 = 다음 (오→왼)
    await t.pumpAndSettle();
    expect(st.page, 4);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    expect(st.page, 2);
    // 오른쪽으로 밀면 다음 (책장이 왼쪽에서 오른쪽으로)
    await t.fling(find.byType(PageView), const Offset(600, 0), 1500);
    await t.pumpAndSettle();
    expect(st.page, 4);
  });

  testWidgets('W로 1장 ↔ 2장: 넓은 화면에서 펼침이 켜지고 꺼짐, E 효과 · 저장', (t) async {
    final st = await open(t);
    expect(st.spread, isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.keyW);
    await t.pumpAndSettle();
    expect(ns.pagesPerTurn, 1);
    expect(st.spread, isFalse);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    expect(st.page, 1);
    await t.sendKeyEvent(LogicalKeyboardKey.keyW);
    await t.pumpAndSettle();
    expect(st.spread, isTrue);
    // 읽던 비율을 지키며 그 쪽이 든 펼침의 첫 쪽(짝수)으로
    expect(st.page.isEven, isTrue);
    expect(st.page, lessThanOrEqualTo(2));
    final before = ns.pageEffect;
    await t.sendKeyEvent(LogicalKeyboardKey.keyE);
    await t.pump();
    expect(ns.pageEffect, isNot(before));
    await ns.load();
    expect(ns.pagesPerTurn, 2);
  });

  testWidgets('보기 설정: 넘기는 방향(오→왼) 고르기 · 저장', (t) async {
    final st = await open(t);
    st.showSettings();
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('novel-direction')));
    await t.tap(find.text('오→왼 (세로쓰기)'));
    await t.pump();
    expect(ns.rtl, isTrue);
    await ns.load();
    expect(ns.rtl, isTrue);
  });
}
