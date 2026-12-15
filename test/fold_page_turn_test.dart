import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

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

/// 갤럭시 Z 폴드 계열 크기 (물리 픽셀, dpr 2.625)
const foldInnerLandscape = Size(2184, 1968); // ≈ 832 × 750 dp
const foldInnerPortrait = Size(1968, 2184); // ≈ 750 × 832 dp
const foldCover = Size(1080, 2520); // ≈ 411 × 960 dp
const foldDpr = 2.625;

void main() {
  final ns = NovelSettings.instance;
  final rs = ReaderSettings.instance;
  var n = 0;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await rs.load();
    await ns.load();
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['toggle', 'isEnabled']) {
      m.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.$name',
        (_) async => const StandardMessageCodec()
            .encodeMessage(<Object?>[name == 'isEnabled' ? false : null]),
      );
    }
  });

  void setScreen(WidgetTester t, Size physical,
      {double dpr = foldDpr, double top = 63, double bottom = 126}) {
    t.view.physicalSize = physical;
    t.view.devicePixelRatio = dpr;
    t.view.padding = FakeViewPadding(top: top, bottom: bottom);
    t.view.viewPadding = FakeViewPadding(top: top, bottom: bottom);
  }

  Future<NovelReaderScreenState> openNovel(WidgetTester t, Size physical,
      {double dpr = foldDpr}) async {
    setScreen(t, physical, dpr: dpr);
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        home: NovelReaderScreen(
            book:
                NovelBook(path: '/t/fold-${n++}.txt', title: 'fold', chapters: [
      NovelChapter('1화', [
        for (var i = 0; i < 200; i++)
          '$i번째 문단. 주인공은 천천히 길을 걸으며 오래된 기억을 떠올렸다. 바람이 불었다.'
      ]),
    ]))));
    await t.pump();
    await t.pump();
    return t.state(find.byType(NovelReaderScreen));
  }

  double pagerPos(WidgetTester t) =>
      t.widget<PageView>(find.byType(PageView)).controller!.page!;
  final leaf = find.byKey(const Key('book-leaf'));
  String label(WidgetTester t) =>
      t.widget<Text>(find.byKey(const Key('novel-page-number'))).data!;

  /// 화면에 그려진 본문 줄 중 가장 아래 (논리 좌표)
  double lowestText(WidgetTester t) {
    var max = 0.0;
    final w = t.view.physicalSize.width / t.view.devicePixelRatio;
    for (final e in find.byType(RichText).evaluate()) {
      final box = e.renderObject as RenderBox?;
      if (box == null || !box.attached) continue;
      if (!(e.widget as RichText).text.toPlainText().contains('문단')) continue;
      final r = box.localToGlobal(Offset.zero) & box.size;
      if (r.left < 0 || r.left >= w) continue;
      if (r.bottom > max) max = r.bottom;
    }
    return max;
  }

  group('펼침 규칙 (폴더블 · 대화면)', () {
    bool use(double w, double h, {bool hinge = false}) => useNovelSpread(
        flow: NovelFlow.paged,
        twoPage: true,
        width: w,
        height: h,
        verticalHinge: hinge);

    test('폴드 안쪽 화면은 가로 · 세로(거의 정사각형) 모두 펼침', () {
      expect(use(832, 750), isTrue);
      expect(use(750, 832), isTrue);
      expect(use(1280, 800), isTrue); // 태블릿 가로
      expect(use(800, 1280), isFalse); // 태블릿 세로
      expect(use(411, 960), isFalse); // 폴드 바깥 화면
      expect(use(640, 360), isFalse); // 폰 가로
      expect(use(650, 900, hinge: true), isTrue); // 세로 접힘선이 있으면
      expect(use(500, 900, hinge: true), isFalse); // 그래도 너무 좁으면 한 쪽
      expect(
          useNovelSpread(
              flow: NovelFlow.paged, twoPage: false, width: 832, height: 750),
          isFalse);
    });

    test('세로 접힘선 · 힌지 찾기', () {
      const screen = Size(800, 900);
      expect(verticalHingeWidth(const [], screen), isNull);
      expect(
          verticalHingeWidth(const [
            DisplayFeature(
                bounds: Rect.fromLTWH(390, 0, 20, 900),
                type: DisplayFeatureType.hinge,
                state: DisplayFeatureState.postureFlat),
          ], screen),
          20);
      expect(
          verticalHingeWidth(const [
            DisplayFeature(
                bounds: Rect.fromLTWH(400, 0, 0, 900),
                type: DisplayFeatureType.fold,
                state: DisplayFeatureState.postureHalfOpened),
          ], screen),
          0);
      // 가로 접힘선(플립 등)이나 카메라 구멍은 아님
      expect(
          verticalHingeWidth(const [
            DisplayFeature(
                bounds: Rect.fromLTWH(0, 440, 800, 0),
                type: DisplayFeatureType.fold,
                state: DisplayFeatureState.postureFlat),
            DisplayFeature(
                bounds: Rect.fromLTWH(380, 0, 40, 40),
                type: DisplayFeatureType.cutout,
                state: DisplayFeatureState.unknown),
          ], screen),
          isNull);
    });
  });

  group('소설 리더 · 폴드', () {
    for (final (name, size) in [
      ('안쪽 화면 가로', foldInnerLandscape),
      ('안쪽 화면 세로(거의 정사각형)', foldInnerPortrait),
    ]) {
      testWidgets('$name: 2단 펼침에서 책장 넘기기 효과 (제본선 축 한 장)', (t) async {
        ns.update((s) => s
          ..flow = NovelFlow.paged
          ..pagesPerTurn = 2
          ..pageEffect = PageTurnEffect.flip);
        final st = await openNovel(t, size);
        expect(st.spread, isTrue);
        await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await t.pump();
        await t.pump(const Duration(milliseconds: 90));
        expect(leaf, findsOneWidget); // 넘어가는 장이 보임
        await t.pumpAndSettle();
        expect(leaf, findsNothing);
        expect(st.page, 2);
        expect(pagerPos(t), 1);
        expect(label(t), startsWith('3-4 / '));
        // 손가락으로 밀어도 장이 따라 넘어감
        final w = size.width / foldDpr;
        final g = await t.startGesture(Offset(w - 20, 300));
        for (var i = 0; i < 8; i++) {
          await g.moveBy(Offset(-w / 9, 0));
          await t.pump();
          if (i == 3) expect(leaf, findsOneWidget);
        }
        await g.up();
        await t.pumpAndSettle();
        expect(st.page, 4);
      });
    }

    testWidgets('바깥 화면(좁은 세로)은 한 쪽 · 책장 넘기기 3D 회전', (t) async {
      ns.update((s) => s
        ..flow = NovelFlow.paged
        ..pagesPerTurn = 2
        ..pageEffect = PageTurnEffect.flip);
      final st = await openNovel(t, foldCover);
      expect(st.spread, isFalse);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump();
      await t.pump(const Duration(milliseconds: 120));
      final rotating = t.widgetList<Transform>(find.byType(Transform)).where(
          (tr) =>
              tr.transform.storage[11] != 0 && tr.transform.storage[0] < 0.999);
      expect(rotating, isNotEmpty);
      await t.pumpAndSettle();
      expect(st.page, 2);
    });

    testWidgets('펼친 직후 바로 넘겨도 효과와 함께 (예전엔 효과 없이 바로 바뀜)', (t) async {
      ns.update((s) => s
        ..flow = NovelFlow.paged
        ..pagesPerTurn = 2
        ..pageEffect = PageTurnEffect.flip);
      final st = await openNovel(t, foldCover);
      expect(st.spread, isFalse);
      // 펼치기 → 화면이 다시 그려지기 전에 넘김
      setScreen(t, foldInnerLandscape);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      expect(st.page, 0); // 아직 넘기지 않고 모아 둠
      await t.pump();
      await t.pump(const Duration(milliseconds: 90));
      expect(st.spread, isTrue);
      expect(leaf, findsOneWidget); // 새 펼침에서 책장 넘기기로
      await t.pumpAndSettle();
      expect(st.page, 2);
      expect(pagerPos(t), 1);
      expect(t.takeException(), isNull);
    });

    testWidgets('넘기는 도중 접어도 위치가 맞고, 접은 뒤에도 효과가 그대로', (t) async {
      ns.update((s) => s
        ..flow = NovelFlow.paged
        ..pagesPerTurn = 2
        ..pageEffect = PageTurnEffect.flip);
      final st = await openNovel(t, foldInnerLandscape);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump(const Duration(milliseconds: 60));
      setScreen(t, foldCover); // 도중에 접기
      await t.pumpAndSettle();
      expect(st.spread, isFalse);
      expect(pagerPos(t), st.page.toDouble()); // 화면과 진도가 같은 쪽
      final before = st.page;
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump();
      await t.pump(const Duration(milliseconds: 120));
      expect(
          t.widgetList<Transform>(find.byType(Transform)).where((tr) =>
              tr.transform.storage[11] != 0 && tr.transform.storage[0] < 0.999),
          isNotEmpty);
      await t.pumpAndSettle();
      // 접은 전면 화면은 화면별 설정으로 1장씩 (v1.15)
      expect(st.page, before + 1);
      expect(t.takeException(), isNull);
    });

    testWidgets('세로 힌지(틈 있음): 펼침 + 가운데 여백에 힌지 너비를 더해 글이 걸리지 않음', (t) async {
      ns.update((s) => s
        ..flow = NovelFlow.paged
        ..pagesPerTurn = 2
        ..pageEffect = PageTurnEffect.flip);
      t.view.displayFeatures = const [
        DisplayFeature(
            bounds: Rect.fromLTWH(310, 0, 30, 900),
            type: DisplayFeatureType.hinge,
            state: DisplayFeatureState.postureFlat),
      ];
      final st = await openNovel(t, const Size(650, 900), dpr: 1);
      expect(st.spread, isTrue);
      // 힌지(310~340) 안에는 본문 글자가 없음
      for (final e in find.byType(RichText).evaluate()) {
        if (!(e.widget as RichText).text.toPlainText().contains('문단')) continue;
        final box = e.renderObject as RenderBox;
        final r = box.localToGlobal(Offset.zero) & box.size;
        if (r.left < 0 || r.left > 650) continue;
        expect(r.right <= 310 || r.left >= 340, isTrue, reason: '$r');
      }
    });

    for (final (name, size) in [
      ('안쪽 가로', foldInnerLandscape),
      ('안쪽 세로', foldInnerPortrait),
      ('바깥', foldCover),
    ]) {
      testWidgets('화면 높이 자동 맞춤 · $name: 마지막 줄이 내비게이션 바 위', (t) async {
        ns.update((s) => s
          ..flow = NovelFlow.paged
          ..pagesPerTurn = 2);
        final st = await openNovel(t, size);
        final visibleBottom = (size.height - 126) / foldDpr;
        for (var i = 0; i < 4; i++) {
          expect(lowestText(t), lessThanOrEqualTo(visibleBottom),
              reason: '쪽 ${st.page}');
          st.next();
          await t.pumpAndSettle();
        }
      });
    }

    testWidgets('접기 · 펼치기 · 회전을 오가도 잘림 없이 다시 맞춤', (t) async {
      ns.update((s) => s
        ..flow = NovelFlow.paged
        ..pagesPerTurn = 2);
      final st = await openNovel(t, foldInnerLandscape);
      for (final size in [
        foldCover,
        foldInnerPortrait,
        foldInnerLandscape,
        foldCover
      ]) {
        setScreen(t, size);
        await t.pumpAndSettle();
        expect(lowestText(t), lessThanOrEqualTo((size.height - 126) / foldDpr));
        st.next();
        await t.pumpAndSettle();
        expect(lowestText(t), lessThanOrEqualTo((size.height - 126) / foldDpr));
      }
      expect(t.takeException(), isNull);
    });
  });

  group('만화 뷰어 · 2쪽 보기', () {
    Future<void> openImages(WidgetTester t, int pages, Size physical) async {
      setScreen(t, physical, top: 0, bottom: 0);
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
          home: ReaderScreen(
              book: LocalBook('/t/fold-img-${n++}.cbz', '만화',
                  [for (var i = 0; i < pages; i++) BookPage.memory(_png)]))));
      await t.pump();
    }

    testWidgets('펼침 + 책장 넘기기: 제본선을 축으로 한 장 (전체가 도는 일반 전환 아님)', (t) async {
      rs.update((s) => s
        ..pageEffect = PageTurnEffect.flip
        ..spreadMode = SpreadMode.always
        ..coverAlone = true
        ..direction = ReadDirection.ltr);
      await openImages(t, 7, foldInnerLandscape); // [0] [1,2] [3,4] [5,6]
      // 표지(한 쪽)는 왼→오 책이면 오른쪽 면
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('img-spread-0-R')),
              matching: find.byType(Image)),
          findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('img-spread-0-L')),
              matching: find.byType(Image)),
          findsNothing);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(leaf, findsOneWidget);
      await t.pumpAndSettle();
      expect(pagerPos(t), 1);
      expect(rs.lastPage('/t/fold-img-${n - 1}.cbz'), 1);
    });

    testWidgets('오→왼 만화: 표지는 왼쪽 면, 넘기면 장이 오른쪽으로', (t) async {
      rs.update((s) => s
        ..pageEffect = PageTurnEffect.flip
        ..spreadMode = SpreadMode.always
        ..coverAlone = true
        ..direction = ReadDirection.rtl);
      await openImages(t, 5, foldInnerLandscape);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('img-spread-0-L')),
              matching: find.byType(Image)),
          findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft); // 오→왼: ←가 다음
      // 앞 절반: 왼쪽 면이 제본선(오른쪽 끝)을 축으로 일어서고,
      // 뒤 절반: 그 뒷면이 오른쪽 면으로 (축 = 왼쪽 끝 = 제본선)
      final seen = <Alignment>{};
      for (var i = 0; i < 30; i++) {
        await t.pump(const Duration(milliseconds: 16));
        if (leaf.evaluate().isNotEmpty) {
          seen.add(t.widget<Transform>(leaf).alignment! as Alignment);
        }
      }
      expect(seen, containsAll([Alignment.centerRight, Alignment.centerLeft]));
      await t.pumpAndSettle();
      expect(pagerPos(t), 1);
      // 펼침 [1,2]: 오→왼이라 왼쪽 면 = 2쪽, 오른쪽 면 = 1쪽
      expect(find.byKey(const ValueKey('img-spread-1-L')), findsOneWidget);
    });

    testWidgets('슬라이드 · 한 쪽 보기는 예전 전환 그대로', (t) async {
      rs.update((s) => s
        ..pageEffect = PageTurnEffect.slide
        ..spreadMode = SpreadMode.always);
      await openImages(t, 5, foldInnerLandscape);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(leaf, findsNothing);
      await t.pumpAndSettle();
      expect(pagerPos(t), 1);
    });
  });
}
