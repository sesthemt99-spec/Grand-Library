/// 소설 텍스트 번역 엔진 (Gemini `generateContent`, JSON 스키마 응답).
/// - 만화 번역의 Gemini 키 · 모델 · HTTP(허용 주소만) · 키 정리를 그대로 써요
/// - 청크의 단위(문단 · 조각)마다 번호 i를 붙여 보내고, 같은 개수 · 같은 번호로 돌려받아요.
///   개수가 다르거나 빠지거나 빈 번역이 있으면 [NovelFailCode.mismatch]로 실패 (저장하지 않고 재시도)
/// - 429는 `RetryInfo.retryDelay` → `Retry-After` 순으로 쉬는 시간을 알려 주고, 둘 다 없으면 null
///   (큐가 지수 백오프 + 지터로 정해요)
library;

import 'dart:convert';

import '../manga_translation/gemini_translator.dart'
    show
        GeminiHttpResponse,
        GeminiPost,
        cleanApiKey,
        defaultGeminiModel,
        defaultGeminiPost,
        isValidGeminiModel;
import '../manga_translation/ondemand_translator.dart' show OnDemandFailure;
import 'chunker.dart';

enum NovelFailCode {
  keyMissing('API 키 없음'),
  rateLimited('요청 한도 (429)'),
  rejected('요청 거절'),
  network('네트워크'),
  badResponse('응답 형식'),
  mismatch('문단 수 불일치 · 누락'),
  failed('실패');

  final String label;
  const NovelFailCode(this.label);
}

class NovelTranslateFailure implements Exception {
  final NovelFailCode code;
  final String detail;

  /// 429일 때 서버가 알려 준 쉬는 시간 (없으면 null)
  final Duration? retryAfter;
  const NovelTranslateFailure(this.code, [this.detail = '', this.retryAfter]);

  @override
  String toString() => '${code.label}${detail.isEmpty ? '' : ': $detail'}';
}

class NovelTranslateRequest {
  final List<NovelUnit> units;

  /// 직전 문맥 요약 (앞 청크 번역의 끝부분)
  final String context;
  final Map<String, String> glossary;
  final String chapterTitle;
  const NovelTranslateRequest(this.units,
      {this.context = '', this.glossary = const {}, this.chapterTitle = ''});
}

class NovelTranslateResult {
  /// 단위마다 번역 (요청 순서 그대로)
  final List<String> texts;
  final int promptTokens;
  final int outputTokens;
  const NovelTranslateResult(this.texts,
      {this.promptTokens = 0, this.outputTokens = 0});
}

abstract class NovelTextTranslator {
  String get model;
  bool get isConfigured;
  Future<NovelTranslateResult> translate(NovelTranslateRequest r);
}

const Map<String, Object> novelResponseSchema = {
  'type': 'OBJECT',
  'properties': {
    'items': {
      'type': 'ARRAY',
      'items': {
        'type': 'OBJECT',
        'properties': {
          'i': {'type': 'INTEGER', 'description': '입력 단위 번호 그대로'},
          'ko': {'type': 'STRING', 'description': '한국어 번역'},
        },
        'required': ['i', 'ko'],
        'propertyOrdering': ['i', 'ko'],
      },
    },
  },
  'required': ['items'],
};

