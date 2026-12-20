/// 캐시된 번역본 내보내기 (TXT · 병기). 원본 파일은 읽기만 해요.
library;

import '../../novel/novel_book.dart';
import 'chunker.dart';
import 'novel_translation_cache.dart';
import 'novel_translation_settings.dart';

/// 책 전체를 화 순서대로: 번역이 있는 문단은 번역(병기면 원문 다음 줄에 번역),
/// 아직 번역이 없는 문단은 원문 그대로. 번역된 문단 수도 돌려줘요
Future<({String text, int translated, int total})> buildNovelExport(
  NovelBook book, {
  required bool bilingual,
  required String model,
  NovelTranslationCache? cache,
  NovelTranslationSettings? settings,
}) async {
  final c = cache ?? NovelTranslationCache();
  final s = settings ?? NovelTranslationSettings.instance;
  final out = StringBuffer();
  var translated = 0, total = 0;
  for (final (ci, ch) in book.chapters.indexed) {
    final chunks = chunkParagraphs(ch.paragraphs, maxChars: s.maxChunkChars);
    final pairs = <(NovelUnit, String)>[];
    for (final k in chunks) {
      final t = await c.read(
          book.path,
          novelChunkKey(
            bookPath: book.path,
            chapter: ci,
            chapterTitle: ch.title,
            sourceHash: k.sourceHash,
            model: model,
            promptVersion: NovelTranslationSettings.promptVersion,
            glossaryVersion: s.glossaryVersion,
          ),
          expected: k.units.length);
      if (t == null) continue;
      for (final (j, u) in k.units.indexed) {
        pairs.add((u, t[j]));
      }
    }
    final tr = assembleParagraphs(pairs);
    if (ci > 0) out.write('\n\n');
    out.writeln(ch.title);
    out.writeln();
    for (final (pi, para) in ch.paragraphs.indexed) {
      if (para.trim().isEmpty) continue;
      total++;
      final t = tr[pi];
      if (t != null) translated++;
      if (bilingual) {
        out.writeln(para);
        if (t != null) out.writeln(t);
        out.writeln();
      } else {
        out.writeln(t ?? para);
      }
    }
  }
  return (
    text: out.toString().trimRight(),
    translated: translated,
    total: total
  );
}
