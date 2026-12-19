import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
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

/// 뷰어 연결: 로컬 동기화 폴더의 `다크 개더링/84화/raw`를 열면 번역 버튼 · 오버레이가 붙어요
void main() {
  late Directory tmp;
  late String rawDir;
  final ts = TranslationSettings.instance;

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
    tmp = Directory.systemTemp.createTempSync('mt_reader');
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

  Future<void> open(WidgetTester t) async {
    final book = await t.runAsync(() => LocalBook.open(rawDir));
    await t.pumpWidget(MaterialApp(home: ReaderScreen(book: book!)));
    // 세션 시작(캐시 → 동기화)은 실제 파일을 읽어요: 실제 시간과 화면 갱신을 번갈아
    for (var i = 0; i < 80; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump();
    }
  }

  testWidgets('번역 폴더가 설정되지 않으면 버튼 · 오버레이 없음 (기존 동작 그대로)', (t) async {
    await open(t);
    expect(find.byKey(const Key('reader-translation')), findsNothing);
    expect(find.text('번역 1-1'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('로컬 폴더 설정 → 경로로 84화 인식 · 오버레이 · 바텀시트', (t) async {
    await t.runAsync(() => ts.update((s) {
          s.source = TranslationSourceKind.localFolder;
          s.localPath = tmp.path; // MangaTranslate의 상위를 골라도 돼요
        }));
    await open(t);
    expect(find.byKey(const Key('reader-translation')), findsOneWidget);
    expect(find.text('번역 1-1'), findsOneWidget);

    await t.tap(find.byKey(const Key('reader-translation')));
    await t.pumpAndSettle();
    expect(find.text('다크 개더링 · 84화'), findsOneWidget);
    await t.tap(find.byKey(const Key('mt-overlay-toggle')));
    await t.pumpAndSettle();
    expect(ts.overlay, isFalse);
    // 원본 폴더에는 아무것도 생기지 않아요
    expect(Directory(rawDir).listSync().map((e) => p.basename(e.path)).toSet(),
        {'1.jpg', '2.jpg', '3.jpg'});
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('뷰어에서 연 만화 번역 시트: 실제 하단 바 높이 + 시스템 영역만큼 여백', (t) async {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
    t.view.viewPadding = const FakeViewPadding(bottom: 48);
    t.view.padding = const FakeViewPadding(bottom: 48);
    addTearDown(t.view.reset);
    await t.runAsync(() => ts.update((s) {
          s.source = TranslationSourceKind.localFolder;
          s.localPath = tmp.path;
        }));
    await open(t);
    final panel = t.getSize(find
        .ancestor(of: find.byType(Slider), matching: find.byType(Container))
        .last);
    expect(panel.height, greaterThan(48));
    await t.tap(find.byKey(const Key('reader-translation')));
    await t.pumpAndSettle();
    final pad = t.widget<ListView>(find.byKey(const Key('mt-sheet'))).padding
        as EdgeInsets;
    expect(pad.bottom, closeTo(24 + (panel.height - 48) + 48, 0.01));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('뷰어 오버레이: 메뉴가 보이면 하단 패널 위, 숨기면 작은 쪽 표시 위', (t) async {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
    t.view.viewPadding = const FakeViewPadding(bottom: 48);
    t.view.padding = const FakeViewPadding(bottom: 48);
    addTearDown(t.view.reset);
    await t.runAsync(() => ts.update((s) {
          s.source = TranslationSourceKind.localFolder;
          s.localPath = tmp.path;
        }));
    await open(t);
    final overlay = find.byKey(const Key('mt-overlay-phone'));
    expect(overlay, findsOneWidget);
    final panelTop = t
        .getRect(find
            .ancestor(of: find.byType(Slider), matching: find.byType(Container))
            .last)
        .top;
    expect(t.getRect(overlay).bottom, lessThanOrEqualTo(panelTop - 24 + 0.01));

    // M: 메뉴 숨기기 → 작은 쪽 표시(1 / 3)만 남아요
    await t.sendKeyEvent(LogicalKeyboardKey.keyM);
    for (var i = 0; i < 3; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(Slider), findsNothing);
    final mini = t.getRect(find
        .ancestor(of: find.text('1 / 3'), matching: find.byType(Container))
        .first);
    final r = t.getRect(overlay);
    expect(r.bottom, lessThanOrEqualTo(mini.top - 24 + 0.01));
    expect(r.bottom, greaterThan(mini.top - 40)); // 빈 공간이 크게 남지 않게
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('뷰어: 확정본에 좌표가 있으면 그림 위치에 말풍선 칩', (t) async {
    // 1쪽에 좌표를 넣은 확정본 (raw/ 는 그대로)
    final c = sampleChapter(pages: 2);
    final page1 = (c['pages'] as List).first as Map<String, dynamic>;
    final lines = [
      for (final l in page1['lines'] as List)
        Map<String, dynamic>.from(l as Map)
    ];
    lines.first['box'] = [0.1, 0.1, 0.4, 0.9];
    page1['lines'] = lines;
    final out = File(p.join(tmp.path, 'MangaTranslate', '다크 개더링', '84화', 'out',
        'chapter_84_kr.json'));
    out.writeAsStringSync(jsonEncode(c));
    await t.runAsync(() => ts.update((s) {
          s.source = TranslationSourceKind.localFolder;
          s.localPath = tmp.path;
        }));
    // 한 쪽씩 (세로 화면)
    t.view.physicalSize = const Size(600, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await open(t);
    for (var i = 0; i < 20; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump();
    }
    final chip = find.byKey(const Key('mt-bubble-1-p01-01'));
    expect(chip, findsOneWidget);
    final r = t.getRect(chip);
    // 2x2 그림이 600x900에 contain → 600x600, 위아래 가운데 (y 150~750)
    expect(r.left, closeTo(60, 0.5));
    expect(r.top, closeTo(150 + 60, 0.5));
    // 좌표 없는 줄은 패널에
    expect(find.text('번역 1-2'), findsOneWidget);
    // 다시 열기: 그림이 캐시에 있어도 그리는 중에 setState가 겹치지 않아요
    await t.pumpWidget(const SizedBox());
    await open(t);
    for (var i = 0; i < 10; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump();
    }
    expect(t.takeException(), isNull);
    expect(find.byKey(const Key('mt-bubble-1-p01-01')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    expect(Directory(rawDir).listSync().length, 3); // raw 그대로
  });
}
