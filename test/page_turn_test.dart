import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/novel/novel_book.dart';
import 'package:toonhub/novel/novel_reader_screen.dart';
import 'package:toonhub/novel/novel_settings.dart';
import 'package:toonhub/reader/local_book.dart';
import 'package:toonhub/reader/page_turn.dart';
import 'package:toonhub/reader/reader_screen.dart';
import 'package:toonhub/reader/reader_settings.dart';
import 'package:toonhub/reader/spread.dart';

final _png = Uint8List.fromList([
  137,
  80,
  78,
  71,
  13,
  10,
  26,
  10,
  0,
  0,
  0,
  13,
  73,
  72,
  68,
  82,
  0,
  0,
  0,
  2,
  0,
  0,
  0,
  2,
  8,
  2,
  0,
  0,
  0,
  253,
  212,
  154,
  115,
  0,
  0,
  0,
  19,
  73,
  68,
  65,
  84,
  120,
  156,
  99,
  248,
  207,
  192,
  240,
  159,
  1,
  140,
  255,
  51,
  48,
  0,
  0,
  31,
  238,
  3,
  253,
  53,
  27,
  0,
  51,
  0,
  0,
  0,
  0,
  73,
  69,
  78,
  68,
  174,
  66,
  96,
  130
]);

void main() {
  final rs = ReaderSettings.instance;
  final ns = NovelSettings.instance;
  // 테스트마다 다른 파일 (앞 테스트의 뷰어가 닫히며 저장한 쪽이 섞이지 않게)
  var n = 0;
  var path = '';

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await rs.load();
    await ns.load();
    rs.update((s) => s.spreadMode = SpreadMode.off);
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['toggle', 'isEnabled']) {
      m.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.$name',
        (_) async => const StandardMessageCodec()
            .encodeMessage(<Object?>[name == 'isEnabled' ? false : null]),
      );
    }
  });

  Future<void> openImages(WidgetTester t, int pages) async {
    path = '/t/effects-${n++}.cbz';
    t.view.physicalSize = const Size(800, 1200); // 세로 태블릿
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        home: ReaderScreen(
            book: LocalBook(path, '효과 시험',
                [for (var i = 0; i < pages; i++) BookPage.memory(_png)]))));
    await t.pump();
  }

  double pagerPos(WidgetTester t) =>
      t.widget<PageView>(find.byType(PageView)).controller!.page!;

  group('효과 값', () {
    test('이름 저장 · 읽기 (모르는 값은 슬라이드)', () {
      for (final e in PageTurnEffect.values) {
        expect(PageTurnEffect.parse(e.name), e);
      }
      expect(PageTurnEffect.parse('curl3d'), PageTurnEffect.slide);
      expect(PageTurnEffect.parse(null), PageTurnEffect.slide);
      expect(PageTurnEffect.none.duration, Duration.zero);
      expect(PageTurnEffect.flip.duration.inMilliseconds, lessThan(500));
    });

    test('책장 회전: 가운데 0°, 옆으로 갈수록 커지고, 오→왼은 반대 방향', () {
      expect(flipAngle(0), 0);
      expect(flipAngle(-0.5), closeTo(-1.5708, 1e-3)); // 나가는 쪽 90°
      expect(flipAngle(0.5), closeTo(1.5708, 1e-3)); // 들어오는 쪽 90°
      expect(flipAngle(0.25, reverse: true), -flipAngle(0.25));
    });

    testWidgets('한 프레임: 페이드는 투명도, 책장은 90° 넘으면 숨김', (t) async {
      Widget frame(PageTurnEffect e, double d) => MaterialApp(
          home: pageTurnFrame(
              effect: e, delta: d, reverse: false, child: const Text('쪽')));
      await t.pumpWidget(frame(PageTurnEffect.fade, 0.25));
      expect(t.widget<Opacity>(find.byType(Opacity)).opacity, closeTo(0.84375, 1e-9)); // smoothstep
      await t.pumpWidget(frame(PageTurnEffect.flip, 0.25));
      expect(find.byType(Transform), findsWidgets);
      expect(find.byType(Opacity), findsNothing);
      await t.pumpWidget(frame(PageTurnEffect.flip, -0.7));
      expect(t.widget<Opacity>(find.byType(Opacity)).opacity, 0);
      await t.pumpWidget(frame(PageTurnEffect.slide, 0.4));
      expect(find.byType(Opacity), findsNothing);
    });
  });

  group('이미지 뷰어', () {
    for (final effect in PageTurnEffect.values) {
      testWidgets('${effect.label}: → 연타 5번이 모두 반영되고 목표 쪽에서 멈춤', (t) async {
        rs.update((s) => s.pageEffect = effect);
        await openImages(t, 10);
        for (var i = 0; i < 5; i++) {
          await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await t.pump(const Duration(milliseconds: 30)); // 애니메이션 도중에 또
        }
        await t.pumpAndSettle();
        expect(pagerPos(t), 5);
        expect(rs.lastPage(path), 5);
        // 거꾸로 연타도
        for (var i = 0; i < 3; i++) {
          await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
          await t.pump(const Duration(milliseconds: 15));
        }
        await t.pumpAndSettle();
        expect(pagerPos(t), 2);
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('없음: 기다리지 않아도 바로 다음 쪽', (t) async {
      rs.update((s) => s.pageEffect = PageTurnEffect.none);
      await openImages(t, 4);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump();
      expect(pagerPos(t), 1);
    });

    testWidgets('페이드 · 책장: 넘기는 도중 프레임에 효과가 보임', (t) async {
      rs.update((s) => s.pageEffect = PageTurnEffect.fade);
      await openImages(t, 4);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      final mid = t
          .widgetList<Opacity>(find.byType(Opacity))
          .map((o) => o.opacity)
          .where((o) => o > 0 && o < 1);
      expect(mid, isNotEmpty);
      await t.pumpAndSettle();

      rs.update((s) => s.pageEffect = PageTurnEffect.flip);
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump();
      await t.pump(const Duration(milliseconds: 120));
      final rotated = t.widgetList<Transform>(find.byType(Transform)).where(
          (tr) =>
              tr.transform.storage[0] < 0.999 && tr.transform.storage[0] > -1);
      expect(rotated, isNotEmpty);
      await t.pumpAndSettle();
      expect(pagerPos(t), 2);
    });

    testWidgets('터치존 연타 · 휠: 씹히지 않고 수렴, 손으로 밀어도 넘어감', (t) async {
      rs.update((s) => s.pageEffect = PageTurnEffect.flip);
      await openImages(t, 10);
      for (var i = 0; i < 3; i++) {
        await t.tapAt(const Offset(760, 600)); // 오른쪽 칸 = 다음
        await t.pump(const Duration(milliseconds: 60));
      }
      // 세 번째 탭은 두 번 누르기 대기 시간이 지나야 한 번 누름으로 처리돼요
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      expect(pagerPos(t), 3);
      expect(rs.lastPage(path), 3);

      // 휠: 0.14초보다 간격을 두고 2번
      final center = t.getCenter(find.byType(PageView));
      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      for (var i = 0; i < 2; i++) {
        await t.sendEventToBinding(pointer.hover(center));
        await t.sendEventToBinding(pointer.scroll(const Offset(0, 100),
            timeStamp: Duration(milliseconds: 1000 + i * 200)));
        await t.pump(const Duration(milliseconds: 200));
      }
      // 트랙패드처럼 0.14초 안에 쏟아지는 휠은 한 번만
      for (var i = 0; i < 5; i++) {
        await t.sendEventToBinding(pointer.scroll(const Offset(0, 20),
            timeStamp: Duration(milliseconds: 2000 + i * 10)));
      }
      await t.pumpAndSettle();
      expect(pagerPos(t), 6);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.pumpAndSettle();
      expect(pagerPos(t), 5);

      // 손가락 밀기
      await t.fling(find.byType(PageView), const Offset(-500, 0), 1500);
      await t.pumpAndSettle();
      expect(pagerPos(t), 6);
      expect(rs.lastPage(path), 6);
    });

    testWidgets('넘기는 도중 화면을 눌러도(가운데 = 메뉴) 목표 쪽까지 마저 감', (t) async {
      rs.update((s) => s.pageEffect = PageTurnEffect.flip);
      await openImages(t, 10);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump(const Duration(milliseconds: 100));
      await t.tapAt(const Offset(400, 600)); // 가운데: 애니메이션을 잡았다 놓음
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      expect(pagerPos(t), 1);
      expect(rs.lastPage(path), 1);
      // 그다음 넘김도 정확히 한 칸
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pumpAndSettle();
      expect(pagerPos(t), 2);
    });

    testWidgets('2쪽 보기 + 오→왼 + 책장: 펼침 단위로 넘김', (t) async {
      rs.update((s) => s
        ..pageEffect = PageTurnEffect.flip
        ..spreadMode = SpreadMode.always
        ..coverAlone = true
        ..direction = ReadDirection.rtl);
      await openImages(t, 7); // [0] [1,2] [3,4] [5,6]
      // 오→왼에선 ←가 다음
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.pump(const Duration(milliseconds: 40));
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.pumpAndSettle();
      expect(pagerPos(t), 2);
      expect(rs.lastPage(path), 3);
      expect(t.widget<PageView>(find.byType(PageView)).reverse, isTrue);
    });

    testWidgets('End → Home: 멀리 가도 마지막 한 칸만 움직이고 곧장 도착', (t) async {
      rs.update((s) => s.pageEffect = PageTurnEffect.slide);
      await openImages(t, 50);
      await t.sendKeyEvent(LogicalKeyboardKey.end);
      await t.pump();
      expect(pagerPos(t), greaterThanOrEqualTo(48)); // 바로 앞까지 즉시
      await t.pumpAndSettle();
      expect(pagerPos(t), 49);
      await t.sendKeyEvent(LogicalKeyboardKey.home);
      await t.pumpAndSettle();
      expect(pagerPos(t), 0);
    });
  });

  group('소설 리더 (좌우 페이지)', () {
    var novelPath = '';
    NovelBook book() => NovelBook(path: novelPath, title: '효과', chapters: [
          NovelChapter('1화', [
            for (var i = 0; i < 160; i++)
              '$i번째 문단. 주인공은 천천히 길을 걸으며 오래된 기억을 떠올렸다. 바람이 불었다.'
          ]),
          const NovelChapter('2화', ['두 번째 화']),
        ]);

    int total(WidgetTester t) => int.parse(t
        .widget<Text>(find.byKey(const Key('novel-page-number')))
        .data!
        .split('/')
        .last
        .trim());

    Future<NovelReaderScreenState> open(WidgetTester t) async {
      t.view.physicalSize = const Size(600, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      ns.update((s) => s.flow = NovelFlow.paged);
      novelPath = '/t/effects-${n++}.txt'; // 앞 테스트가 닫히며 저장한 위치가 섞이지 않게
      await t.pumpWidget(MaterialApp(home: NovelReaderScreen(book: book())));
      await t.pump();
      await t.pump();
      return t.state(find.byType(NovelReaderScreen));
    }

    for (final effect in PageTurnEffect.values) {
      testWidgets('${effect.label}: 연타 4번 → 4쪽, 쪽 번호 · 위치 저장', (t) async {
        ns.update((s) => s.pageEffect = effect);
        final st = await open(t);
        for (var i = 0; i < 4; i++) {
          await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await t.pump(const Duration(milliseconds: 25));
        }
        expect(st.page, 4); // 목표는 바로 반영
        await t.pumpAndSettle();
        expect(pagerPos(t), 4);
        expect(find.textContaining('5 / '), findsOneWidget);
        await t.pump(const Duration(milliseconds: 500));
        expect(ns.position(novelPath).offset, greaterThan(0));
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('책장 넘기기 중에도 끝 쪽 → 다음 화로 이어짐', (t) async {
      ns.update((s) => s.pageEffect = PageTurnEffect.flip);
      final st = await open(t);
      await t.sendKeyEvent(LogicalKeyboardKey.end);
      await t.pump(const Duration(milliseconds: 50));
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight); // 애니메이션 도중
      await t.pumpAndSettle();
      expect(st.chapter, 1);
      expect(st.page, 0);
    });

    for (final effect in PageTurnEffect.values) {
      testWidgets('2장씩 · ${effect.label}: → 연타 3번 = 6쪽, ← 한 번 = 4쪽', (t) async {
        ns.update((s) => s
          ..pageEffect = effect
          ..pagesPerTurn = 2);
        final st = await open(t);
        expect(total(t), greaterThan(8));
        for (var i = 0; i < 3; i++) {
          await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await t.pump(const Duration(milliseconds: 25));
        }
        expect(st.page, 6);
        await t.pumpAndSettle();
        expect(pagerPos(t), 6);
        expect(find.textContaining('7 / '), findsOneWidget);
        await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await t.pumpAndSettle();
        expect(pagerPos(t), 4);
        await t.pump(const Duration(milliseconds: 500));
        final pos = ns.position(novelPath);
        expect(pos.offset, closeTo(4 / (total(t) - 1), 1e-3));
        expect(t.takeException(), isNull);
      });
    }

    testWidgets('2장씩: 끝에 1장만 남으면 마지막 쪽에서 멈춤 → 다음 넘김에 다음 화', (t) async {
      ns.update((s) => s
        ..pageEffect = PageTurnEffect.flip
        ..pagesPerTurn = 2);
      final st = await open(t);
      final last = total(t) - 1;
      // 마지막 쪽 바로 앞(남은 쪽 1장)으로
      st.next();
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.end);
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft); // last - 2
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight); // 다시 last
      await t.pumpAndSettle();
      expect(st.page, last);
      // last-1에서 → : 범위를 넘지 않고 last
      st.goChapter(0, offset: (last - 1) / last);
      await t.pumpAndSettle();
      expect(st.page, last - 1);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pumpAndSettle();
      expect(st.page, last);
      expect(st.chapter, 0);
      expect(pagerPos(t), last);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pumpAndSettle();
      expect(st.chapter, 1);
      expect(st.page, 0);
      // 다음 화 첫 쪽에서 ← = 앞 화 마지막 쪽
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.pumpAndSettle();
      expect(st.chapter, 0);
      expect(st.page, last);
    });

    testWidgets('2장씩: 처음 쪽 근처에선 첫 쪽에서 멈춤', (t) async {
      ns.update((s) => s..pagesPerTurn = 2);
      final st = await open(t);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.pumpAndSettle();
      expect(st.page, 0);
      // 1쪽(두 번째)에서 ← → 0쪽 (−1로 넘어가지 않음)
      st.goChapter(0, offset: 1 / (total(t) - 1));
      await t.pumpAndSettle();
      expect(st.page, 1);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await t.pumpAndSettle();
      expect(st.page, 0);
      expect(st.chapter, 0);
      expect(pagerPos(t), 0);
    });

    testWidgets('2장씩: 탭 존 · Space · PgUp · 휠 · 손가락 밀기 모두 2쪽', (t) async {
      ns.update((s) => s
        ..pageEffect = PageTurnEffect.slide
        ..pagesPerTurn = 2);
      final st = await open(t);
      await t.tapAt(const Offset(560, 450)); // 오른쪽 칸 = 다음
      await t.pumpAndSettle();
      expect(st.page, 2);
      await t.sendKeyEvent(LogicalKeyboardKey.space);
      await t.pumpAndSettle();
      expect(st.page, 4);
      await t.sendKeyEvent(LogicalKeyboardKey.pageUp);
      await t.pumpAndSettle();
      expect(st.page, 2);
      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      await t.sendEventToBinding(pointer.hover(const Offset(300, 450)));
      await t.sendEventToBinding(pointer.scroll(const Offset(0, 100),
          timeStamp: const Duration(seconds: 5)));
      await t.pumpAndSettle();
      expect(st.page, 4);
      // 손가락으로 왼쪽으로 밀기: 한 쪽 넘어간 뒤 한 쪽 더 이어서
      await t.fling(find.byType(PageView), const Offset(-400, 0), 1500);
      await t.pumpAndSettle();
      expect(st.page, 6);
      expect(pagerPos(t), 6);
      // 오른쪽으로 밀기 = 2쪽 뒤로
      await t.fling(find.byType(PageView), const Offset(400, 0), 1500);
      await t.pumpAndSettle();
      expect(st.page, 4);
      expect(pagerPos(t), 4);
    });

    testWidgets('2장씩 설정: 보기 시트 · W 키 · 저장, 1장으로 되돌리면 1쪽씩', (t) async {
      ns.update((s) => s.pagesPerTurn = 1);
      final st = await open(t);
      st.showSettings();
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const Key('novel-pages-per-turn')));
      await t.tap(find.text('2장'));
      await t.pump();
      expect(ns.pagesPerTurn, 2);
      await ns.load();
      expect(ns.pagesPerTurn, 2);
      Navigator.of(t.element(find.byType(NovelSettingsSheet))).pop();
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.keyW);
      await t.pump();
      expect(ns.pagesPerTurn, 1);
      expect(find.text('1장씩 넘겨요.'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pumpAndSettle();
      expect(st.page, 1);
    });

    testWidgets('E 키로 효과 바꾸기 · 설정 시트에서 고르기 · 저장', (t) async {
      ns.update((s) => s.pageEffect = PageTurnEffect.slide);
      await open(t);
      await t.sendKeyEvent(LogicalKeyboardKey.keyE);
      await t.pump();
      expect(ns.pageEffect, PageTurnEffect.fade);
      expect(find.text('넘김 효과: 페이드'), findsOneWidget);

      final st =
          t.state<NovelReaderScreenState>(find.byType(NovelReaderScreen));
      st.showSettings();
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const Key('page-effect-flip')));
      await t.tap(find.byKey(const Key('page-effect-flip')));
      await t.pump();
      expect(ns.pageEffect, PageTurnEffect.flip);
      await ns.load();
      expect(ns.pageEffect, PageTurnEffect.flip);
    });
  });

  testWidgets('이미지 뷰어 효과도 저장되고 다시 읽힘', (t) async {
    rs.update((s) => s.pageEffect = PageTurnEffect.fade);
    await rs.load();
    expect(rs.pageEffect, PageTurnEffect.fade);
  });
}
