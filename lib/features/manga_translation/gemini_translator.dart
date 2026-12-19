/// 실시간 보조 번역 엔진: Google AI Studio의 Gemini API (멀티모달 · Structured Output).
///
/// - 현재 쪽 그림 1장을 `generateContent`로 보내고, JSON 스키마로 말풍선마다
///   원문(src) · 번역(ko) · 비고(note) · 종류(kind) · 위치(box_2d: [ymin, xmin, ymax, xmax], 0~1000)를 받아요
/// - 키는 `x-goog-api-key` 헤더로만 보내요 (주소에 넣지 않음)
/// - 429(무료 등급 속도 제한)는 `RetryInfo.retryDelay` → `Retry-After` → 60초 순으로 쉬는 시간을 정해
///   [OnDemandErrorCode.rateLimited]로 알려요. 서비스가 그때까지 다시 부르지 않아요
/// - 응답의 좌표가 틀리면 그 줄만 좌표 없이(패널로) 남겨요
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'models.dart';
import 'ondemand_translator.dart';
import 'translation_log.dart';

/// 무료 등급에서 쓰기 좋은 Flash · Flash-Lite 계열 (직접 입력도 돼요)
const List<String> geminiModelSuggestions = [
  'gemini-3.5-flash-lite',
  'gemini-3.5-flash',
];
const String defaultGeminiModel = 'gemini-3.5-flash-lite';

/// 모델 ID 형식 (경로에 들어가므로 글자 · 숫자 · . _ - 만)
bool isValidGeminiModel(String m) =>
    RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{1,80}$').hasMatch(m);

/// 붙여 넣은 키의 공백 · 줄바꿈 · 따옴표를 지워요
String cleanApiKey(String raw) => raw.replaceAll(RegExp(r'''[\s"'`]'''), '');

class GeminiHttpResponse {
  final int status;
  final String body;
  final Map<String, String> headers;
  const GeminiHttpResponse(this.status, this.body, [this.headers = const {}]);
}

typedef GeminiPost = Future<GeminiHttpResponse> Function(
    Uri uri, Map<String, String> headers, String body);

/// 기본 HTTP: generativelanguage.googleapis.com 으로만 POST
Future<GeminiHttpResponse> defaultGeminiPost(
    Uri uri, Map<String, String> headers, String body) async {
  if (uri.scheme != 'https' ||
      uri.host != 'generativelanguage.googleapis.com') {
    throw const OnDemandFailure(OnDemandErrorCode.engineFailed, '허용하지 않는 주소');
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final req = await client.postUrl(uri).timeout(const Duration(seconds: 20));
    headers.forEach(req.headers.set);
    req.add(utf8.encode(body));
    final res = await req.close().timeout(const Duration(seconds: 90));
    final text = await res
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 90));
    final h = <String, String>{};
    res.headers.forEach((k, v) => h[k.toLowerCase()] = v.join(','));
    return GeminiHttpResponse(res.statusCode, text, h);
  } on TimeoutException {
    throw const OnDemandFailure(OnDemandErrorCode.network, '시간 초과');
  } on SocketException catch (e) {
    throw OnDemandFailure(OnDemandErrorCode.network, e.message);
  } on HandshakeException catch (e) {
    throw OnDemandFailure(OnDemandErrorCode.network, e.message);
  } on HttpException catch (e) {
    throw OnDemandFailure(OnDemandErrorCode.network, e.message);
  } finally {
    client.close(force: true);
  }
}

