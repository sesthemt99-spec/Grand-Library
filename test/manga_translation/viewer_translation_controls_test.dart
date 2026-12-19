import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/assist/assist_overlay.dart';
import 'package:toonhub/features/manga_translation/gemini_translator.dart';
import 'package:toonhub/features/manga_translation/manga_translation.dart';
import 'package:toonhub/features/manga_translation/translation_settings.dart';
import 'package:toonhub/reader/local_book.dart';
import 'package:toonhub/reader/reader_screen.dart';
import 'package:toonhub/reader/reader_settings.dart';
import 'package:toonhub/reader/spread.dart';

import 'fakes.dart';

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

/// 보기 설정 시트의 번역 · API 묶음 · 상단 상태 배지 · 하단 여백 (v1.23)
void main() {
  late Directory tmp;
  late String rawDir;
  final ts = TranslationSettings.instance;
  const ref = ChapterRef('다크 개더링', 84);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ReaderSettings.instance.load();
    ReaderSettings.instance.update((s) => s.spreadMode = SpreadMode.off);
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['toggle', 'isEnabled']) {
      m.setMockMessageHandler(
        'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.$name',
        (_) async => const StandardMessageCodec()
            .encodeMessage(<Object?>[name == 'isEnabled' ? false : null]),
      );
    }
    ts.debugReset();
    TranslationLog.instance.printer = (_) {};
    tmp = Directory.systemTemp.createTempSync('mt_controls');
    final root = p.join(tmp.path, 'MangaTranslate', '다크 개더링', '84화');
    rawDir = p.join(root, 'raw');
    Directory(rawDir).createSync(recursive: true);
    for (var i = 1; i <= 3; i++) {
      File(p.join(rawDir, '$i.jpg')).writeAsBytesSync(_png);
    }
    Directory(p.join(root, 'out')).createSync();
    File(p.join(root, 'out', 'chapter_84_kr.json'))
        .writeAsStringSync(jsonEncode(sampleChapter(pages: 2)));
    translationCacheRoot = () async => p.join(tmp.path, 'app_cache');
  });
  tearDown(() {
    translationCacheRoot = defaultTranslationCacheRoot;
    ts.debugReset();
    tmp.deleteSync(recursive: true);
  });

  void screen(WidgetTester t,
      {Size size = const Size(412, 915), double nav = 48}) {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    t.view.viewPadding = FakeViewPadding(top: 24, bottom: nav);
    t.view.padding = FakeViewPadding(top: 24, bottom: nav);
    addTearDown(t.view.reset);
  }

  Future<void> settle(WidgetTester t, [int n = 60]) async {
    for (var i = 0; i < n; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump();
    }
  }

  Future<void> openReader(WidgetTester t) async {
    final book = await t.runAsync(() => LocalBook.open(rawDir));
    await t.pumpWidget(MaterialApp(home: ReaderScreen(book: book!)));
    await settle(t, 80);
  }

  Future<void> useLocalFolder() => ts.update((s) {
        s.source = TranslationSourceKind.localFolder;
        s.localPath = tmp.path;
      });

  Finder sheetList() => find.byKey(const Key('quick-assist-list'));
  double listBottom(WidgetTester t) =>
      (t.widget<ListView>(sheetList()).padding as EdgeInsets).bottom;

  Future<void> scrollTo(WidgetTester t, Finder f) => t.scrollUntilVisible(
      f, 150,
      scrollable:
          find.descendant(of: sheetList(), matching: find.byType(Scrollable)));

  group('보기 설정 시트의 번역 · API 묶음', () {
    testWidgets('끝에 닿으면 반복 아래에 있고, 하단 바 위 · 내비게이션 위에서 끝까지 조작돼요', (t) async {
      screen(t);
      await t.runAsync(useLocalFolder);
      await openReader(t);
      final panel = t.getSize(find
          .ancestor(of: find.byType(Slider), matching: find.byType(Container))
          .last);
      await t.tap(find.byTooltip('보기 설정'));
      await t.pumpAndSettle();
      // 하단 바 표시: 24 + 하단 바(시스템 영역 제외) + viewPadding.bottom
      expect(listBottom(t), closeTo(24 + (panel.height - 48) + 48, 0.01));
      final gemini = find.byKey(const Key('mt-quick-gemini'));
      await scrollTo(t, gemini);
      await t.pumpAndSettle();
      // 반복 스위치보다 아래
      expect(t.getRect(find.text('끝에 닿으면 반복')).top,
          lessThan(t.getRect(find.byKey(const Key('mt-quick-section'))).top));
      // 마지막 항목이 시스템 내비게이션 위에 다 보여요
      expect(t.getRect(gemini).bottom, lessThanOrEqualTo(915 - 48));

      // 그림 위에 번역 보기 · 표시 방식 · 실시간
      await scrollTo(t, find.byKey(const Key('mt-quick-overlay')));
      await t.tap(find.byKey(const Key('mt-quick-overlay')));
      await t.pump();
      expect(ts.overlay, isFalse);
      await t.tap(find.text('컷 번호 배지'));
      await t.pump();
      expect(ts.overlayMode, TranslationOverlayMode.badges);
      await scrollTo(t, find.byKey(const Key('mt-quick-ondemand')));
      await t.tap(find.byKey(const Key('mt-quick-ondemand')));
      await t.pump();
      expect(ts.onDemand, isTrue);
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      final sp = await SharedPreferences.getInstance();
      expect(sp.getBool('manga_translation:overlay'), isFalse);
      expect(sp.getString('manga_translation:overlay_mode'), 'badges');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('하단 바를 숨긴 상태로 열면 24 + viewPadding.bottom만', (t) async {
      screen(t);
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showQuickAssistSheet(ctx,
                    showReaderOptions: true,
                    bottomBarHeight: 110,
                    bottomBarVisible: false,
                    footer: const TranslationQuickSection()),
                child: const Text('열기'),
              ),
            ),
          ),
        ),
      ));
      await t.tap(find.text('열기'));
      await t.pumpAndSettle();
      expect(listBottom(t), 24 + 48);
      final last = find.byKey(const Key('mt-quick-gemini'));
      await scrollTo(t, last);
      await t.pumpAndSettle();
      expect(t.getRect(last).bottom, lessThanOrEqualTo(915 - 48));
    });

    testWidgets('Gemini OFF: 키는 남기고 호출만 멈춤, 번역 시트 · 설정과 양방향', (t) async {
      screen(t);
      await t.runAsync(() => ts.update((s) {
            s.engine = OnDemandEngine.gemini;
            s.geminiApiKey = 'AIzaKeepMe';
            s.onDemand = true;
          }));
      await t.pumpWidget(const MaterialApp(
          home: Scaffold(
              body: SingleChildScrollView(child: TranslationQuickSection()))));
      final sw = find.byKey(const Key('mt-quick-gemini'));
      expect(t.widget<SwitchListTile>(sw).value, isTrue);
      await t.tap(sw);
      await t.pump();
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      expect(ts.geminiEnabled, isFalse);
      expect(ts.geminiApiKey, 'AIzaKeepMe');
      final sp = await SharedPreferences.getInstance();
      expect(sp.getString('manga_translation:gemini_api_key'), 'AIzaKeepMe');
      expect(sp.getString('manga_translation:engine'), 'none');
      expect(ts.buildTranslator(), isA<UnconfiguredTranslator>()); // 호출 안 함

      // 설정 화면 쪽에서 다시 켜면 시트 스위치도 켜져요
      await t
          .runAsync(() => ts.update((s) => s.engine = OnDemandEngine.gemini));
      await t.pump();
      expect(t.widget<SwitchListTile>(sw).value, isTrue);
      expect((ts.buildTranslator() as GeminiTranslator).apiKey, 'AIzaKeepMe');

      // 키가 없으면 스위치를 못 켜요
      await t.runAsync(() => ts.update((s) => s.geminiApiKey = ''));
      await t.pump();
      expect(t.widget<SwitchListTile>(sw).onChanged, isNull);
    });

    testWidgets('Drive 연동 OFF: 원격을 부르지 않고 저장된 번역만, 폴더 설정은 그대로', (t) async {
      screen(t);
      await t.runAsync(() => ts.update((s) {
            s.source = TranslationSourceKind.localFolder;
            s.localPath = tmp.path;
          }));
      final src = FakeSource()
        ..putJson(
            ref.outPath, sampleChapter(pages: 2), DateTime.utc(2026, 12, 19));
      final s = TranslationSession(
          ref: ref,
          cacheRoot: () async => p.join(tmp.path, 'c'),
          source: () => src);
      await t.runAsync(s.start);
      addTearDown(s.dispose);
      final calls = src.stats;
      await t.pumpWidget(const MaterialApp(
          home: Scaffold(
              body: SingleChildScrollView(child: TranslationQuickSection()))));
      await t.tap(find.byKey(const Key('mt-quick-drive')));
      await t.pump();
      expect(ts.remoteEnabled, isFalse);
      expect(ts.source, TranslationSourceKind.localFolder);
      expect(ts.localPath, tmp.path);
      await t.runAsync(s.refresh);
      expect(src.stats, calls); // 원격 호출 없음
      expect(s.chapter, isNotNull); // 저장된 번역은 그대로
      // 다시 켜면 동기화
      await t.tap(find.byKey(const Key('mt-quick-drive')));
      await t.pump();
      await t.runAsync(s.refresh);
      expect(src.stats, greaterThan(calls));
    });
  });

  group('상단 상태 배지 (1줄)', () {
    Future<TranslationSession> session(WidgetTester t) async {
      final src = FakeSource()
        ..putJson(
            ref.outPath, sampleChapter(pages: 2), DateTime.utc(2026, 12, 19));
      final s = TranslationSession(
          ref: ref,
          cacheRoot: () async => p.join(tmp.path, 'c2'),
          source: () => src);
      await t.runAsync(s.start);
      addTearDown(s.dispose);
      return s;
    }

    Future<List<String>> pumpBadge(
        WidgetTester t, TranslationSession s, List<int> pages) async {
      final taps = <String>[];
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: TranslationStatusBadge(
              session: s,
              pages: pages,
              onOpenSheet: () => taps.add('sheet'),
              onOpenSettings: () => taps.add('settings'),
            ),
          ),
        ),
      ));
      await t.pump();
      return taps;
    }

    testWidgets('보일 것이 없으면 숨김', (t) async {
      final s = await session(t);
      await pumpBadge(t, s, [0]);
      expect(find.byKey(const Key('mt-status-badge')), findsNothing);
    });

    testWidgets('실시간 · 미확정: 1줄 · 탭하면 번역 시트, 번역 보기를 끄면 숨김', (t) async {
      final s = await session(t);
      final f =
          File(p.join(tmp.path, 'c2', 'ondemand_cache', '다크_개더링_84_p5.json'));
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(jsonEncode(const PageTranslation(
          page: 5,
          status: 'ondemand',
          lines: [TranslationLine(id: 'a', src: 's', ko: 'k')]).toJson()));
      await t.runAsync(() => s.preloadOnDemand(4));
      final taps = await pumpBadge(t, s, [4]);
      final text = find.byKey(const Key('mt-status-badge-text'));
      expect(t.widget<Text>(text).data, '실시간 · 미확정');
      expect(t.widget<Text>(text).maxLines, 1);
      expect(t.getSize(find.byKey(const Key('mt-status-badge'))).height,
          lessThan(24));
      await t.tap(find.byKey(const Key('mt-status-badge')));
      expect(taps, ['sheet']);
      await t.runAsync(() => ts.update((x) => x.overlay = false));
      await t.pump();
      expect(find.byKey(const Key('mt-status-badge')), findsNothing);
    });

    testWidgets('429 · HTTP 404는 짧게, 탭하면 번역 시트', (t) async {
      final s = await session(t);
      s.lastOnDemandFailure =
          const OnDemandFailure(OnDemandErrorCode.rateLimited);
      var taps = await pumpBadge(t, s, [4]);
      expect(find.text('429'), findsOneWidget);
      s.lastOnDemandFailure = const OnDemandFailure(
          OnDemandErrorCode.engineRejected,
          'HTTP 404: models/gemini-x is not found for API version v1beta, or is not supported');
      taps = await pumpBadge(t, s, [4]);
      expect(find.text('HTTP 404'), findsOneWidget);
      await t.tap(find.byKey(const Key('mt-status-badge')));
      expect(taps, ['sheet']);
    });

    testWidgets('뷰어: 상단바 가운데(제목 옆)에 1줄 배지 → 설정 · 진단, 메뉴를 숨기면 따로 띄우지 않아요',
        (t) async {
      screen(t);
      // 없는 폴더 → 동기화 오류
      await t.runAsync(() => ts.update((s) {
            s.source = TranslationSourceKind.localFolder;
            s.localPath = p.join(tmp.path, 'nope', '다크 개더링', '84화');
          }));
      await openReader(t);
      final badge = find.byKey(const Key('mt-status-badge'));
      expect(find.text('동기화 오류'), findsOneWidget);
      final r = t.getRect(badge);
      // 상단바 안 · 가운데 쪽 (centerTitle: 제목 + 배지 묶음이 가운데)
      expect(r.top, greaterThanOrEqualTo(24));
      expect(r.bottom, lessThanOrEqualTo(24 + kToolbarHeight));
      final group =
          t.getRect(find.ancestor(of: badge, matching: find.byType(Row)).first);
      expect((group.center.dx - 412 / 2).abs(), lessThan(90));
      expect(t.widget<AppBar>(find.byType(AppBar)).centerTitle, isTrue);
      // 메뉴 숨기기 → 배지도 함께 숨어요 (따로 띄우지 않음)
      await t.sendKeyEvent(LogicalKeyboardKey.keyM);
      await t.pump(const Duration(milliseconds: 50));
      expect(find.byType(AppBar), findsNothing);
      expect(badge, findsNothing);
      // 다시 보이면 배지 → 탭하면 설정
      await t.sendKeyEvent(LogicalKeyboardKey.keyM);
      await t.pump(const Duration(milliseconds: 50));
      await t.tap(badge);
      await t.pumpAndSettle();
      expect(find.byType(TranslationSettingsPage), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  });
}
