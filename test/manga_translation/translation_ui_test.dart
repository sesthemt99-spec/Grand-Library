import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/features/manga_translation/manga_translation.dart';
import 'package:toonhub/features/manga_translation/translation_settings.dart';

import 'fakes.dart';

void main() {
  late Directory tmp;
  late FakeSource src;
  final settings = TranslationSettings.instance;
  const ref = ChapterRef('다크 개더링', 84);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings.debugReset();
    tmp = Directory.systemTemp.createTempSync('mt_ui');
    src = FakeSource()
      ..putJson(
          ref.outPath, sampleChapter(pages: 2), DateTime.utc(2026, 12, 19));
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<TranslationSession> session(WidgetTester t,
      {OnDemandTranslator translator = const UnconfiguredTranslator()}) async {
    final s = TranslationSession(
      ref: ref,
      translator: translator,
      cacheRoot: () async => p.join(tmp.path, 'cache'),
      source: () => src,
    );
    await t.runAsync(s.start);
    addTearDown(s.dispose);
    return s;
  }

  Future<void> pumpAt(WidgetTester t, double width, Widget child) async {
    t.view.physicalSize = Size(width, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        home:
            Scaffold(body: Stack(children: [Positioned.fill(child: child)]))));
    await t.pump();
  }

  test('레이아웃 구분: 600 · 840dp', () {
    expect(translationLayoutFor(599), TranslationLayout.phone);
    expect(translationLayoutFor(600), TranslationLayout.tablet);
    expect(translationLayoutFor(839), TranslationLayout.tablet);
    expect(translationLayoutFor(840), TranslationLayout.wide);
  });

  for (final (w, key) in [
    (400.0, 'mt-overlay-phone'),
    (700.0, 'mt-overlay-tablet'),
    (1200.0, 'mt-overlay-wide'),
  ]) {
    testWidgets('오버레이 레이아웃 ${w.toInt()}dp → $key', (t) async {
      final s = await session(t);
      await pumpAt(
          t,
          w,
          TranslationOverlay(
              session: s, pages: const [VisiblePage(0, '1.jpg')]));
      expect(find.byKey(Key(key)), findsOneWidget);
      expect(find.text('번역 1-1'), findsOneWidget);
      expect(find.text('※ 효과음'), findsOneWidget); // note 표시
      expect(find.byKey(const Key('mt-ondemand-badge')), findsNothing);
    });
  }

  testWidgets('2쪽 펼침이면 두 쪽 모두 · 쪽 번호 머리', (t) async {
    final s = await session(t);
    await pumpAt(
        t,
        1200,
        TranslationOverlay(
            session: s, pages: const [VisiblePage(0), VisiblePage(1)]));
    expect(find.text('1쪽'), findsOneWidget);
    expect(find.text('2쪽'), findsOneWidget);
    expect(find.text('번역 2-2'), findsOneWidget);
  });

  testWidgets('오버레이 끄면 아무것도 안 보여요', (t) async {
    final s = await session(t);
    await t.runAsync(() => s.setOverlay(false));
    await pumpAt(
        t, 400, TranslationOverlay(session: s, pages: const [VisiblePage(0)]));
    expect(find.text('번역 1-1'), findsNothing);
    await t.runAsync(() => s.setOverlay(true));
    await t.pump();
    expect(find.text('번역 1-1'), findsOneWidget);
  });

  testWidgets('확정본 없는 쪽: 실시간 번역 캐시가 있으면 배지 · note', (t) async {
    final s = await session(t);
    final f =
        File(p.join(tmp.path, 'cache', 'ondemand_cache', '다크_개더링_84_p3.json'));
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(jsonEncode(const PageTranslation(
      page: 3,
      status: 'ondemand',
      note: '테스트 엔진 실시간 번역 · 미확정',
      lines: [TranslationLine(id: 'x', src: 'hi', ko: '실시간 문장')],
    ).toJson()));
    await pumpAt(
        t, 400, TranslationOverlay(session: s, pages: const [VisiblePage(2)]));
    await t.runAsync(() => s.preloadOnDemand(2)); // 오버레이가 미리 읽은 것과 같은 동작
    await t.pump();
    expect(find.text('실시간 문장'), findsOneWidget);
    expect(find.byKey(const Key('mt-ondemand-badge')), findsOneWidget);
    expect(find.byKey(const Key('mt-page-note')), findsOneWidget);
  });

  Future<void> openSheet(WidgetTester t, TranslationSession s, double width,
      List<VisiblePage> pages) async {
    t.view.physicalSize = Size(width, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => showTranslationBottomSheet(ctx,
                  session: s,
                  pages: pages,
                  loadImage: (_) async => Uint8List.fromList([1])),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
  }

  testWidgets('바텀시트: 원문 · 번역 · 동기화 상태 · 오버레이 토글', (t) async {
    final s = await session(t);
    await openSheet(t, s, 400, const [VisiblePage(0, '1.jpg')]);
    expect(find.text('다크 개더링 · 84화'), findsOneWidget);
    expect(find.text('최신 번역을 받았어요'), findsOneWidget);
    expect(find.text('번역 1-1'), findsOneWidget);
    expect(find.text('src 1-1'), findsOneWidget);
    expect(find.byKey(const Key('mt-ondemand-0')),
        findsNothing); // 확정본 있는 쪽엔 버튼 없음
    await t.tap(find.byKey(const Key('mt-overlay-toggle')));
    await t.pump();
    expect(settings.overlay, isFalse);
  });

  for (final (w, max) in [(400.0, 400.0), (700.0, 640.0), (1200.0, 720.0)]) {
    testWidgets('바텀시트 폭 ${w.toInt()}dp → ${max.toInt()}', (t) async {
      final s = await session(t);
      await openSheet(t, s, w, const [VisiblePage(0)]);
      expect(t.getSize(find.byKey(const Key('mt-sheet'))).width, max);
    });
  }

  testWidgets('실시간 번역 버튼: 꺼져 있거나 엔진이 없으면 눌렀을 때 이유를 바로 보여요 (무반응 없음)', (t) async {
    final s = await session(t);
    await openSheet(t, s, 400, const [VisiblePage(4)]);
    final btn = find.byKey(const Key('mt-ondemand-4'));
    expect(btn, findsOneWidget);
    expect(t.widget<ButtonStyleButton>(btn).onPressed, isNotNull);
    expect(find.textContaining('꺼져 있어요'), findsOneWidget);
    expect(find.byKey(const Key('mt-sheet-ondemand-toggle')), findsOneWidget);
    await t.tap(btn);
    await t.pump();
    expect(find.byKey(const Key('mt-ondemand-status-4')), findsOneWidget);

    // 시트 안에서 바로 켜기 → 이번엔 엔진 미설정 이유
    await t.runAsync(() async {
      await t.tap(find.byKey(const Key('mt-sheet-ondemand-toggle')));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await t.pump();
    expect(settings.onDemand, isTrue);
    expect(find.byKey(const Key('mt-sheet-ondemand-toggle')), findsNothing);
    await t.tap(btn);
    await t.pump();
    expect(
        find.descendant(
            of: find.byKey(const Key('mt-ondemand-status-4')),
            matching: find.textContaining('번역 엔진이 준비되지 않았어요')),
        findsOneWidget);
  });

  testWidgets('엔진이 있으면 1장 요청 → 배지 · 받은 줄 수 · 다시 번역 버튼', (t) async {
    final tr = FakeTranslator();
    final s = await session(t, translator: tr);
    await t.runAsync(() => settings.update((x) => x.onDemand = true));
    await openSheet(t, s, 400, const [VisiblePage(4, '5.jpg')]);
    await t.runAsync(() async {
      await t.tap(find.byKey(const Key('mt-ondemand-4')));
      for (var i = 0; i < 20 && tr.calls == 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await t.pump();
    expect(tr.calls, 1);
    expect(find.text('안녕 5'), findsOneWidget);
    expect(find.byKey(const Key('mt-ondemand-badge')), findsOneWidget);
    expect(find.byKey(const Key('mt-ondemand-again-4')), findsOneWidget);
    expect(find.textContaining('1줄 받았어요'), findsWidgets);
    expect(
        File(p.join(tmp.path, 'cache', 'ondemand_cache', '다크_개더링_84_p5.json'))
            .existsSync(),
        isTrue);
  });

  testWidgets('설정 화면: 실시간 보조 번역 기본 꺼짐 · 엔진 미설정 표기', (t) async {
    await t.pumpWidget(const MaterialApp(home: TranslationSettingsPage()));
    expect(
        t
            .widget<SwitchListTile>(
                find.byKey(const Key('mt-settings-ondemand')))
            .value,
        isFalse);
    expect(find.textContaining('엔진: 엔진 미설정'), findsOneWidget);
    await t.tap(find.text('Drive (API 키)'));
    await t.pump();
    expect(find.byKey(const Key('mt-drive-key')), findsOneWidget);
    await t.enterText(find.byKey(const Key('mt-drive-folder')),
        'https://drive.google.com/drive/folders/1Ilb2tJ8lXTbY8ga4uZuz2MHRksB9jxD6');
    await t.enterText(find.byKey(const Key('mt-drive-key')), ' AIzaTest ');
    await t.pump();
    expect(settings.driveFolderId, '1Ilb2tJ8lXTbY8ga4uZuz2MHRksB9jxD6');
    expect(settings.driveApiKey, 'AIzaTest');
    expect(settings.isConfigured, isTrue);
  });

  test('설정 저장 · 불러오기 (manga_translation: 네임스페이스)', () async {
    await settings.update((s) {
      s.source = TranslationSourceKind.localFolder;
      s.localPath = '/sdcard/MangaTranslate';
      s.links['/sdcard/a.cbz'] = ref;
    });
    final sp = await SharedPreferences.getInstance();
    expect(sp.getKeys().where((k) => !k.startsWith('manga_translation:')),
        isEmpty);
    settings.debugReset();
    await settings.load();
    expect(settings.source, TranslationSourceKind.localFolder);
    expect(settings.onDemand, isFalse);
    expect(settings.refFor('/sdcard/a.cbz', 'a'), ref);
    expect(TranslationSession.maybeFor('/sdcard/b', 'b'), isNull); // 알아볼 수 없는 책
    final s = TranslationSession.maybeFor('/x/다크 개더링/84화', '84화');
    expect(s?.ref, ref);
    s?.dispose();
    settings.debugReset();
    expect(
        TranslationSession.maybeFor('/x/다크 개더링/84화', '84화'), isNull); // 설정 안 됨
  });
}