String novelPrompt(NovelTranslateRequest r) {
  final terms = [
    for (final e in r.glossary.entries.take(300)) '- ${e.key} → ${e.value}'
  ].join('\n');
  final input = jsonEncode([
    for (final (k, u) in r.units.indexed) {'i': k, 'text': u.text}
  ]);
  return '''
소설 본문을 자연스러운 한국어로 번역해 주세요.
규칙:
- 입력 항목마다 정확히 하나씩, 같은 번호 i로 돌려주세요 (합치거나 나누거나 빼지 않기). 항목 수: ${r.units.length}
- 대사 따옴표(「」『』“”"" ‘’ 등)는 같은 종류 그대로, 항목 안의 줄바꿈 수도 그대로 두세요
- 각주 · 인용 표시([1], (1), *, ※, †, > 등)는 위치 그대로 남기세요
- 이미 한국어인 항목은 그대로 돌려주세요
- 설명 · 주석을 덧붙이지 마세요
${r.chapterTitle.isEmpty ? '' : '\n장 제목: ${r.chapterTitle}'}
${r.context.isEmpty ? '' : '\n직전 문맥 (번역됨, 참고만):\n${r.context}'}
${terms.isEmpty ? '' : '\n용어집 (고유명사는 반드시 이대로):\n$terms'}

입력(JSON):
$input
'''
      .trim();
}

/// 모델이 준 JSON → 단위마다 번역. 개수 · 번호 · 빈 번역을 검사해요
List<String> parseNovelItems(String text, int expected) {
  var t = text.trim();
  final fence = RegExp(r'^```(?:json)?\s*([\s\S]*?)\s*```$').firstMatch(t);
  if (fence != null) t = fence.group(1)!.trim();
  final Object? j;
  try {
    j = jsonDecode(t);
  } on FormatException {
    throw const NovelTranslateFailure(
        NovelFailCode.badResponse, '번역 JSON을 읽지 못했어요');
  }
  final raw = j is List ? j : (j is Map ? j['items'] : null);
  if (raw is! List) {
    throw const NovelTranslateFailure(NovelFailCode.badResponse, 'items가 없어요');
  }
  if (raw.length != expected) {
    throw NovelTranslateFailure(
        NovelFailCode.mismatch, '항목 ${raw.length}개 (원문 $expected개)');
  }
  final out = List<String?>.filled(expected, null);
  for (final (k, e) in raw.indexed) {
    if (e is! Map) {
      throw const NovelTranslateFailure(NovelFailCode.badResponse, '항목 형식');
    }
    final i = e['i'] is int ? e['i'] as int : int.tryParse('${e['i']}') ?? k;
    final ko = '${e['ko'] ?? ''}';
    if (i < 0 || i >= expected || out[i] != null) {
      throw NovelTranslateFailure(NovelFailCode.mismatch, '번호 $i가 어긋나요');
    }
    if (ko.trim().isEmpty) {
      throw NovelTranslateFailure(NovelFailCode.mismatch, '$i번 번역이 비었어요');
    }
    out[i] = ko.trim();
  }
  return [for (final s in out) s!];
}

/// 429 응답의 쉬는 시간: RetryInfo.retryDelay → Retry-After(초) → 없음(null)
Duration? novelRetryAfter(GeminiHttpResponse r) {
  try {
    final d = jsonDecode(r.body);
    final err = d is Map ? d['error'] : null;
    final details = err is Map ? err['details'] : null;
    for (final x in details is List ? details : const []) {
      if (x is Map && '${x['@type']}'.endsWith('RetryInfo')) {
        final m =
            RegExp(r'^(\d+(?:\.\d+)?)s$').firstMatch('${x['retryDelay']}');
        if (m != null) {
          return Duration(
              milliseconds: (double.parse(m.group(1)!) * 1000).ceil());
        }
      }
    }
  } catch (_) {}
  final ra = int.tryParse((r.headers['retry-after'] ?? '').trim());
  if (ra != null && ra > 0) return Duration(seconds: ra);
  return null;
}

class GeminiNovelTranslator implements NovelTextTranslator {
  final String apiKey;
  @override
  final String model;
  final GeminiPost post;
  final Uri base;

  GeminiNovelTranslator({
    required String apiKey,
    String model = defaultGeminiModel,
    GeminiPost? post,
    Uri? base,
  })  : apiKey = cleanApiKey(apiKey),
        model = model.trim().isEmpty ? defaultGeminiModel : model.trim(),
        post = post ?? defaultGeminiPost,
        base = base ??
            Uri.parse('https://generativelanguage.googleapis.com/v1beta/');

