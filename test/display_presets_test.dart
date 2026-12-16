import 'dart:convert';
import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/novel/novel_settings.dart';
import 'package:toonhub/reader/display_presets.dart';
import 'package:toonhub/reader/library_store.dart';
import 'package:toonhub/reader/reader_settings.dart';
import 'package:toonhub/screens/display_presets_screen.dart';
import 'package:toonhub/screens/settings_screen.dart';
import 'package:toonhub/store.dart';
import 'package:toonhub/web/adblock_store.dart';

const fold = DisplayFeature(
    bounds: Rect.fromLTWH(416, 0, 0, 750),
    type: DisplayFeatureType.fold,
    state: DisplayFeatureState.postureFlat);

/// 실제 기기 크기 (논리 dp)
const phone = Size(412, 915); // 일반 폰 세로
const foldCover = Size(1080 / 2.625, 2520 / 2.625); // 폴드 커버 411x960
const foldInner = Size(2184 / 2.625, 1968 / 2.625); // 폴드 펼침 832x750
const tabletP = Size(800, 1280);
const tabletL = Size(1280, 800);

void main() {
  final dp = DisplayPresets.instance;
  final ns = NovelSettings.instance;

  Future<void> boot([Map<String, Object> prefs = const {}]) async {
    SharedPreferences.setMockInitialValues(prefs);
    await ns.load();
    await dp.load();
  }

  group('화면 프로필 판별', () {
    test('폰 · 폴드 커버 · 펼침 · 태블릿 세로/가로', () {
      expect(classifyDisplay(phone), DisplayProfile.cover);
      expect(classifyDisplay(foldCover), DisplayProfile.cover);
      expect(classifyDisplay(const Size(360, 780)), DisplayProfile.cover);
      expect(classifyDisplay(phone.flipped), DisplayProfile.phoneLandscape);
      expect(classifyDisplay(foldCover.flipped), DisplayProfile.phoneLandscape);
      expect(classifyDisplay(foldInner), DisplayProfile.unfolded);
      expect(classifyDisplay(foldInner.flipped), DisplayProfile.unfolded);
      expect(classifyDisplay(tabletP), DisplayProfile.tabletPortrait);
      expect(classifyDisplay(tabletL), DisplayProfile.tabletLandscape);
      // 정사각에 가까운 중형 와이드 화면
      expect(classifyDisplay(const Size(900, 760)), DisplayProfile.unfolded);
      // 접힘선이 보이면 펼친 화면 (비율이 길어도)
      expect(classifyDisplay(const Size(1100, 700), const [fold]),
          DisplayProfile.unfolded);
      // 접힘선이 있어도 너무 좁으면(분할 화면 등) 폰 기준
      expect(classifyDisplay(const Size(400, 300), const [fold]),
          DisplayProfile.phoneLandscape);
      expect(classifyDisplay(Size.zero), DisplayProfile.cover);
    });
  });

  group('기본 프리셋', () {
    test('모든 화면에 있고 범위 안, 커버는 컴팩트 · 큰 화면은 넉넉', () {
      for (final p in DisplayProfile.values) {
        final d = defaultTypographyPresets[p]!;
        expect(d, d.clamped(), reason: '$p 범위 안');
        expect(d.autoApply, isTrue);
      }
      final cover = defaultTypographyPresets[DisplayProfile.cover]!;
      for (final big in [
        DisplayProfile.unfolded,
        DisplayProfile.tabletPortrait,
        DisplayProfile.tabletLandscape,
      ]) {
        final b = defaultTypographyPresets[big]!;
        expect(b.fontSize, greaterThan(cover.fontSize), reason: '$big');
        expect(b.horizontalMargin, greaterThan(cover.horizontalMargin));
        expect(b.verticalMargin, greaterThan(cover.verticalMargin));
        expect(b.lineHeight, greaterThanOrEqualTo(cover.lineHeight));
      }
      // 폰 가로: 높이가 낮으니 위아래는 커버보다 촘촘
      expect(
          defaultTypographyPresets[DisplayProfile.phoneLandscape]!
              .verticalMargin,
          lessThan(cover.verticalMargin));
      // 커버 좁은 폭에서도 한 줄에 글자가 충분히 (약 18자 이상)
      final textWidth = foldCover.width - cover.horizontalMargin * 2;
      expect(textWidth / cover.fontSize, greaterThan(18));
    });

    test('JSON: 왕복 · 범위 맞춤 · 빠진 값은 기본 · 배율(fontScale)만 있어도', () {
      const d = TypographyPreset(
          fontSize: 17,
          lineHeight: 1.65,
          horizontalMargin: 16,
          verticalMargin: 16);
      final p = d.copyWith(fontSize: 22, autoApply: false);
      expect(TypographyPreset.fromJson(p.toJson(), d), p);
      expect(p.toJson()['fontScale'], closeTo(22 / 18, 0.001));
      final wild = TypographyPreset.fromJson(
          {'fontSize': 99, 'lineHeight': 0.5, 'horizontalMargin': -3}, d);
      expect(wild.fontSize, 32);
      expect(wild.lineHeight, 1.2);
      expect(wild.horizontalMargin, 8);
      expect(wild.verticalMargin, 16); // 빠짐 → 기본
      expect(TypographyPreset.fromJson({'fontScale': 1.5}, d).fontSize, 27);
      expect(TypographyPreset.fromJson('x', d), d);
    });
  });

  group('저장 · 불러오기', () {
    setUp(() => boot());

    test('화면별로 따로 저장되고 다시 불러와도 그대로', () async {
      dp.update(DisplayProfile.cover, (p) => p.copyWith(fontSize: 15));
      dp.update(DisplayProfile.tabletLandscape,
          (p) => p.copyWith(horizontalMargin: 64, autoApply: false));
      await dp.load();
      expect(dp.presetFor(DisplayProfile.cover).fontSize, 15);
      expect(dp.presetFor(DisplayProfile.tabletLandscape).horizontalMargin, 64);
      expect(dp.presetFor(DisplayProfile.tabletLandscape).autoApply, isFalse);
      expect(dp.presetFor(DisplayProfile.unfolded),
          defaultTypographyPresets[DisplayProfile.unfolded]);
      expect(dp.isCustomized(DisplayProfile.cover), isTrue);
      dp.reset(DisplayProfile.cover);
      expect(dp.presetFor(DisplayProfile.cover),
          defaultTypographyPresets[DisplayProfile.cover]);
      expect(dp.isCustomized(DisplayProfile.cover), isFalse);
    });

    test('백업 내보내기 · 가져오기에 함께', () async {
      dp.update(DisplayProfile.unfolded, (p) => p.copyWith(fontSize: 23));
      await ReaderSettings.instance.load();
      await LibraryStore.instance.load();
      final json =
          LibraryStore.instance.exportJson(displayPresets: dp.toJson());
      final data = jsonDecode(json) as Map;
      expect(data['displayPresets']['unfolded']['fontSize'], 23);
      expect(data['displayPresets'].keys,
          containsAll(['cover', 'tabletPortrait']));
      // 새 기기에서 복원
      await boot();
      await ReaderSettings.instance.load();
      await LibraryStore.instance.load();
      expect(dp.presetFor(DisplayProfile.unfolded).fontSize, 19);
      LibraryStore.instance.importJson(json, onDisplayPresets: dp.importJson);
      expect(dp.presetFor(DisplayProfile.unfolded).fontSize, 23);
      await dp.load();
      expect(dp.presetFor(DisplayProfile.unfolded).fontSize, 23);
      // 프리셋이 없는 예전 백업도 그대로 가져옴
      expect(
          () => LibraryStore.instance.importJson(
              LibraryStore.instance.exportJson(),
              onDisplayPresets: dp.importJson),
          returnsNormally);
    });
  });

  group('화면 전환 (디바운스 · 자동 적용 · 자동 저장)', () {
    setUp(() => boot());

    Future<void> host(WidgetTester t, Size size,
        {List<DisplayFeature> features = const []}) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      t.view.displayFeatures = features;
      addTearDown(t.view.reset);
      await t.pumpWidget(
          const MaterialApp(home: DisplayProfileObserver(child: SizedBox())));
    }

    /// 크기를 바꾸고 그 프레임을 그려요 (이때 새 화면을 알아채고 디바운스 시작)
    Future<void> resize(WidgetTester t, Size size,
        {List<DisplayFeature> features = const []}) async {
      t.view.physicalSize = size;
      t.view.displayFeatures = features;
      await t.pump();
    }

    testWidgets('처음 화면은 바로, 접고 펴면 잠깐 뒤 그 화면 프리셋 적용', (t) async {
      await host(t, foldCover);
      await t.pump();
      expect(dp.active, DisplayProfile.cover);
      expect(ns.fontSize, 17);
      expect(ns.sidePadding, 16);
      expect(ns.verticalPadding, 16);
      expect(ns.lineHeight, 1.65);

      await resize(t, foldInner, features: const [fold]);
      await t.pump();
      expect(dp.active, DisplayProfile.cover); // 아직 (디바운스)
      await t.pump(const Duration(milliseconds: 300));
      expect(dp.active, DisplayProfile.unfolded);
      expect(ns.fontSize, 19);
      expect(ns.sidePadding, 32);

      await resize(t, tabletL);
      await t.pump(const Duration(milliseconds: 300));
      expect(dp.active, DisplayProfile.tabletLandscape);
      expect(ns.sidePadding, 56);
    });

    testWidgets('회전 중 여러 번 바뀌어도 마지막 상태만 · 원래대로 돌아오면 그대로', (t) async {
      await host(t, phone);
      await t.pump();
      final applied = <double>[];
      void rec() => applied.add(ns.fontSize);
      ns.addListener(rec);
      addTearDown(() => ns.removeListener(rec));
      await resize(t, phone.flipped);
      await t.pump(const Duration(milliseconds: 100));
      await resize(t, tabletP);
      await t.pump(const Duration(milliseconds: 100));
      await resize(t, tabletL);
      await t.pump(const Duration(milliseconds: 300));
      expect(dp.active, DisplayProfile.tabletLandscape);
      expect(applied, [20]); // 중간 상태는 적용하지 않음
      // 잠깐 돌렸다가 바로 원래대로 → 아무것도 안 바뀜
      applied.clear();
      await resize(t, tabletP);
      await t.pump(const Duration(milliseconds: 100));
      await resize(t, tabletL);
      await t.pump(const Duration(milliseconds: 400));
      expect(dp.active, DisplayProfile.tabletLandscape);
      expect(applied, isEmpty);
    });

    testWidgets('리더에서 바꾼 글자 · 여백은 그 화면에 저장 → 돌아오면 그대로', (t) async {
      await host(t, foldCover);
      await t.pump();
      ns.update((s) => s
        ..fontSize = 21
        ..sidePadding = 10);
      expect(dp.presetFor(DisplayProfile.cover).fontSize, 21);
      expect(dp.presetFor(DisplayProfile.cover).horizontalMargin, 10);
      // 다른 화면은 영향 없음
      await resize(t, foldInner, features: const [fold]);
      await t.pump(const Duration(milliseconds: 300));
      expect(ns.fontSize, 19);
      ns.update((s) => s.fontSize = 24);
      expect(dp.presetFor(DisplayProfile.unfolded).fontSize, 24);
      // 다시 접으면 커버 값
      await resize(t, foldCover);
      await t.pump(const Duration(milliseconds: 300));
      expect(ns.fontSize, 21);
      expect(ns.sidePadding, 10);
      // 앱을 다시 켜도 (저장됨)
      await dp.load();
      expect(dp.presetFor(DisplayProfile.unfolded).fontSize, 24);
      expect(dp.presetFor(DisplayProfile.cover).fontSize, 21);
    });

    testWidgets('자동 적용을 끈 화면은 공통 설정 그대로 · 저장도 안 함', (t) async {
      dp.update(
          DisplayProfile.tabletPortrait, (p) => p.copyWith(autoApply: false));
      await host(t, foldCover);
      await t.pump();
      expect(ns.fontSize, 17);
      await resize(t, tabletP);
      await t.pump(const Duration(milliseconds: 300));
      expect(dp.active, DisplayProfile.tabletPortrait);
      expect(ns.fontSize, 17); // 그대로
      ns.update((s) => s.fontSize = 26);
      expect(dp.presetFor(DisplayProfile.tabletPortrait).fontSize, 20);
    });

    testWidgets('지금 화면 프리셋을 설정에서 바꾸면 바로 반영', (t) async {
      await host(t, tabletP);
      await t.pump();
      dp.update(DisplayProfile.tabletPortrait, (p) => p.copyWith(fontSize: 28));
      expect(ns.fontSize, 28);
      dp.update(DisplayProfile.cover, (p) => p.copyWith(fontSize: 14));
      expect(ns.fontSize, 28); // 다른 화면은 지금 반영 안 함
    });

    testWidgets('업데이트 전 쓰던 글자 · 여백은 처음 본 화면에 이어받기', (t) async {
      await boot({
        'novel.fontSize': 23.0,
        'novel.sidePadding': 30.0,
        'novel.lineHeight': 2.0,
        'novel.verticalPadding': 40.0,
      });
      await host(t, phone);
      await t.pump();
      expect(dp.active, DisplayProfile.cover);
      expect(ns.fontSize, 23); // 덮어쓰지 않음
      expect(dp.presetFor(DisplayProfile.cover).fontSize, 23);
      expect(dp.presetFor(DisplayProfile.cover).horizontalMargin, 30);
      // 다른 화면은 기본 프리셋
      await resize(t, tabletL);
      await t.pump(const Duration(milliseconds: 300));
      expect(ns.fontSize, 20);
    });
  });

  group('설정 화면', () {
    late AppStore store;
    setUp(() async {
      await boot();
      store = AppStore();
      await store.load();
      await ReaderSettings.instance.load();
      await LibraryStore.instance.load();
      await AdBlockStore.instance.load();
    });

    testWidgets('소설 리더 묶음: 지금 화면 표시 → 프리셋 화면에서 조절 · 초기화', (t) async {
      t.view.physicalSize = tabletP;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
          builder: (c, child) => DisplayProfileObserver(child: child!),
          home: SettingsScreen(store: store)));
      await t.pump();
      // 설정 검색으로 찾기 (소설 리더 묶음 안)
      await t.enterText(find.byKey(const Key('settings-search')), '화면별 글자');
      await t.pumpAndSettle();
      final tile = find.byKey(const Key('settings-display-presets'));
      await t.ensureVisible(tile);
      expect(find.textContaining('지금 화면: 태블릿 세로'), findsOneWidget);
      expect(find.textContaining('20pt'), findsWidgets);
      await t.tap(tile);
      await t.pumpAndSettle();
      expect(find.byType(DisplayPresetsScreen), findsOneWidget);
      // 지금 화면이 맨 위 + 표시
      expect(find.byKey(const Key('display-current-tabletPortrait')),
          findsOneWidget);
      final cards = find.byType(Card).evaluate().toList();
      expect((cards.first.widget.key as ValueKey).value,
          'display-preset-tabletPortrait');
      // 글자 크기 슬라이더 → 저장 + 지금 화면이라 리더에 바로
      final slider = find.byKey(const Key('display-font-tabletPortrait'));
      await t.drag(slider, const Offset(200, 0));
      await t.pumpAndSettle();
      final f = dp.presetFor(DisplayProfile.tabletPortrait).fontSize;
      expect(f, greaterThan(20));
      expect(ns.fontSize, f);
      // 초기화
      await t.tap(find.byKey(const Key('display-reset-tabletPortrait')));
      await t.pumpAndSettle();
      expect(dp.presetFor(DisplayProfile.tabletPortrait).fontSize, 20);
      expect(ns.fontSize, 20);
      // 다른 화면 자동 적용 끄기
      final sw = find.byKey(const Key('display-auto-cover'));
      await t.scrollUntilVisible(sw, 300);
      await t.tap(sw);
      await t.pumpAndSettle();
      expect(dp.presetFor(DisplayProfile.cover).autoApply, isFalse);
      expect(t.takeException(), isNull);
    });

    testWidgets('좁은 커버 화면에서도 넘침 없이', (t) async {
      t.view.physicalSize = const Size(360, 740);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(const MaterialApp(home: DisplayPresetsScreen()));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('커버 · 폰 세로'), findsOneWidget);
    });
  });
}
