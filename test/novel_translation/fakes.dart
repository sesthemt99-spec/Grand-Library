import 'dart:async';

import 'package:toonhub/features/novel_translation/chunker.dart';
import 'package:toonhub/features/novel_translation/novel_text_translator.dart';
import 'package:toonhub/features/novel_translation/novel_translation_cache.dart';

/// 번역 흉내: 단위마다 'KO:원문'. [script]에 넣은 실패 · 결과를 차례로 써요
class FakeNovelTranslator implements NovelTextTranslator {
  final List<List<NovelUnit>> calls = [];
  final List<NovelTranslateRequest> requests = [];
  final List<Object> script = [];
  bool configured;
  String Function(String) map;
  Completer<void>? gate;
  FakeNovelTranslator({this.configured = true, String Function(String)? map})
      : map = map ?? ((s) => 'KO:$s');

  @override
  String get model => 'fake-model';
  @override
  bool get isConfigured => configured;

  @override
  Future<NovelTranslateResult> translate(NovelTranslateRequest r) async {
    calls.add(r.units);
    requests.add(r);
    final g = gate;
    if (g != null) await g.future;
    if (script.isNotEmpty) {
      final x = script.removeAt(0);
      if (x is NovelTranslateFailure) throw x;
      if (x is List<String>) return NovelTranslateResult(x);
    }
    return NovelTranslateResult([for (final u in r.units) map(u.text)],
        promptTokens: 10, outputTokens: 5);
  }
}

/// 파일 대신 메모리 (위젯 테스트용)
class MemoryNovelCache extends NovelTranslationCache {
  final Map<String, List<String>> data = {};
  int writes = 0;
  MemoryNovelCache() : super(root: () async => '/mem');

  String _k(String book, String key) => '${novelBookKey(book)}/$key';

  @override
  Future<List<String>?> read(String bookPath, String key,
      {int? expected}) async {
    final t = data[_k(bookPath, key)];
    if (t == null || (expected != null && t.length != expected)) return null;
    return t;
  }

  @override
  Future<void> write(String bookPath, String key, List<String> texts,
      {Map<String, Object?> meta = const {}}) async {
    writes++;
    data[_k(bookPath, key)] = List.of(texts);
  }

  @override
  Future<void> remove(String bookPath, String key) async =>
      data.remove(_k(bookPath, key));

  @override
  Future<int> clearBook(String bookPath) async {
    final pre = '${novelBookKey(bookPath)}/';
    final ks = data.keys.where((k) => k.startsWith(pre)).toList();
    for (final k in ks) {
      data.remove(k);
    }
    return ks.length;
  }

  @override
  Future<int> clearAll() async {
    final n = data.length;
    data.clear();
    return n;
  }

  @override
  Future<int> prune(
          {required Duration maxAge,
          required int maxBytes,
          Set<String> protectedBooks = const {},
          DateTime? now}) async =>
      0;
}
