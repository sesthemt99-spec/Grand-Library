import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/assist/viewer_sheet.dart';
import 'package:toonhub/features/manga_translation/gemini_translator.dart';
import 'package:toonhub/features/manga_translation/manga_translation.dart';

import 'fakes.dart';

final _jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 0xFF, 0xD9]);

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
                        'src': 'src$i',
                        'ko': '실시간 $i',
                        'note': '',
                        'box_2d': [100 * i, 100, 100 * i + 80, 600]
                      }
                  ]
                })
              }
            ]
          }
        }
      ]
    });

/// 실시간 1장 버튼 → 설정 → Gemini 호출 → 결과 · 오류 노출 (v1.22.1)
void main() {
  late Directory tmp;
  final settings = TranslationSettings.instance;
  final log = TranslationLog.instance;
  const ref = ChapterRef('다크 개더링', 84);
  late List<Uri> calls;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings.debugReset();
    log.clear();
    log.printer = (_) {};
    calls = [];
    tmp = Directory.systemTemp.createTempSync('mt_trigger');
  });
  tearDown(() {
    settings.debugReset();
    tmp.deleteSync(recursive: true);
  });

  void fakeGemini(Future<GeminiHttpResponse> Function() answer) {
    TranslationSettings.debugGeminiPost = (uri, headers, body) async {
      calls.add(uri);
      expect(headers['x-goog-api-key'], 'AIzaTestKey');
      return answer();
    };
  }

  Future<void> useGemini() => settings.update((s) {
        s.engine = OnDemandEngine.gemini;
        s.geminiApiKey = 'AIzaTestKey';
        s.geminiModel = 'gemini-3.5-flash-lite';
        s.onDemand = true;
      });

  Future<TranslationSession> session(WidgetTester t) async {
    // 확정본은 1~2쪽뿐 → 5쪽은 실시간 번역 대상
    final src = FakeSource()
      ..putJson(
          ref.outPath, sampleChapter(pages: 2), DateTime.utc(2026, 12, 19));
    // translator를 넘기지 않음 → 매번 지금 설정의 엔진을 써요 (실제 뷰어와 같음)
    final s = TranslationSession(
        ref: ref,
        cacheRoot: () async => p.join(tmp.path, 'cache'),
        source: () => src);
    await t.runAsync(s.start);
    addTearDown(s.dispose);
    return s;
  }

  Future<void> openSheet(WidgetTester t, TranslationSession s,
      {Future<Uint8List?> Function(int)? loadImage}) async {
    t.view.physicalSize = const Size(412, 915);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => Scaffold(
          body: Stack(children: [
            // 뷰어의 그림 위 오버레이도 같이 (결과가 나오면 다시 그려지는지)
            Positioned.fill(
              child: TranslationOverlay(
                  session: s,
                  pages: const [VisiblePage(4, '5.jpg')],
                  bottomBar: SheetBottomBar.none),
            ),
            Center(
              child: TextButton(
                onPressed: () => showTranslationBottomSheet(ctx,
                    session: s,
                    pages: const [VisiblePage(4, '5.jpg')],
                    loadImage: loadImage ?? (_) async => _jpeg),
                child: const Text('시트'),
              ),
            ),
          ]),
        ),
      ),
    ));
    await t.tap(find.text('시트'));
    await t.pumpAndSettle();
  }

  Future<void> press(WidgetTester t, String key) async {
    await t.runAsync(() async {
      await t.tap(find.byKey(Key(key)));
      for (var i = 0; i < 30; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await t.pump();
  }

  Finder statusText(String text) => find.descendant(
      of: find.byKey(const Key('mt-ondemand-status-4')),
      matching: find.textContaining(text));

  group('설정 저장 · 동기화', () {
    testWidgets('설정 화면의 엔진 · 키 · 모델이 바로 저장되고, Gemini를 고르면 실시간도 켜져요', (t) async {
      t.view.physicalSize = const Size(800, 3000); // 설정 목록 전체가 보이게
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(const MaterialApp(home: TranslationSettingsPage()));
      await t.tap(find.text('Gemini API'));
      await t.pump();
      await t.enterText(
          find.byKey(const Key('mt-gemini-key')), ' AIza Test\nKey ');
      await t.pump();
      await t.enterText(
          find.byKey(const Key('mt-gemini-model')), 'gemini-3.5-flash');
      await t.pump();
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      final sp = await SharedPreferences.getInstance();
      expect(sp.getString('manga_translation:engine'), 'gemini');
      expect(sp.getString('manga_translation:gemini_api_key'), 'AIzaTestKey');
      expect(
          sp.getString('manga_translation:gemini_model'), 'gemini-3.5-flash');
      expect(sp.getBool('manga_translation:ondemand'), isTrue);
      // 앱을 다시 켠 것처럼
      settings.debugReset();
      await t.runAsync(settings.load);
      expect(settings.engine, OnDemandEngine.gemini);
      expect(settings.geminiApiKey, 'AIzaTestKey');
      expect(settings.onDemand, isTrue);
      expect(settings.buildTranslator(), isA<GeminiTranslator>());
      // 진단 기록에 키는 남지 않아요
      expect(log.entries.map((e) => e.message).join('\n'),
          isNot(contains('AIzaTestKey')));
    });

    testWidgets('시트를 연 뒤 설정을 바꿔도 다음 요청은 최신 엔진 · 키로', (t) async {
      final s = await session(t); // 설정 전에 만든 세션
      fakeGemini(() async => GeminiHttpResponse(200, _ok(2)));
      await openSheet(t, s);
      await t.runAsync(useGemini);
      await t.pump();
      await press(t, 'mt-ondemand-4');
      expect(calls, hasLength(1));
      expect(calls.single.path,
          '/v1beta/models/gemini-3.5-flash-lite:generateContent');
    });
  });

  group('호출 · 결과 반영', () {
    testWidgets('200: Gemini를 실제로 부르고 → 받은 줄 수 표시 · 캐시 저장 · 오버레이 다시 그림',
        (t) async {
      await t.runAsync(useGemini);
      fakeGemini(() async => GeminiHttpResponse(200, _ok(2)));
      final s = await session(t);
      await openSheet(t, s);
      await press(t, 'mt-ondemand-4');
      expect(calls, hasLength(1));
      expect(statusText('2줄 받았어요 (말풍선 위치 2개)'), findsOneWidget);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(
          File(p.join(tmp.path, 'cache', 'ondemand_cache', '다크_개더링_84_p5.json'))
              .existsSync(),
          isTrue);
      expect(s.pageFor(4)!.isOnDemand, isTrue);
      expect(find.text('실시간 1'), findsWidgets); // 시트와 뒤의 오버레이 패널
      final msgs = log.entries.map((e) => e.message).toList();
      expect(
          msgs.any((m) =>
              m.contains('POST models/gemini-3.5-flash-lite:generateContent')),
          isTrue);
      expect(msgs.any((m) => m.contains('HTTP 200')), isTrue);
      expect(msgs.any((m) => m.contains('항목 2개')), isTrue);

      // 같은 쪽 다시 누르면 기기 캐시 (호출 없음) · '다시 번역'은 새로 호출
      await press(t, 'mt-ondemand-4');
      expect(calls, hasLength(1));
      await press(t, 'mt-ondemand-again-4');
      expect(calls, hasLength(2));
    });

    testWidgets('꺼져 있으면 Gemini를 부르지 않고 이유를 보여요', (t) async {
      await t.runAsync(() async {
        await useGemini();
        await settings.update((s) => s.onDemand = false);
      });
      fakeGemini(() async => GeminiHttpResponse(200, _ok(1)));
      final s = await session(t);
      await openSheet(t, s);
      await press(t, 'mt-ondemand-4');
      expect(calls, isEmpty);
      expect(statusText('꺼져 있어요'), findsOneWidget);
    });
  });

  group('오류 노출 (삼키지 않음)', () {
    for (final (name, answer, want)
        in <(String, Future<GeminiHttpResponse> Function(), String)>[
      (
        '400 키 오류',
        () async => GeminiHttpResponse(
            400,
            jsonEncode({
              'error': {
                'message': 'API key not valid. Please pass a valid API key.'
              }
            })),
        'HTTP 400'
      ),
      (
        '403 권한',
        () async => GeminiHttpResponse(
            403,
            jsonEncode({
              'error': {'message': 'Permission denied'}
            })),
        'HTTP 403'
      ),
      (
        '404 모델',
        () async => GeminiHttpResponse(
            404,
            jsonEncode({
              'error': {'message': 'models/x is not found'}
            })),
        'HTTP 404'
      ),
      (
        '429 제한',
        () async => GeminiHttpResponse(
            429,
            jsonEncode({
              'error': {
                'details': [
                  {
                    '@type': 'type.googleapis.com/google.rpc.RetryInfo',
                    'retryDelay': '30s'
                  }
                ]
              }
            })),
        '초 뒤 다시'
      ),
      ('503', () async => const GeminiHttpResponse(503, ''), 'HTTP 503'),
      (
        '타임아웃',
        () async =>
            throw const OnDemandFailure(OnDemandErrorCode.network, '시간 초과'),
        '시간 초과'
      ),
      (
        'JSON 파싱 실패',
        () async => const GeminiHttpResponse(200, '<html>oops</html>'),
        '응답을 읽지 못했어요'
      ),
    ]) {
      testWidgets('$name → 시트 문구 · 스낵바 · 진단 기록', (t) async {
        await t.runAsync(useGemini);
        fakeGemini(answer);
        final s = await session(t);
        await openSheet(t, s);
        await press(t, 'mt-ondemand-4');
        expect(calls, hasLength(1));
        expect(statusText(want), findsOneWidget);
        expect(find.byType(SnackBar), findsOneWidget);
        expect(log.entries.where((e) => e.isError), isNotEmpty);
        // 실패는 캐시에 남지 않아요
        expect(s.pageFor(4), isNull);
      });
    }

    testWidgets('그림을 못 읽으면 호출 없이 이유', (t) async {
      await t.runAsync(useGemini);
      fakeGemini(() async => GeminiHttpResponse(200, _ok(1)));
      final s = await session(t);
      await openSheet(t, s, loadImage: (_) async => throw StateError('읽기 실패'));
      await press(t, 'mt-ondemand-4');
      expect(calls, isEmpty);
      expect(statusText('그림을 읽지 못했어요'), findsOneWidget);
    });
  });
}
