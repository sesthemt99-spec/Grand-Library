import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/features/manga_translation/gemini_translator.dart';
import 'package:toonhub/features/manga_translation/manga_translation.dart';
import 'package:toonhub/features/manga_translation/translation_settings.dart';
import 'package:toonhub/reader/local_book.dart';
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

String _ok(int n) => jsonEncode({
      'candidates': [
        {
          'content': {
            'parts': [
              {
                'text': jsonEncode({
                  'lines': [
                    for (var i = 1; i <= n; i++)
                      {
                        'src': 's$i',
                        'ko': '실시간 $i',
                        'box_2d': [100, 100, 300, 900]
                      }
                  ]
                })
              }
            ]
          }
        }
      ]
    });

/// 번역 ON인데 호출이 안 되던 경로: Drive 없이 실시간만 · 열린 뒤 설정 · 그림 위 버튼 · 엔진/키 불일치 (v1.23.1)
void main() {
  late Directory tmp;
  late String bookDir;
  final ts = TranslationSettings.instance;
  final log = TranslationLog.instance;
  late List<Uri> calls;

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
    log.clear();
    log.printer = (_) {};
    calls = [];
    tmp = Directory.systemTemp.createTempSync('mt_wiring');
    // 번역 폴더와 상관없는 내 폴더 (시리즈/화를 알아볼 수 없음)
    bookDir = p.join(tmp.path, '대도서관', '아무 만화');
    Directory(bookDir).createSync(recursive: true);
    for (var i = 1; i <= 3; i++) {
      File(p.join(bookDir, '$i.png')).writeAsBytesSync(_png);
    }
    translationCacheRoot = () async => p.join(tmp.path, 'app_cache');
    TranslationSettings.debugGeminiPost = (uri, headers, body) async {
      calls.add(uri);
      return GeminiHttpResponse(200, _ok(2));
    };
  });
  tearDown(() {
    translationCacheRoot = defaultTranslationCacheRoot;
    ts.debugReset();
    tmp.deleteSync(recursive: true);
  });

  Future<void> geminiOn() => ts.update((s) {
        s.engine = OnDemandEngine.gemini;
        s.geminiApiKey = 'AIzaTestKey';
        s.onDemand = true;
      });

  void screen(WidgetTester t) {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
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
    final book = await t.runAsync(() => LocalBook.open(bookDir));
    await t.pumpWidget(MaterialApp(home: ReaderScreen(book: book!)));
    await settle(t, 60);
  }

  test('엔진 · 키 상태 불일치를 한 가지 문구로 (진단 · 시트 공통)', () async {
    expect(ts.onDemandBlockReason(), '실시간 보조 번역이 꺼져 있어요');
    await ts.update((s) => s.onDemand = true);
    expect(ts.onDemandBlockReason(), contains('실시간 엔진을 Gemini로'));
    await ts.update((s) => s.geminiApiKey = 'AIzaTestKey');
    expect(ts.onDemandBlockReason(), contains('Gemini 실시간 API가 꺼져 있어요'));
    await ts.update((s) => s.engine = OnDemandEngine.gemini);
    expect(ts.onDemandBlockReason(), isNull);
    expect(ts.onDemandReady, isTrue);
    await ts.update((s) => s.geminiApiKey = '');
    expect(ts.onDemandBlockReason(), contains('API 키가 비어'));
    ts.geminiModel = 'bad model/..';
    ts.geminiApiKey = 'k';
    expect(ts.onDemandBlockReason(), contains('모델 ID'));
  });

  test('번역 폴더 없이 실시간만 켜도 세션이 생기고, 알아볼 수 없는 책은 기기 전용 키로', () async {
    expect(TranslationSession.maybeFor('/x/아무책', '아무책'), isNull);
    expect(log.entries.last.message, contains('세션 없음'));
    await geminiOn();
    final s = TranslationSession.maybeFor('/x/아무책', '아무책');
    expect(s, isNotNull);
    expect(s!.ref.series, '로컬 · 아무책');
    expect(
        TranslationSession.maybeFor('/x/아무책', '아무책')!.ref, s.ref); // 같은 책은 같은 키
    expect(TranslationSession.maybeFor('/y/아무책', '아무책')!.ref, isNot(s.ref));
    expect(log.entries.last.message, contains('실시간=준비됨'));
    s.dispose();
  });

  testWidgets('뷰어를 연 뒤 실시간을 켜면 바로 연결 → 그림 위 버튼 → 실제 Gemini 요청 → 배지 · 오버레이',
      (t) async {
    screen(t);
    await openReader(t);
    expect(
        find.byKey(const Key('reader-translation')), findsNothing); // 아직 번역 없음
    await t.runAsync(geminiOn);
    await settle(t, 40);
    expect(find.byKey(const Key('reader-translation')), findsOneWidget);
    expect(log.entries.map((e) => e.message).join('\n'),
        contains('설정이 바뀌어 번역 세션을 시작해요'));

    // 그림 위 패널의 "1쪽 실시간 번역 (1장)"
    final ask = find.byKey(const Key('mt-overlay-ask-0'));
    expect(ask, findsOneWidget);
    await t.runAsync(() async {
      await t.tap(ask);
      for (var i = 0; i < 30; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await t.pump();
    expect(calls, hasLength(1));
    expect(calls.single.path,
        '/v1beta/models/gemini-3.5-flash-lite:generateContent');
    expect(find.textContaining('2줄 받았어요'), findsOneWidget); // 스낵바
    expect(find.text('실시간 · 미확정'), findsWidgets); // 상단바 가운데 배지
    expect(find.byKey(const Key('mt-overlay-ask-0')), findsNothing);
    expect(
        Directory(p.join(tmp.path, 'app_cache', 'ondemand_cache')).listSync(),
        hasLength(1));
    final msgs = log.entries.map((e) => e.message).join('\n');
    expect(msgs, contains('그림 위 버튼'));
    expect(msgs, contains('HTTP 200'));
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('번역 시트의 실시간 1장 버튼도 실제 Gemini 요청으로 · 열 때 쪽마다 진단 기록', (t) async {
    screen(t);
    await t.runAsync(geminiOn);
    await openReader(t);
    await t.tap(find.byKey(const Key('reader-translation')));
    await t.pumpAndSettle();
    expect(log.entries.map((e) => e.message).join('\n'),
        contains('확정 번역 없음 → 실시간 가능'));
    await t.runAsync(() async {
      await t.tap(find.byKey(const Key('mt-ondemand-0')));
      for (var i = 0; i < 30; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await t.pump();
    expect(calls, hasLength(1));
    expect(find.textContaining('2줄 받았어요 (말풍선 위치 2개)'), findsWidgets);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Gemini가 꺼져 있으면 그림 위 버튼은 이유만 알려 주고 요청하지 않아요', (t) async {
    screen(t);
    await t.runAsync(() async {
      await geminiOn();
      await ts.update((s) => s.engine = OnDemandEngine.none); // 키는 그대로
    });
    await openReader(t);
    await t.tap(find.byKey(const Key('mt-overlay-ask-0')));
    await t.pump();
    expect(calls, isEmpty);
    expect(find.textContaining('Gemini 실시간 API가 꺼져 있어요'), findsOneWidget);
    expect(log.entries.where((e) => e.isError).map((e) => e.message).join(),
        contains('막힘'));
    await t.pumpWidget(const SizedBox());
  });

  test('보내는 중이면 배지는 "번역 중…"', () {
    final s = TranslationSession(ref: const ChapterRef('a', 1));
    s.requesting.add(0);
    expect(s.statusFor([0])!.label, '번역 중…');
    s.dispose();
  });
}
