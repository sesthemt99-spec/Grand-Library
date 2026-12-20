import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:toonhub/features/manga_translation/gemini_translator.dart';
import 'package:toonhub/features/novel_translation/chunker.dart';
import 'package:toonhub/features/novel_translation/novel_text_translator.dart';

String geminiOk(Object items, {Map<String, int>? usage}) => jsonEncode({
      'candidates': [
        {
          'content': {
            'parts': [
              {
                'text': jsonEncode({'items': items})
              }
            ]
          }
        }
      ],
      if (usage != null) 'usageMetadata': usage,
    });

void main() {
  group('청크 나누기', () {
    test('문단 경계 유지 · 상한을 넘으면 다음 청크로 · 빈 문단은 건너뜀', () {
      final paras = [for (var i = 0; i < 10; i++) '가' * 300]..insert(3, '  ');
      final cs = chunkParagraphs(paras, maxChars: 1000);
      expect(cs.length, 4); // 300 × 3 = 900, 넷째는 1200이라 넘김
      for (final c in cs) {
        expect(c.chars, lessThanOrEqualTo(1000));
        expect(c.units.every((u) => u.part == 0), isTrue);
      }
      // 모든 비어 있지 않은 문단이 한 번씩, 순서대로
      final seen = [
        for (final c in cs)
          for (final u in c.units) u.para
      ];
      expect(seen, [0, 1, 2, 4, 5, 6, 7, 8, 9, 10]);
      expect(cs.map((c) => c.index), [0, 1, 2, 3]);
    });

    test('긴 문단은 문장 끝에서 쪼개고 번역 뒤 다시 한 문단으로', () {
      final long = List.generate(30, (i) => '문장$i입니다.').join(' ');
      final units = splitLongParagraph(7, long, 60);
      expect(units.length, greaterThan(1));
      expect(units.every((u) => u.text.length <= 60), isTrue);
      expect(units.map((u) => u.part), List.generate(units.length, (i) => i));
      // 원문 복원: 이어 붙이면 그대로
      final back = assembleParagraphs([for (final u in units) (u, u.text)]);
      expect(back[7], long);
      // 문장 하나가 상한보다 길면 상한에서 잘라요
      final hard = splitLongParagraph(0, '가' * 130, 50);
      expect(hard.map((u) => u.text.length), [50, 50, 30]);
      expect(assembleParagraphs([for (final u in hard) (u, u.text)])[0],
          '가' * 130);
    });

    test('원문이 바뀌면 원문 해시가 달라요', () {
      final a = chunkParagraphs(['하나', '둘']).first.sourceHash;
      final b = chunkParagraphs(['하나', '둘!']).first.sourceHash;
      expect(a, isNot(b));
      expect(chunkParagraphs(['하나', '둘']).first.sourceHash, a);
    });
  });

  group('Gemini 텍스트 번역', () {
    final units = [
      const NovelUnit(0, '「待って！」'),
      const NovelUnit(1, '彼は言った。[1]\n二行目'),
    ];

    test('프롬프트: 개수 · 따옴표 · 줄바꿈 · 각주 보존, 문맥 요약 · 용어집', () {
      final p = novelPrompt(NovelTranslateRequest(units,
          context: '앞 화 끝 문장', glossary: {'アリス': '앨리스'}, chapterTitle: '1화'));
      expect(p, contains('항목 수: 2'));
      expect(p, contains('「」'));
      expect(p, contains('줄바꿈 수도 그대로'));
      expect(p, contains('[1]'));
      expect(p, contains('직전 문맥'));
      expect(p, contains('앞 화 끝 문장'));
      expect(p, contains('アリス → 앨리스'));
      expect(p, contains('"i":1'));
    });

    test('응답: 번호대로 · 토큰 수, 키는 헤더로만', () async {
      Map<String, String>? sent;
      Uri? uri;
      final g = GeminiNovelTranslator(
          apiKey: ' AIzaTEST_KEY_1234567890 ',
          model: 'gemini-3.5-flash-lite',
          post: (u, h, b) async {
            uri = u;
            sent = h;
            return GeminiHttpResponse(
                200,
                geminiOk([
                  {'i': 1, 'ko': '그는 말했다.[1]\n둘째 줄'},
                  {'i': 0, 'ko': '「기다려!」'},
                ], usage: {
                  'promptTokenCount': 120,
                  'candidatesTokenCount': 40
                }));
          });
      final r = await g.translate(NovelTranslateRequest(units));
      expect(r.texts, ['「기다려!」', '그는 말했다.[1]\n둘째 줄']);
      expect(r.promptTokens, 120);
      expect(r.outputTokens, 40);
      expect(sent!['x-goog-api-key'], 'AIzaTEST_KEY_1234567890');
      expect(uri.toString(), isNot(contains('AIza')));
    });

    test('개수 불일치 · 빈 번역 · 번호 중복은 mismatch (저장하지 않고 재시도)', () {
      expect(
          () => parseNovelItems(
              jsonEncode({
                'items': [
                  {'i': 0, 'ko': 'a'}
                ]
              }),
              2),
          throwsA(isA<NovelTranslateFailure>()
              .having((e) => e.code, 'code', NovelFailCode.mismatch)));
      expect(
          () => parseNovelItems(
              jsonEncode({
                'items': [
                  {'i': 0, 'ko': 'a'},
                  {'i': 1, 'ko': '  '}
                ]
              }),
              2),
          throwsA(isA<NovelTranslateFailure>()
              .having((e) => e.code, 'code', NovelFailCode.mismatch)));
      expect(
          () => parseNovelItems(
              jsonEncode({
                'items': [
                  {'i': 0, 'ko': 'a'},
                  {'i': 0, 'ko': 'b'}
                ]
              }),
              2),
          throwsA(isA<NovelTranslateFailure>()
              .having((e) => e.code, 'code', NovelFailCode.mismatch)));
      expect(() => parseNovelItems('not json', 1),
          throwsA(isA<NovelTranslateFailure>()));
    });

    Future<NovelTranslateFailure> failure(GeminiHttpResponse res,
        {String key = 'k'}) async {
      final g =
          GeminiNovelTranslator(apiKey: key, post: (_, __, ___) async => res);
      try {
        await g.translate(NovelTranslateRequest(units));
      } on NovelTranslateFailure catch (e) {
        return e;
      }
      throw TestFailure('실패해야 해요');
    }

    test('429: Retry-After · RetryInfo · 둘 다 없으면 null(백오프)', () async {
      final a = await failure(
          const GeminiHttpResponse(429, '{}', {'retry-after': '17'}));
      expect(a.code, NovelFailCode.rateLimited);
      expect(a.retryAfter, const Duration(seconds: 17));
      final b = await failure(GeminiHttpResponse(
          429,
          jsonEncode({
            'error': {
              'details': [
                {
                  '@type': 'type.googleapis.com/google.rpc.RetryInfo',
                  'retryDelay': '2.5s'
                }
              ]
            }
          })));
      expect(b.retryAfter, const Duration(milliseconds: 2500));
      final c = await failure(const GeminiHttpResponse(429, '{}'));
      expect(c.retryAfter, isNull);
      expect((await failure(const GeminiHttpResponse(403, '{}'))).code,
          NovelFailCode.rejected);
      expect((await failure(const GeminiHttpResponse(500, '{}'))).code,
          NovelFailCode.failed);
      expect((await failure(const GeminiHttpResponse(200, '{}'), key: '')).code,
          NovelFailCode.keyMissing);
    });
  });
}