/// 그림 바이트의 MIME (모르면 null)
String? sniffImageMime(Uint8List b) {
  bool at(int i, List<int> sig) =>
      b.length >= i + sig.length &&
      [for (var k = 0; k < sig.length; k++) b[i + k] == sig[k]].every((x) => x);
  if (at(0, [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
  if (at(0, [0x89, 0x50, 0x4E, 0x47])) return 'image/png';
  if (at(0, [0x52, 0x49, 0x46, 0x46]) && at(8, [0x57, 0x45, 0x42, 0x50])) {
    return 'image/webp';
  }
  if (at(0, [0x47, 0x49, 0x46, 0x38])) return 'image/gif';
  if (at(4, [0x66, 0x74, 0x79, 0x70])) return 'image/heic';
  return null;
}

/// 그림 1장 최대 크기 (인라인 전송)
const int geminiMaxImageBytes = 15 * 1024 * 1024;

/// Structured Output 스키마 (OpenAPI 부분집합)
const Map<String, Object> geminiResponseSchema = {
  'type': 'OBJECT',
  'properties': {
    'lines': {
      'type': 'ARRAY',
      'items': {
        'type': 'OBJECT',
        'properties': {
          'id': {'type': 'STRING'},
          'src': {'type': 'STRING', 'description': '원문 그대로'},
          'ko': {'type': 'STRING', 'description': '자연스러운 한국어 번역'},
          'note': {
            'type': 'STRING',
            'description': '비고 (불확실 · 역주 · 효과음 설명), 없으면 빈 문자열'
          },
          'kind': {
            'type': 'STRING',
            'description': 'speech · thought · narration · sfx · sign 중 하나',
          },
          'box_2d': {
            'type': 'ARRAY',
            'items': {'type': 'INTEGER'},
            'description': '[ymin, xmin, ymax, xmax], 그림 기준 0~1000',
          },
        },
        'required': ['src', 'ko', 'box_2d'],
        'propertyOrdering': ['id', 'src', 'ko', 'note', 'kind', 'box_2d'],
      },
    },
  },
  'required': ['lines'],
};

String geminiPrompt(OnDemandRequest r) {
  final g = r.glossary;
  final terms = g == null
      ? ''
      : [
          for (final t in g.terms.take(200))
            '- ${t.src} → ${t.ko}${t.note.isEmpty ? '' : ' (${t.note})'}'
        ].join('\n');
  final rules = g == null
      ? ''
      : [for (final e in g.rules.entries) '- ${e.key}: ${e.value}'].join('\n');
  return '''
이 만화 한 쪽의 모든 글자(말풍선 대사, 생각, 나레이션 상자, 효과음, 간판·표지)를 찾아 한국어로 번역해 주세요.
- 읽는 순서대로 나열하고, 각 줄의 위치를 box_2d [ymin, xmin, ymax, xmax] (그림 기준 0~1000 정규화)로 주세요. 상자는 말풍선 · 글자 영역을 감싸야 해요.
- src에는 원문을 그대로, ko에는 자연스러운 한국어를 넣어요. 읽기 어렵거나 불확실하면 note에 [확인필요]라고 적어요.
- 효과음은 kind를 sfx로, 문맥에 맞는 한국어 의성·의태어로 옮겨요.
- 글자가 없으면 lines를 빈 배열로 주세요.
${terms.isEmpty ? '' : '\n용어집 (반드시 이대로):\n$terms'}
${rules.isEmpty ? '' : '\n규칙:\n$rules'}
'''
      .trim();
}

/// 응답 본문 → 한 쪽 번역 (status는 서비스가 ondemand로 바꿔요)
PageTranslation parseGeminiResponse(String body, {required int page}) {
  final Object? data;
  try {
    data = jsonDecode(body);
  } on FormatException {
    throw const OnDemandFailure(
        OnDemandErrorCode.badResponse, '응답이 JSON이 아니에요');
  }
  if (data is! Map) {
    throw const OnDemandFailure(OnDemandErrorCode.badResponse, '응답 형식');
  }
  final block = (data['promptFeedback'] as Map?)?['blockReason'];
  if (block != null) {
    throw OnDemandFailure(OnDemandErrorCode.badResponse, '차단됨: $block');
  }
  final cands = data['candidates'];
  if (cands is! List || cands.isEmpty) {
    throw const OnDemandFailure(OnDemandErrorCode.badResponse, '응답 후보가 없어요');
  }
  final cand = (cands.first as Map).cast<String, dynamic>();
  final parts = (cand['content'] as Map?)?['parts'] as List? ?? const [];
  final text = [
    for (final p in parts)
      if (p is Map && p['text'] is String && p['thought'] != true)
        p['text'] as String
  ].join();
  if (text.trim().isEmpty) {
    final reason = cand['finishReason'] ?? '빈 응답';
    throw OnDemandFailure(OnDemandErrorCode.badResponse, '$reason');
  }
  return parseGeminiLines(text, page: page);
}

/// 모델이 준 JSON 글 → 줄들. ```json 울타리 · 맨 바깥 배열도 받아요
PageTranslation parseGeminiLines(String text, {required int page}) {
  var t = text.trim();
  final fence = RegExp(r'^```(?:json)?\s*([\s\S]*?)\s*```$').firstMatch(t);
  if (fence != null) t = fence.group(1)!.trim();
  final Object? j;
  try {
    j = jsonDecode(t);
  } on FormatException {
    throw const OnDemandFailure(
        OnDemandErrorCode.badResponse, '번역 JSON을 읽지 못했어요');
  }
  final raw = j is List ? j : (j is Map ? j['lines'] : null);
  if (raw is! List) {
    throw const OnDemandFailure(OnDemandErrorCode.badResponse, 'lines가 없어요');
  }
  final lines = <TranslationLine>[];
  var n = 0;
  for (final e in raw) {
    if (e is! Map) continue;
    final m = e.cast<String, dynamic>();
    final ko = '${m['ko'] ?? ''}'.trim(), src = '${m['src'] ?? ''}'.trim();
    if (ko.isEmpty && src.isEmpty) continue;
    n++;
    final id = '${m['id'] ?? ''}'.trim();
    lines.add(TranslationLine(
      id: id.isEmpty
          ? 'od-p${page.toString().padLeft(2, '0')}-${n.toString().padLeft(2, '0')}'
          : id,
      src: src,
      ko: ko.isEmpty ? src : ko,
      note: '${m['note'] ?? ''}'.trim(),
      kind: '${m['kind'] ?? ''}'.trim(),
      box: NormBox.tryParse(m['box_2d'] ?? m['box']),
    ));
  }
  return PageTranslation(
    page: page,
    lines: lines,
    note: lines.isEmpty ? '글자를 찾지 못했어요' : '',
  );
}

/// 429 응답에서 쉬는 시간: RetryInfo.retryDelay("31s", "1.5s") → Retry-After(초) → 60초
Duration geminiRetryDelay(GeminiHttpResponse r) {
  try {
    final d = jsonDecode(r.body);
    final err = d is Map ? d['error'] : null;
    final details = err is Map ? err['details'] : null;
    for (final x in details is List ? details : const []) {
      if (x is Map && '${x['@type']}'.endsWith('RetryInfo')) {
        final m =
            RegExp(r'^(\d+(?:\.\d+)?)s$').firstMatch('${x['retryDelay']}');
        if (m != null) {
          final ms = (double.parse(m.group(1)!) * 1000).ceil();
          return Duration(milliseconds: ms < 1000 ? 1000 : ms);
        }
      }
    }
  } catch (_) {}
  final ra = int.tryParse(r.headers['retry-after'] ?? '');
  if (ra != null && ra > 0) return Duration(seconds: ra);
  return const Duration(seconds: 60);
}

class GeminiTranslator implements OnDemandTranslator {
  final String apiKey;
  final String model;
  final GeminiPost post;
  final Uri base;
  final DateTime Function() now;

  GeminiTranslator({
    required String apiKey,
    String model = defaultGeminiModel,
    GeminiPost? post,
    Uri? base,
    DateTime Function()? now,
  })  : apiKey = cleanApiKey(apiKey),
        model = model.trim().isEmpty ? defaultGeminiModel : model.trim(),
        post = post ?? defaultGeminiPost,
        base = base ??
            Uri.parse('https://generativelanguage.googleapis.com/v1beta/'),
        now = now ?? DateTime.now;

  @override
  String get label => 'Gemini ($model)';

  @override
  bool get isConfigured => apiKey.isNotEmpty && isValidGeminiModel(model);

  Map<String, Object> requestBody(OnDemandRequest r, String mime) => {
        'contents': [
          {
            'role': 'user',
            'parts': [
              {
                'inlineData': {'mimeType': mime, 'data': base64Encode(r.image)}
              },
              {'text': geminiPrompt(r)},
            ],
          }
        ],
        'generationConfig': {
          'responseMimeType': 'application/json',
          'responseSchema': geminiResponseSchema,
          'temperature': 0.2,
        },
      };

  @override
  Future<PageTranslation> translatePage(OnDemandRequest r) async {
    if (!isConfigured) {
      throw const OnDemandFailure(OnDemandErrorCode.engineNotConfigured);
    }
    final mime = sniffImageMime(r.image);
    if (mime == null) {
      throw const OnDemandFailure(OnDemandErrorCode.noImage, '그림 형식을 알 수 없어요');
    }
    if (r.image.length > geminiMaxImageBytes) {
      throw const OnDemandFailure(OnDemandErrorCode.noImage, '그림이 너무 커요');
    }
    final uri =
        base.resolve('models/${Uri.encodeComponent(model)}:generateContent');
    mtLog('gemini',
        'POST models/$model:generateContent · ${r.page}쪽 · $mime ${r.image.length}바이트');
    final res = await post(
      uri,
      {
        'content-type': 'application/json; charset=utf-8',
        'x-goog-api-key': apiKey,
      },
      jsonEncode(requestBody(r, mime)),
    );
    mtLog('gemini', 'HTTP ${res.status} · 응답 ${res.body.length}자',
        error: res.status != 200);
    switch (res.status) {
      case 200:
        final PageTranslation pt;
        try {
          pt = parseGeminiResponse(res.body, page: r.page);
        } on OnDemandFailure catch (e) {
          mtLog('gemini', '응답 해석 실패: ${e.detail}', error: true);
          rethrow;
        }
        mtLog('gemini',
            '항목 ${pt.lines.length}개 (위치 ${pt.lines.where((l) => l.box != null).length}개)');
        return PageTranslation(
          page: r.page,
          rawFile: r.rawFile,
          status: statusOnDemand,
          lines: pt.lines,
          note: pt.note.isEmpty ? '$label 실시간 번역 · 미확정' : '$label · ${pt.note}',
        );
      case 429:
        throw OnDemandFailure(OnDemandErrorCode.rateLimited, 'HTTP 429',
            now().add(geminiRetryDelay(res)));
      case 400:
      case 401:
      case 403:
      case 404:
        throw OnDemandFailure(
            OnDemandErrorCode.engineRejected, _errorMessage(res));
      default:
        throw OnDemandFailure(
            OnDemandErrorCode.engineFailed, 'HTTP ${res.status}');
    }
  }

  /// 오류 본문의 message (키는 들어 있지 않아요)
  static String _errorMessage(GeminiHttpResponse r) {
    try {
      final d = jsonDecode(r.body);
      final err = d is Map ? d['error'] : null;
      final m = err is Map ? err['message'] : null;
      if (m is String && m.isNotEmpty) {
        return 'HTTP ${r.status}: ${m.length > 160 ? '${m.substring(0, 160)}…' : m}';
      }
    } catch (_) {}
    return 'HTTP ${r.status}';
  }
}
