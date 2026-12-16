import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/novel/novel_book.dart';
import 'package:toonhub/novel/novel_reader_screen.dart';
import 'package:toonhub/novel/novel_settings.dart';
import 'package:toonhub/reader/display_presets.dart';
import 'package:toonhub/reader/gap_compress.dart';
import 'package:toonhub/reader/local_book.dart';
import 'package:toonhub/reader/reader_screen.dart';
import 'package:toonhub/reader/reader_settings.dart';
import 'package:toonhub/reader/spread.dart';
import 'package:toonhub/reader/volume_keys.dart';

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

/// width × height RGBA: [rows] 범위는 무늬(내용), 나머지는 흰색
Uint8List rgba(int w, int h, List<(int, int)> content) {
  final b = Uint8List(w * h * 4)..fillRange(0, w * h * 4, 255);
  for (final (a, z) in content) {
    for (var y = a; y < z; y++) {
      for (var x = 0; x < w; x++) {
        final o = (y * w + x) * 4;
        final v = (x * 37 + y * 11) % 200; // 줄마다 섞인 색
        b[o] = v;
        b[o + 1] = 255 - v;
        b[o + 2] = v ~/ 2;
      }
    }
  }
  return b;
}

/// 실제 PNG (위아래 내용, 가운데 긴 흰 여백)
Future<Uint8List> pngWithGap(int w, int h, List<(int, int)> content) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      Paint()..color = const Color(0xFFFFFFFF));
  for (final (a, z) in content) {
    for (var y = a; y < z; y += 4) {
      c.drawRect(Rect.fromLTWH(0, y.toDouble(), w.toDouble(), 2),
          Paint()..color = const Color(0xFF203040));
      c.drawRect(Rect.fromLTWH(0, y + 2.0, w / 2, 2),
          Paint()..color = const Color(0xFFE04020));
    }
  }
  final img = await rec.endRecording().toImage(w, h);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ReaderSettings.instance.load();
    await NovelSettings.instance.load();
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['toggle', 'isEnabled']) {
      m.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.$name',
        (_) async => const StandardMessageCodec()
            .encodeMessage(<Object?>[name == 'isEnabled' ? false : null]),
      );
    }
    GapTrimmedPage.debugClear();
  });

  group('웹툰 여백 압축 — 계산', () {
    test('안쪽 긴 여백은 최대 길이만 남기고 가운데를 잘라요', () {
      // 폭 20, 내용 0~40 · 빈 40~140(100줄) · 내용 140~180
      final l = computeGapLayout(rgba(20, 180, [(0, 40), (140, 180)]), 20, 180,
          maxBlank: 0.5); // 10줄 남김
      expect(l.aspect, 9);
      expect(l.keep.length, 2);
      final keptRows = l.keptFraction * 180;
      expect(keptRows, closeTo(40 + 10 + 40, 0.01));
      // 내용 줄은 하나도 잘리지 않음
      expect(l.keep.first.$1, 0);
      expect(l.keep.first.$2 * 180, greaterThanOrEqualTo(40));
      expect(l.keep.last.$1 * 180, lessThanOrEqualTo(140));
      expect(l.keep.last.$2, 1);
    });

    test('쪽 위 · 아래 끝 여백은 절반만 (이어지는 쪽과 합쳐 한 번 분량)', () {
      final l = computeGapLayout(rgba(20, 200, [(60, 140)]), 20, 200,
          maxBlank: 0.5); // 10줄
      expect(l.keep.length, 1);
      expect(l.keep.single.$1 * 200, closeTo(60 - 5, 0.01));
      expect(l.keep.single.$2 * 200, closeTo(140 + 5, 0.01));
    });

    test('짧은 여백 · 끔 · 통째로 빈 쪽', () {
      final short = computeGapLayout(
          rgba(50, 100, [(0, 45), (50, 100)]), 50, 100,
          maxBlank: 0.1);
      expect(short.trimmed, isFalse); // 5줄 < 최소 길이 · 허용치
      final off =
          computeGapLayout(rgba(20, 200, [(0, 10)]), 20, 200, maxBlank: 0);
      expect(off.trimmed, isFalse);
      final blank = computeGapLayout(rgba(20, 400, []), 20, 400, maxBlank: 0.5);
      expect(blank.keptFraction * 400, closeTo(10, 0.01));
    });

    test('위치 보정: 위쪽에서 잘려 나간 양', () {
      const l = GapLayout(2, [(0, 0.2), (0.6, 1)]); // 0.2~0.6 잘림
      expect(l.removedAbove(0.1), 0);
      expect(l.removedAbove(0.4), closeTo(0.2, 1e-9));
      expect(l.removedAbove(0.7), closeTo(0.4, 1e-9));
      expect(l.removedAbove(1), closeTo(0.4, 1e-9));
    });

    test('설정 저장 · 기본 끔', () async {
      expect(ReaderSettings.instance.gapCompress, GapCompress.off);
      ReaderSettings.instance.update((s) => s.gapCompress = GapCompress.strong);
      await ReaderSettings.instance.load();
      expect(ReaderSettings.instance.gapCompress, GapCompress.strong);
      expect(GapCompress.parse('???'), GapCompress.off);
    });
  });

  group('웹툰 여백 압축 — 화면', () {
    testWidgets('실제 그림을 작게 디코드해 분석 → 줄어든 높이로', (t) async {
      final bytes = await t
          .runAsync(() => pngWithGap(200, 2000, [(0, 300), (1700, 2000)]));
      final l = await t.runAsync(() => analyzeGap(bytes!, GapCompress.strong));
      expect(l, isNotNull);
      expect(l!.aspect, 10);
      // 1400px 여백 → 폭의 10%(20px)만 남김: 남는 높이 ≈ 300+20+300 (작게 분석해 몇 줄 오차)
      expect(l.keptFraction * 2000, inInclusiveRange(600, 680));
      expect(
          await t.runAsync(() => analyzeGap(bytes!, GapCompress.off)), isNull);
    });

    testWidgets('분석 결과대로 조각을 이어 붙여 높이가 줄어요', (t) async {
      t.view.physicalSize = const Size(400, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      GapTrimmedPage.debugSeed(
          'b#0#strong', const GapLayout(5, [(0, 0.2), (0.8, 1)]));
      await t.pumpWidget(MaterialApp(
        home: ListView(children: [
          GapTrimmedPage(
            page: BookPage.memory(_png),
            mode: GapCompress.strong,
            cacheKey: 'b#0',
            fallback: (_) => const SizedBox(height: 2000, key: Key('full')),
          ),
          const SizedBox(height: 10, key: Key('after')),
        ]),
      ));
      await t.pump();
      expect(find.byKey(const ValueKey('gap-trimmed')), findsOneWidget);
      expect(find.byKey(const Key('full')), findsNothing);
      // 폭 400 × 비율 5 = 2000 → 40%만 남아 800
      expect(t.getRect(find.byKey(const ValueKey('gap-trimmed'))).height,
          closeTo(800, 0.01));
    });

    testWidgets('분석이 끝나 줄어들 때 보던 위치가 튀지 않게 스크롤 보정', (t) async {
      t.view.physicalSize = const Size(200, 400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final bytes = (await t
          .runAsync(() => pngWithGap(200, 2000, [(0, 300), (1700, 2000)])))!;
      final ctl = ScrollController();
      await t.pumpWidget(MaterialApp(
        home: ListView(controller: ctl, children: [
          GapTrimmedPage(
            page: BookPage.memory(bytes),
            mode: GapCompress.strong,
            cacheKey: 'scroll',
            fallback: (_) => SizedBox(
                height: 2000, child: Image.memory(bytes, fit: BoxFit.fitWidth)),
          ),
          const SizedBox(height: 600),
        ]),
      ));
      // 아래쪽 내용(1700~)을 보는 중
      ctl.jumpTo(1750);
      await t.pump();
      for (var i = 0; i < 40; i++) {
        await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await t.pump();
        if (find.byKey(const ValueKey('gap-trimmed')).evaluate().isNotEmpty)
          break;
      }
      await t.pump();
      expect(find.byKey(const ValueKey('gap-trimmed')), findsOneWidget);
      // 1400px 여백 중 약 1380px가 사라졌으니 위치도 그만큼 당겨져 같은 그림을 봐요
      final l = await t.runAsync(() => analyzeGap(bytes, GapCompress.strong));
      final removed = l!.removedAbove(1750 / 2000) * 2000;
      expect(ctl.offset, closeTo(1750 - removed, 1));
      expect(ctl.offset, lessThan(500));
    });
  });

  group('2쪽 보기 한 쪽 밀기', () {
    test('작품별로 저장 · 표지 혼자와 겹쳐 계산', () {
      final s = ReaderSettings.instance;
      expect(s.coverAloneFor('/a'), isTrue);
      s.toggleSpreadShift('/a');
      expect(s.spreadShift('/a'), isTrue);
      expect(s.coverAloneFor('/a'), isFalse);
      expect(s.coverAloneFor('/b'), isTrue); // 다른 작품은 그대로
      expect(buildSpreads(5, coverAlone: s.coverAloneFor('/a')), [
        [0, 1],
        [2, 3],
        [4]
      ]);
      s.update((s) => s.coverAlone = false);
      expect(s.coverAloneFor('/a'), isTrue);
      s.toggleSpreadShift('/a');
      expect(s.spreadShift('/a'), isFalse);
    });

    testWidgets('뷰어에서 한 번 누르면 짝이 바로 맞고, 다시 열어도 이어져요', (t) async {
      ReaderSettings.instance.update((s) => s.spreadMode = SpreadMode.always);
      final book = LocalBook('/t/scan.cbz', '스캔본',
          [for (var i = 0; i < 6; i++) BookPage.memory(_png)]);
      Future<void> open() async {
        await t.pumpWidget(const SizedBox());
        await t.pumpWidget(MaterialApp(home: ReaderScreen(book: book)));
        await t.pump();
        await t.pump();
      }

      await open();
      expect(find.textContaining('1 / 6쪽'), findsOneWidget); // 표지 혼자
      await t.tap(find.text('한 쪽 밀기'));
      await t.pumpAndSettle();
      expect(find.textContaining('1-2 / 6쪽'), findsOneWidget);
      expect(find.text('짝 밀림'), findsOneWidget);
      await open();
      expect(find.textContaining('1-2 / 6쪽'), findsOneWidget);
      // 키보드 O 로 되돌리기
      await t.sendKeyEvent(LogicalKeyboardKey.keyO);
      await t.pumpAndSettle();
      expect(find.textContaining('1 / 6쪽'), findsOneWidget);
    });
  });

  group('볼륨 키', () {
    test('프리셋 · 저장 · 기본은 기기 음량', () async {
      final s = ReaderSettings.instance;
      expect(s.volumeKeysOn, isFalse);
      expect(VolumeKeyPreset.of(s.volumeUp, s.volumeDown), VolumeKeyPreset.off);
      s.update((s) {
        s.volumeUp = VolumeKeyAction.nextChapter;
        s.volumeDown = VolumeKeyAction.prevPage;
      });
      await s.load();
      expect(s.volumeUp, VolumeKeyAction.nextChapter);
      expect(s.volumeDown, VolumeKeyAction.prevPage);
      expect(VolumeKeyPreset.of(s.volumeUp, s.volumeDown), isNull); // 직접 고름
      expect(VolumeKeyAction.parse('x', VolumeKeyAction.system),
          VolumeKeyAction.system);
    });

    testWidgets('이미지 뷰어: 켜면 쪽 넘기고 음량은 그대로(처리함), 끄면 기기로 넘김', (t) async {
      ReaderSettings.instance.update((s) => s.spreadMode = SpreadMode.off);
      final book = LocalBook('/t/v.cbz', '볼륨',
          [for (var i = 0; i < 4; i++) BookPage.memory(_png)]);
      await t.pumpWidget(MaterialApp(home: ReaderScreen(book: book)));
      await t.pump();
      expect(find.textContaining('1 / 4쪽'), findsOneWidget);
      // 꺼져 있으면 앱이 받지 않음 → 기기 음량
      expect(await t.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown), isFalse);
      await t.pumpAndSettle();
      expect(find.textContaining('1 / 4쪽'), findsOneWidget);
      // 켜기 (위 = 이전, 아래 = 다음)
      ReaderSettings.instance.update((s) {
        s.volumeUp = VolumeKeyPreset.pages.up;
        s.volumeDown = VolumeKeyPreset.pages.down;
      });
      await t.pump();
      expect(await t.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown), isTrue);
      await t.pumpAndSettle();
      expect(find.textContaining('2 / 4쪽'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown);
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
      await t.pumpAndSettle();
      expect(find.textContaining('2 / 4쪽'), findsOneWidget);
      // 반대로 매핑
      ReaderSettings.instance.update((s) {
        s.volumeUp = VolumeKeyPreset.pagesReversed.up;
        s.volumeDown = VolumeKeyPreset.pagesReversed.down;
      });
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
      await t.pumpAndSettle();
      expect(find.textContaining('3 / 4쪽'), findsOneWidget);
      // 한쪽만 기기 음량
      ReaderSettings.instance
          .update((s) => s.volumeUp = VolumeKeyAction.system);
      await t.pump();
      expect(await t.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp), isFalse);
    });

    testWidgets('소설 리더: 다음 화 · 이전 화', (t) async {
      ReaderSettings.instance.update((s) {
        s.volumeUp = VolumeKeyAction.prevChapter;
        s.volumeDown = VolumeKeyAction.nextChapter;
      });
      final st = GlobalKey<NovelReaderScreenState>();
      await t.pumpWidget(MaterialApp(
          home: NovelReaderScreen(
              key: st,
              book: NovelBook(path: '/t/vol.txt', title: '볼륨', chapters: [
                NovelChapter('1화', ['첫 화 본문']),
                NovelChapter('2화', ['둘째 화 본문']),
                NovelChapter('3화', ['셋째 화 본문']),
              ]))));
      await t.pump();
      await t.pump();
      expect(st.currentState!.chapter, 0);
      expect(await t.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown), isTrue);
      await t.pumpAndSettle();
      expect(st.currentState!.chapter, 1);
      await t.sendKeyEvent(LogicalKeyboardKey.audioVolumeDown);
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.audioVolumeUp);
      await t.pumpAndSettle();
      expect(st.currentState!.chapter, 1);
    });
  });

  group('화면별 밝기 · 색온도 프리셋', () {
    final dp = DisplayPresets.instance;
    setUp(() => dp.load());

    test('예전 displayPresets JSON(필터 없음)도 그대로 읽고, 새 값은 왕복', () {
      const d = TypographyPreset(
          fontSize: 17,
          lineHeight: 1.65,
          horizontalMargin: 16,
          verticalMargin: 16);
      final old = TypographyPreset.fromJson({
        'fontSize': 20,
        'lineHeight': 1.8,
        'horizontalMargin': 30,
        'verticalMargin': 20,
        'autoApply': true
      }, d);
      expect(old.filters, isFalse);
      expect(old.dimming, 0);
      expect(old.warmth, 0);
      final p = old.copyWith(filters: true, dimming: 0.3, warmth: 0.75);
      expect(TypographyPreset.fromJson(p.toJson(), d), p);
      final wild = TypographyPreset.fromJson(
          {'filters': true, 'dimming': 2, 'warmth': -1}, d);
      expect(wild.dimming, 0.6);
      expect(wild.warmth, 0);
      // 예전 백업 통째로
      expect(
          dp.importJson({
            'cover': {'fontSize': 15}
          }),
          1);
      expect(dp.presetFor(DisplayProfile.cover).fontSize, 15);
      expect(dp.presetFor(DisplayProfile.cover).filters, isFalse);
    });

    testWidgets('켠 화면은 바뀔 때 밝기 · 색온도 적용, 그 화면에서 바꾼 필터는 저장', (t) async {
      final rs = ReaderSettings.instance;
      rs.update((s) => s
        ..nightFilter = 0.1
        ..warmth = 0.2);
      dp.update(DisplayProfile.tabletLandscape,
          (p) => p.copyWith(filters: true, dimming: 0.4, warmth: 0.8));
      t.view.physicalSize = const Size(400, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
          const MaterialApp(home: DisplayProfileObserver(child: SizedBox())));
      await t.pump();
      expect(dp.active, DisplayProfile.cover);
      expect(rs.nightFilter, 0.1); // 커버는 필터 따로 안 씀 → 그대로
      t.view.physicalSize = const Size(1280, 800);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(dp.active, DisplayProfile.tabletLandscape);
      expect(rs.nightFilter, 0.4);
      expect(rs.warmth, 0.8);
      // 이 화면에서 바꾸면 저장
      rs.update((s) => s.warmth = 0.5);
      expect(dp.presetFor(DisplayProfile.tabletLandscape).warmth, 0.5);
      // 커버로 돌아가면 커버는 필터를 따로 안 쓰니 지금 값 그대로
      t.view.physicalSize = const Size(400, 900);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(rs.warmth, 0.5);
      rs.update((s) => s.warmth = 0.1);
      expect(dp.presetFor(DisplayProfile.cover).warmth, 0);
      // 다시 태블릿 가로 → 저장된 값
      t.view.physicalSize = const Size(1280, 800);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(rs.warmth, 0.5);
      // 켤 때는 지금 필터 값으로 시작
      rs.update((s) => s.nightFilter = 0.2);
      dp.setFilters(DisplayProfile.unfolded, true);
      expect(dp.presetFor(DisplayProfile.unfolded).dimming, 0.2);
      await dp.load();
      expect(dp.presetFor(DisplayProfile.tabletLandscape).warmth, 0.5);
      expect(dp.presetFor(DisplayProfile.tabletLandscape).filters, isTrue);
    });
  });
}
