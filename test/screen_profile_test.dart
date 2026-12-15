import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/novel/novel_book.dart';
import 'package:toonhub/novel/novel_reader_screen.dart';
import 'package:toonhub/novel/novel_settings.dart';
import 'package:toonhub/reader/library_store.dart';
import 'package:toonhub/reader/page_turn.dart';
import 'package:toonhub/reader/reader_settings.dart';
import 'package:toonhub/reader/screen_profile.dart';
import 'package:toonhub/reader/spread.dart';
import 'package:toonhub/screens/settings_screen.dart';
import 'package:toonhub/store.dart';
import 'package:toonhub/web/adblock_store.dart';

const foldCover = Size(1080, 2520); // ≈ 411 × 960 dp
const foldInner = Size(2184, 1968); // ≈ 832 × 750 dp
const dpr = 2.625;
const fold = DisplayFeature(
    bounds: Rect.fromLTWH(1092, 0, 0, 1968),
    type: DisplayFeatureType.fold,
    state: DisplayFeatureState.postureFlat);

void main() {
  final ns = NovelSettings.instance;
  final rs = ReaderSettings.instance;
  final sp = ScreenProfiles.instance;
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

  void screen(WidgetTester t, Size s, {bool unfolded = false}) {
    t.view.physicalSize = s;
    t.view.devicePixelRatio = dpr;
    t.view.displayFeatures = unfolded ? const [fold] : const [];
    t.view.padding = const FakeViewPadding(top: 63, bottom: 126);
    t.view.viewPadding = const FakeViewPadding(top: 63, bottom: 126);
  }

  Future<NovelReaderScreenState> openNovel(WidgetTester t) async {
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        home: NovelReaderScreen(
            book: NovelBook(path: '/t/prof-${n++}.txt', title: 'p', chapters: [
      NovelChapter('1화', [
        for (var i = 0; i < 200; i++)
          '$i번째 문단. 주인공은 천천히 길을 걸으며 오래된 기억을 떠올렸다. 바람이 불었다.'
      ]),
    ]))));
    await t.pump();
    await t.pump();
    return t.state(find.byType(NovelReaderScreen));
  }

  group('화면 구분', () {
    test('짧은 변 600dp 기준: 전면(접힘) · 펼친(대화면)', () {
      expect(profileForSize(const Size(411, 960)), ScreenProfile.compact);
      expect(profileForSize(const Size(390, 844)), ScreenProfile.compact);
      expect(profileForSize(const Size(832, 750)), ScreenProfile.large);
      expect(profileForSize(const Size(750, 832)), ScreenProfile.large);
      expect(profileForSize(const Size(1280, 800)), ScreenProfile.large);
    });

    test('보통 폰 · 태블릿은 화면별 설정이 꺼져 있고 예전처럼 하나의 설정', () {
      sp.observe(const Size(390, 844));
      expect(sp.perScreen, isFalse);
      ns.update((s) => s.pagesPerTurn = 2);
      sp.observe(const Size(390, 700)); // 같은 종류
      expect(ns.pagesPerTurn, 2);
    });

    test('두 화면을 모두 보면 폴더블로 알아채고 화면별 처음 값을 채움', () {
      ns.update((s) => s
        ..flow = NovelFlow.scroll
        ..pageEffect = PageTurnEffect.fade);
      sp.observe(const Size(411, 960));
      expect(sp.perScreen, isFalse);
      sp.observe(const Size(832, 750), const [fold]); // 펼침 (접힘선 있음)
      expect(sp.foldable, isTrue);
      expect(sp.perScreen, isTrue);
      final c = ns.valuesFor(ScreenProfile.compact);
      final l = ns.valuesFor(ScreenProfile.large);
      expect(c.pages, 1); // 전면: 1장씩
      expect(c.flow, NovelFlow.scroll); // 나머지는 지금 값 그대로
      expect(c.effect, PageTurnEffect.fade);
      expect(l.flow, NovelFlow.paged); // 펼친 화면: 2단 펼침 + 책장 넘기기
      expect(l.pages, 2);
      expect(l.effect, PageTurnEffect.flip);
      expect(rs.valuesFor(ScreenProfile.compact).spread, SpreadMode.off);
      expect(rs.valuesFor(ScreenProfile.large).effect, PageTurnEffect.flip);
    });

    test('접힘선 없이(태블릿 화면 분할 등) 두 크기를 보면 펼친 화면은 지금 값 그대로', () {
      ns.update((s) => s
        ..flow = NovelFlow.scroll
        ..pageEffect = PageTurnEffect.slide);
      sp.observe(const Size(1280, 800));
      sp.observe(const Size(400, 800));
      expect(sp.perScreen, isTrue);
      expect(ns.valuesFor(ScreenProfile.large).flow, NovelFlow.scroll);
      expect(ns.valuesFor(ScreenProfile.large).effect, PageTurnEffect.slide);
      expect(ns.valuesFor(ScreenProfile.compact).pages, 1);
    });

    test('접힘선 정보가 없어도 폴드 안쪽처럼 거의 정사각형인 큰 화면이면 폴더블 처음 값', () {
      sp.observe(const Size(411, 960));
      sp.observe(const Size(832, 750)); // 접힘선 없음, 비율 1.11
      expect(sp.perScreen, isTrue);
      expect(ns.valuesFor(ScreenProfile.large).effect, PageTurnEffect.flip);
      expect(ns.valuesFor(ScreenProfile.large).pages, 2);
    });

    test('화면별 값은 서로 덮어쓰지 않고, 저장 · 다시 읽기도 따로', () async {
      sp.setPerScreen(true);
      sp.observe(const Size(411, 960));
      ns.update((s) => s
        ..pageEffect = PageTurnEffect.none
        ..pagesPerTurn = 1);
      sp.observe(const Size(832, 750));
      ns.update((s) => s
        ..pageEffect = PageTurnEffect.flip
        ..pagesPerTurn = 2);
      sp.observe(const Size(411, 960));
      expect(ns.pageEffect, PageTurnEffect.none); // 전면 값 그대로
      expect(ns.pagesPerTurn, 1);
      await ns.load(); // 앱 다시 시작
      sp.observe(const Size(832, 750));
      expect(ns.pageEffect, PageTurnEffect.flip);
      expect(ns.pagesPerTurn, 2);
      sp.observe(const Size(411, 960));
      expect(ns.pageEffect, PageTurnEffect.none);
      // 예전 키는 지워지거나 바뀌지 않음 (화면별 끄면 예전 값)
      sp.setPerScreen(false);
      expect(ns.pageEffect, PageTurnEffect.slide);
    });
  });

  group('소설 리더에서 접고 펴기', () {
    testWidgets('전면은 1장씩, 펼치면 2단 펼침 + 책장 넘기기, 다시 접으면 1장씩', (t) async {
      screen(t, foldCover);
      final st = await openNovel(t);
      // 펼치기 (접힘선이 보이며 폴더블로 인식)
      screen(t, foldInner, unfolded: true);
      await t.pumpAndSettle();
      expect(sp.perScreen, isTrue);
      expect(st.spread, isTrue);
      expect(ns.pageEffect, PageTurnEffect.flip);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pump();
      await t.pump(const Duration(milliseconds: 90));
      expect(find.byKey(const Key('book-leaf')), findsOneWidget);
      await t.pumpAndSettle();
      expect(st.page, 2);
      // 접기: 전면은 처음 값대로 세로 스크롤(지금 값) · 1장씩
      screen(t, foldCover);
      await t.pumpAndSettle();
      expect(st.spread, isFalse);
      expect(ns.pagesPerTurn, 1);
      expect(t.takeException(), isNull);
    });

    testWidgets('전면에서 좌우 페이지를 쓰면 1장씩 넘기고, 펼친 화면 설정은 그대로', (t) async {
      // 한 번 접고 펴 본 폴더블 (화면별 처음 값이 채워진 상태)
      sp.observe(const Size(832, 750), const [fold]);
      sp.observe(const Size(411, 960));
      screen(t, foldCover);
      final st = await openNovel(t);
      ns.update((s) => s
        ..flow = NovelFlow.paged
        ..pageEffect = PageTurnEffect.slide);
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await t.pumpAndSettle();
      expect(st.page, 1); // 1장씩
      // 펼친 화면 값은 전면 변경에 덮어써지지 않음
      expect(ns.valuesFor(ScreenProfile.large).flow, NovelFlow.paged);
      expect(ns.valuesFor(ScreenProfile.large).effect, PageTurnEffect.flip);
      expect(ns.valuesFor(ScreenProfile.large).pages, 2);
      screen(t, foldInner, unfolded: true);
      await t.pumpAndSettle();
      expect(st.spread, isTrue);
      expect(ns.pageEffect, PageTurnEffect.flip);
      expect(st.page.isEven, isTrue); // 펼침 첫 쪽으로 맞춤
    });

    testWidgets('보기 설정 시트에 지금 화면에만 적용된다고 보여 줌', (t) async {
      sp.setPerScreen(true);
      screen(t, foldInner, unfolded: true);
      final st = await openNovel(t);
      st.showSettings();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('novel-profile-label')), findsOneWidget);
      expect(find.textContaining('펼친 화면 (대화면)에만 적용돼요'), findsOneWidget);
    });

    testWidgets('접고 펴도 화면 높이 자동 맞춤: 마지막 줄이 내비게이션 바 위', (t) async {
      sp.observe(const Size(832, 750), const [fold]);
      sp.observe(const Size(411, 960));
      screen(t, foldCover);
      final st = await openNovel(t);
      ns.update((s) => s.flow = NovelFlow.paged); // 전면도 좌우 페이지
      for (final (size, unfolded) in [
        (foldInner, true),
        (foldCover, false),
        (foldInner, true),
      ]) {
        screen(t, size, unfolded: unfolded);
        await t.pumpAndSettle();
        var low = 0.0;
        for (final e in find.byType(RichText).evaluate()) {
          if (!(e.widget as RichText).text.toPlainText().contains('문단'))
            continue;
          final box = e.renderObject as RenderBox;
          final r = box.localToGlobal(Offset.zero) & box.size;
          if (r.left < 0 || r.left > size.width / dpr) continue;
          if (r.bottom > low) low = r.bottom;
        }
        expect(low, lessThanOrEqualTo((size.height - 126) / dpr),
            reason: '$size 쪽 ${st.page}');
      }
    });
  });

  group('설정 화면', () {
    late AppStore store;
    setUp(() async {
      store = AppStore();
      await store.load();
      await LibraryStore.instance.load();
      await AdBlockStore.instance.load();
    });

    testWidgets('폴더블 화면별 설정: 켜기 · 고칠 화면 고르기 · 그 화면에만 저장', (t) async {
      t.view.physicalSize = const Size(411, 960);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
      await t.pump();
      await t.enterText(find.byKey(const Key('settings-search')), '폴더블');
      await t.pumpAndSettle();
      final sw = find.byKey(const Key('settings-per-screen')).first;
      expect(t.widget<SwitchListTile>(sw).value, isFalse);
      await t.tap(sw);
      await t.pumpAndSettle();
      expect(sp.perScreen, isTrue);
      // 펼친 화면 값을 고르고 바꿈
      await t.tap(find.text(ScreenProfile.large.label).first);
      await t.pumpAndSettle();
      expect(sp.active, ScreenProfile.large);
      await t.enterText(find.byKey(const Key('settings-search')), '2장');
      await t.pumpAndSettle();
      final two = find
          .descendant(
              of: find.byKey(const Key('novel-pages-per-turn')),
              matching: find.text('2장'))
          .first;
      await t.ensureVisible(two);
      await t.tap(two);
      await t.pump();
      expect(ns.valuesFor(ScreenProfile.large).pages, 2);
      expect(ns.valuesFor(ScreenProfile.compact).pages, 1); // 전면은 그대로
    });
  });

  test('만화 2쪽 보기 \'가로일 때\': 폴드 안쪽(거의 정사각형) · 힌지도 펼침', () {
    expect(useSpread(SpreadMode.landscape, width: 750, height: 832), isTrue);
    expect(useSpread(SpreadMode.landscape, width: 800, height: 1280), isFalse);
    expect(useSpread(SpreadMode.landscape, width: 411, height: 960), isFalse);
    expect(
        useSpread(SpreadMode.landscape,
            width: 650, height: 900, verticalHinge: true),
        isTrue);
  });
}
