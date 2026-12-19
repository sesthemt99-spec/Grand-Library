import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/features/manga_translation/gemini_translator.dart';
import 'package:toonhub/features/manga_translation/models.dart';
import 'package:toonhub/features/manga_translation/ondemand_translator.dart';
import 'package:toonhub/features/manga_translation/translation_settings.dart';
import 'package:toonhub/reader/library_store.dart';
import 'package:toonhub/reader/reader_settings.dart';

final _jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 0xFF, 0xD9]);
const _ref = ChapterRef('다크 개더링', 84);

String _okBody(Object linesJson, {bool fenced = false}) {
  final text = jsonEncode(linesJson);
  return jsonEncode({
    'candidates': [
      {
        'content': {
          'parts': [
            {'text': fenced ? '```json\n$text\n```' : text}
          ]
        },
        'finishReason': 'STOP'
      }
    ]
  });
}

void main() {
  group('응답 파싱 · 폴백', () {
    test('box_2d 0~1000 → 0~1, 원문 · 번역 · 비고 · 종류', () {
      final pt = parseGeminiResponse(
          _okBody({
            'lines': [
              {
                'id': 'a1',
                'src': 'Hurry!',
                'ko': '서둘러!',
                'note': '',
                'kind': 'speech',
                'box_2d': [100, 200, 300, 500]
              },
              {
                'src': 'BAM',
                'ko': '쾅',
                'note': '효과음',
                'kind': 'sfx',
                'box_2d': [600, 50, 700, 150]
              },
            ]
          }),
          page: 7);
      expect(pt.lines, hasLength(2));
      final a = pt.lines.first;
      expect(a.box, const NormBox(0.1, 0.2, 0.3, 0.5));
      expect(a.ko, '서둘러!');
      expect(pt.lines[1].id, 'od-p07-02'); // id 없으면 붙여요
      expect(pt.lines[1].isSfx, isTrue);
      expect(pt.hasBoxes, isTrue);
    });

    test('```json 울타리 · 맨 바깥 배열 · 정규화 0~1 상자도 받아요', () {
      final pt = parseGeminiResponse(
          _okBody([
            {
              'src': 'x',
              'ko': '엑스',
              'box_2d': [0.1, 0.1, 0.2, 0.4]
            }
          ], fenced: true),
          page: 1);
      expect(pt.lines.single.box, const NormBox(0.1, 0.1, 0.2, 0.4));
    });

    test('틀린 좌표는 그 줄만 좌표 없이 (패널 폴백) · 빈 줄은 버려요', () {
      final pt = parseGeminiResponse(
          _okBody({
            'lines': [
              {
                'src': 'a',
                'ko': '가',
                'box_2d': [300, 100, 200, 400]
              }, // ymax < ymin
              {
                'src': 'b',
                'ko': '나',
                'box_2d': [10, 20, 30]
              }, // 3개
              {
                'src': 'c',
                'ko': '다',
                'box_2d': [10, 20, 3000, 40]
              }, // 범위 밖
              {'src': '', 'ko': ''},
            ]
          }),
          page: 2);
      expect(pt.lines, hasLength(3));
      expect(pt.lines.every((l) => l.box == null), isTrue);
      expect(pt.hasBoxes, isFalse);
    });

    test('글자 없음 · 차단 · JSON 아님', () {
      expect(parseGeminiResponse(_okBody({'lines': []}), page: 1).note,
          contains('찾지 못했'));
      expect(
          () => parseGeminiResponse(
              jsonEncode({
                'promptFeedback': {'blockReason': 'SAFETY'}
              }),
              page: 1),
          throwsA(isA<OnDemandFailure>()
              .having((e) => e.code, 'c', OnDemandErrorCode.engineFailed)));
      expect(
          () => parseGeminiResponse(
              jsonEncode({
                'candidates': [
                  {
                    'content': {
                      'parts': [
                        {'text': '죄송해요'}
                      ]
                    }
                  }
                ]
              }),
              page: 1),
          throwsA(isA<OnDemandFailure>()));
    });

    test('NormBox 여러 모양', () {
      expect(NormBox.tryParse({'x': 0.1, 'y': 0.2, 'w': 0.3, 'h': 0.1}),
          const NormBox(0.2, 0.1, 0.30000000000000004, 0.4));
      expect(
          NormBox.tryParse(
              {'ymin': 100, 'xmin': 100, 'ymax': 200, 'xmax': 300}),
          const NormBox(0.1, 0.1, 0.2, 0.3));
      expect(NormBox.tryParse('nope'), isNull);
      expect(NormBox.tryParse([0, 0, 0, 0]), isNull);
      // out/ · meta/ 줄에 box가 있으면 그대로 읽혀요
      final l = TranslationLine.fromJson({
        'id': 'p01-01',
        'src': 's',
        'ko': 'k',
        'box': [0.1, 0.1, 0.2, 0.2]
      });
      expect(l.box, isNotNull);
      expect(TranslationLine.fromJson(l.toJson()).box, l.box);
    });
  });

  group('요청 · HTTP', () {
    late List<({Uri uri, Map<String, String> headers, String body})> sent;
    GeminiPost answer(GeminiHttpResponse r) => (uri, headers, body) async {
          sent.add((uri: uri, headers: headers, body: body));
          return r;
        };
    setUp(() => sent = []);

    test('generateContent · 키는 헤더로만 · 그림 inlineData · JSON 스키마', () async {
      final g = GeminiTranslator(
          apiKey: ' AIza Test\nKey ',
          model: 'gemini-3.5-flash-lite',
          post: answer(GeminiHttpResponse(
              200,
              _okBody({
                'lines': [
                  {
                    'src': 'Hi',
                    'ko': '안녕',
                    'box_2d': [1, 2, 3, 4]
                  }
                ]
              }))));
      expect(g.apiKey, 'AIzaTestKey'); // 공백 · 줄바꿈 제거
      final pt = await g.translatePage(OnDemandRequest(
          ref: _ref,
          page: 3,
          image: _jpeg,
          rawFile: '3.jpg',
          glossary: Glossary.fromJson({
            'terms': [
              {'src': 'onmyoji', 'ko': '음양사'}
            ]
          })));
      expect(pt.status, statusOnDemand);
      expect(pt.rawFile, '3.jpg');
      final req = sent.single;
      expect(req.uri.toString(),
          'https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent');
      expect(req.uri.queryParameters, isEmpty); // 주소에 키 없음
      expect(req.headers['x-goog-api-key'], 'AIzaTestKey');
      final body = jsonDecode(req.body) as Map;
      final parts = (body['contents'] as List).first['parts'] as List;
      expect(parts.first['inlineData']['mimeType'], 'image/jpeg');
      expect(base64Decode(parts.first['inlineData']['data']), _jpeg);
      expect(parts[1]['text'], contains('onmyoji → 음양사'));
      expect(body['generationConfig']['responseMimeType'], 'application/json');
      expect(jsonEncode(body['generationConfig']['responseSchema']),
          contains('box_2d'));
    });

    test('429: RetryInfo.retryDelay → retryAt, 없으면 Retry-After, 그것도 없으면 60초',
        () async {
      final now = DateTime.utc(2026, 12, 20, 2);
      Future<OnDemandFailure> failureOf(GeminiHttpResponse r) async {
        final g =
            GeminiTranslator(apiKey: 'k', post: answer(r), now: () => now);
        try {
          await g
              .translatePage(OnDemandRequest(ref: _ref, page: 1, image: _jpeg));
        } on OnDemandFailure catch (e) {
          return e;
        }
        throw TestFailure('예외가 없어요');
      }

      final a = await failureOf(GeminiHttpResponse(
          429,
          jsonEncode({
            'error': {
              'code': 429,
              'status': 'RESOURCE_EXHAUSTED',
              'details': [
                {
                  '@type': 'type.googleapis.com/google.rpc.RetryInfo',
                  'retryDelay': '31s'
                }
              ]
            }
          })));
      expect(a.code, OnDemandErrorCode.rateLimited);
      expect(a.retryAt, now.add(const Duration(seconds: 31)));
      expect(a.userMessage(now), contains('31초'));
      final b = await failureOf(
          const GeminiHttpResponse(429, '{}', {'retry-after': '12'}));
      expect(b.retryAt, now.add(const Duration(seconds: 12)));
      final c = await failureOf(const GeminiHttpResponse(429, 'not json'));
      expect(c.retryAt, now.add(const Duration(seconds: 60)));
    });

    test('400 · 403 · 404 → 키 · 모델 확인, 500 → 실패, 키 없음 · 모델 틀림 → 미설정', () async {
      for (final st in [400, 403, 404]) {
        final g = GeminiTranslator(
            apiKey: 'k',
            post: answer(GeminiHttpResponse(
                st,
                jsonEncode({
                  'error': {'message': 'API key not valid'}
                }))));
        await expectLater(
            g.translatePage(OnDemandRequest(ref: _ref, page: 1, image: _jpeg)),
            throwsA(isA<OnDemandFailure>()
                .having((e) => e.code, 'c', OnDemandErrorCode.engineRejected)
                .having((e) => e.detail, 'd', contains('API key not valid'))));
      }
      final g5 = GeminiTranslator(
          apiKey: 'k', post: answer(const GeminiHttpResponse(503, '')));
      await expectLater(
          g5.translatePage(OnDemandRequest(ref: _ref, page: 1, image: _jpeg)),
          throwsA(isA<OnDemandFailure>()
              .having((e) => e.code, 'c', OnDemandErrorCode.engineFailed)));
      expect(GeminiTranslator(apiKey: '  ').isConfigured, isFalse);
      expect(GeminiTranslator(apiKey: 'k', model: 'models/../x').isConfigured,
          isFalse);
      // 그림이 아니면 보내지 않아요
      sent.clear();
      final g = GeminiTranslator(
          apiKey: 'k', post: answer(const GeminiHttpResponse(200, '')));
      await expectLater(
          g.translatePage(OnDemandRequest(
              ref: _ref, page: 1, image: Uint8List.fromList([1, 2, 3]))),
          throwsA(isA<OnDemandFailure>()
              .having((e) => e.code, 'c', OnDemandErrorCode.noImage)));
      expect(sent, isEmpty);
    });

    test('기본 HTTP는 generativelanguage.googleapis.com 말고는 보내지 않아요', () async {
      await expectLater(
          defaultGeminiPost(Uri.parse('https://example.com/x'), {}, '{}'),
          throwsA(isA<OnDemandFailure>()));
    });
  });

  group('서비스: 429 쉬기 · 기기 캐시만', () {
    test('429 뒤에는 retryAt까지 엔진을 부르지 않아요', () async {
      final tmp = Directory.systemTemp.createTempSync('gem_cool');
      addTearDown(() => tmp.deleteSync(recursive: true));
      var now = DateTime.utc(2026, 12, 20, 2);
      var calls = 0;
      final g = GeminiTranslator(
          apiKey: 'k',
          now: () => now,
          post: (u, h, b) async {
            calls++;
            return calls == 1
                ? GeminiHttpResponse(
                    429,
                    jsonEncode({
                      'error': {
                        'details': [
                          {
                            '@type': 'type.googleapis.com/google.rpc.RetryInfo',
                            'retryDelay': '20s'
                          }
                        ]
                      }
                    }))
                : GeminiHttpResponse(
                    200,
                    _okBody({
                      'lines': [
                        {
                          'src': 'a',
                          'ko': '가',
                          'box_2d': [1, 1, 50, 50]
                        }
                      ]
                    }));
          });
      final s = OnDemandService(
          cacheRoot: tmp.path,
          translator: g,
          isEnabled: () => true,
          now: () => now);
      Future<Uint8List?> img() async => _jpeg;
      await expectLater(
          s.request(ref: _ref, page: 1, loadImage: img),
          throwsA(isA<OnDemandFailure>()
              .having((e) => e.code, 'c', OnDemandErrorCode.rateLimited)));
      now = now.add(const Duration(seconds: 10));
      await expectLater(
          s.request(ref: _ref, page: 1, loadImage: img),
          throwsA(isA<OnDemandFailure>()
              .having((e) => e.code, 'c', OnDemandErrorCode.rateLimited)));
      expect(calls, 1); // 쉬는 동안은 부르지 않음
      now = now.add(const Duration(seconds: 11));
      final pt = await s.request(ref: _ref, page: 1, loadImage: img);
      expect(calls, 2);
      expect(pt.isOnDemand, isTrue);
      expect(pt.lines.single.box, isNotNull);
      // 기기 캐시에 좌표까지 저장
      final cached = await s.cached(_ref, 1);
      expect(cached!.lines.single.box, pt.lines.single.box);
      expect(File('${tmp.path}/ondemand_cache/다크_개더링_84_p1.json').existsSync(),
          isTrue);
    });
  });

  group('설정: 키 분리 · 공백 제거 · 백업 제외', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      TranslationSettings.instance.debugReset();
    });

    test('Gemini 키는 Drive 키와 따로, 공백을 지워 저장 · 엔진 선택 시에만 Gemini', () async {
      final t = TranslationSettings.instance;
      expect(t.buildTranslator(), isA<UnconfiguredTranslator>());
      await t.update((s) {
        s.driveApiKey = 'DRIVE-KEY';
        s.geminiApiKey = ' AIza Gemini \n';
        s.geminiModel = 'gemini-3.5-flash';
      });
      expect(t.buildTranslator(), isA<UnconfiguredTranslator>()); // 엔진 없음
      await t.update((s) => s.engine = OnDemandEngine.gemini);
      final g = t.buildTranslator() as GeminiTranslator;
      expect(g.apiKey, 'AIzaGemini');
      expect(g.model, 'gemini-3.5-flash');
      expect(identical(t.buildTranslator(), g), isTrue);
      final sp = await SharedPreferences.getInstance();
      expect(sp.getString('manga_translation:gemini_api_key'), 'AIzaGemini');
      expect(sp.getString('manga_translation:drive_api_key'), 'DRIVE-KEY');
      t.debugReset();
      await t.load();
      expect(t.engine, OnDemandEngine.gemini);
      expect(t.geminiApiKey, 'AIzaGemini');
      expect(t.overlayMode, TranslationOverlayMode.bubbles);

      await ReaderSettings.instance.load();
      await LibraryStore.instance.load();
      final backup = LibraryStore.instance.exportJson(webBookmarks: const []);
      expect(backup, isNot(contains('AIzaGemini')));
      expect(backup, isNot(contains('DRIVE-KEY')));
    });
  });
}