  @override
  bool get isConfigured => apiKey.isNotEmpty && isValidGeminiModel(model);

  Map<String, Object> requestBody(NovelTranslateRequest r) => {
        'contents': [
          {
            'role': 'user',
            'parts': [
              {'text': novelPrompt(r)}
            ],
          }
        ],
        'generationConfig': {
          'responseMimeType': 'application/json',
          'responseSchema': novelResponseSchema,
          'temperature': 0.3,
        },
      };

  @override
  Future<NovelTranslateResult> translate(NovelTranslateRequest r) async {
    if (apiKey.isEmpty) {
      throw const NovelTranslateFailure(NovelFailCode.keyMissing);
    }
    if (!isValidGeminiModel(model)) {
      throw const NovelTranslateFailure(NovelFailCode.rejected, '모델 ID 형식');
    }
    final uri =
        base.resolve('models/${Uri.encodeComponent(model)}:generateContent');
    final GeminiHttpResponse res;
    try {
      res = await post(
        uri,
        {
          'content-type': 'application/json; charset=utf-8',
          'x-goog-api-key': apiKey,
        },
        jsonEncode(requestBody(r)),
      );
    } on OnDemandFailure catch (e) {
      throw NovelTranslateFailure(NovelFailCode.network, e.detail);
    }
    switch (res.status) {
      case 200:
        return _parse(res.body, r.units.length);
      case 429:
        throw NovelTranslateFailure(
            NovelFailCode.rateLimited, 'HTTP 429', novelRetryAfter(res));
      case 400:
      case 401:
      case 403:
      case 404:
        throw NovelTranslateFailure(
            NovelFailCode.rejected, 'HTTP ${res.status}');
      default:
        throw NovelTranslateFailure(NovelFailCode.failed, 'HTTP ${res.status}');
    }
  }

  static NovelTranslateResult _parse(String body, int expected) {
    final Object? data;
    try {
      data = jsonDecode(body);
    } on FormatException {
      throw const NovelTranslateFailure(
          NovelFailCode.badResponse, '응답이 JSON이 아니에요');
    }
    if (data is! Map) {
      throw const NovelTranslateFailure(NovelFailCode.badResponse, '응답 형식');
    }
    final block = (data['promptFeedback'] as Map?)?['blockReason'];
    if (block != null) {
      throw NovelTranslateFailure(NovelFailCode.badResponse, '차단됨: $block');
    }
    final cands = data['candidates'];
    if (cands is! List || cands.isEmpty) {
      throw const NovelTranslateFailure(NovelFailCode.badResponse, '빈 응답');
    }
    final cand = (cands.first as Map).cast<String, dynamic>();
    final parts = (cand['content'] as Map?)?['parts'] as List? ?? const [];
    final text = [
      for (final p in parts)
        if (p is Map && p['text'] is String && p['thought'] != true)
          p['text'] as String
    ].join();
    if (text.trim().isEmpty) {
      throw NovelTranslateFailure(
          NovelFailCode.badResponse, '${cand['finishReason'] ?? '빈 응답'}');
    }
    final usage = data['usageMetadata'];
    int tok(String k) => usage is Map && usage[k] is int ? usage[k] as int : 0;
    return NovelTranslateResult(parseNovelItems(text, expected),
        promptTokens: tok('promptTokenCount'),
        outputTokens: tok('candidatesTokenCount'));
  }
}

/// 엔진이 없을 때 (키 없음)
class UnconfiguredNovelTranslator implements NovelTextTranslator {
  const UnconfiguredNovelTranslator();
  @override
  String get model => '';
  @override
  bool get isConfigured => false;
  @override
  Future<NovelTranslateResult> translate(NovelTranslateRequest r) async =>
      throw const NovelTranslateFailure(NovelFailCode.keyMissing);
}
