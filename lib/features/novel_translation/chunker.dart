/// 한 화의 문단을 번역 청크로 나눠요.
/// - 문단 경계를 지켜요: 한 청크에는 문단을 통째로 넣고, 넘치면 다음 청크로
/// - 한 문단이 상한보다 길면 문장 끝(. ! ? 。 … 」 등 뒤 공백)에서 쪼개고, 그래도 길면 상한에서 잘라요.
///   쪼갠 조각은 [NovelUnit.part]로 표시해 번역 뒤 다시 한 문단으로 합쳐요
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

/// 번역 한 단위 = 문단 하나 또는 긴 문단의 한 조각
class NovelUnit {
  /// 화 안의 문단 번호
  final int para;

  /// 조각 번호 (통째 문단이면 0)
  final int part;

  /// 앞 조각과 이을 때 쓸 글자 (첫 조각은 '')
  final String joiner;
  final String text;
  const NovelUnit(this.para, this.text, {this.part = 0, this.joiner = ''});
}

class NovelChunk {
  /// 화 안의 청크 번호
  final int index;
  final List<NovelUnit> units;
  const NovelChunk(this.index, this.units);

  int get firstPara => units.first.para;
  int get lastPara => units.last.para;
  int get chars => units.fold(0, (n, u) => n + u.text.length);
  bool covers(int para) => para >= firstPara && para <= lastPara;

  /// 원문 해시 (문단 번호 · 조각 · 글) — 원문이 바뀌면 캐시 키가 달라져요
  String get sourceHash {
    final b = StringBuffer();
    for (final u in units) {
      b
        ..write(u.para)
        ..write(':')
        ..write(u.part)
        ..write('\u0001')
        ..write(u.text)
        ..write('\u0002');
    }
    return sha256.convert(utf8.encode(b.toString())).toString();
  }
}

final _sentenceEnd = RegExp(r'(?<=[.!?。！？…」』”’\)])\s+');

/// 긴 문단을 [max]자 이하 조각으로 (문장 끝에서, 그래도 길면 상한에서)
List<NovelUnit> splitLongParagraph(int para, String text, int max) {
  if (text.length <= max) return [NovelUnit(para, text)];
  final sentences = <String>[], gaps = <String>[];
  var start = 0;
  for (final m in _sentenceEnd.allMatches(text)) {
    sentences.add(text.substring(start, m.start));
    gaps.add(m.group(0)!);
    start = m.end;
  }
  sentences.add(text.substring(start));
  final out = <NovelUnit>[];
  var buf = '', bufJoiner = '';
  void emit() {
    if (buf.isEmpty) return;
    out.add(NovelUnit(para, buf,
        part: out.length, joiner: out.isEmpty ? '' : bufJoiner));
    buf = '';
  }

  for (var i = 0; i < sentences.length; i++) {
    var s = sentences[i];
    final j = i == 0 ? '' : ' ';
    if (s.length > max) {
      emit();
      bufJoiner = j;
      while (s.length > max) {
        buf = s.substring(0, max);
        emit();
        bufJoiner = '';
        s = s.substring(max);
      }
      buf = s;
      continue;
    }
    if (buf.isEmpty) {
      buf = s;
      bufJoiner = j;
    } else if (buf.length + j.length + s.length > max) {
      emit();
      buf = s;
      bufJoiner = j;
    } else {
      buf = '$buf$j$s';
    }
  }
  emit();
  return out;
}

/// 문단들 → 청크들 ([maxChars]자 상한, 문단 경계 유지)
List<NovelChunk> chunkParagraphs(List<String> paragraphs,
    {int maxChars = 1500}) {
  final chunks = <NovelChunk>[];
  var cur = <NovelUnit>[];
  var size = 0;
  void close() {
    if (cur.isEmpty) return;
    chunks.add(NovelChunk(chunks.length, cur));
    cur = [];
    size = 0;
  }

  for (var i = 0; i < paragraphs.length; i++) {
    final text = paragraphs[i];
    if (text.trim().isEmpty) continue;
    final units = splitLongParagraph(i, text, maxChars);
    for (final u in units) {
      if (size > 0 && size + u.text.length > maxChars) close();
      cur.add(u);
      size += u.text.length;
    }
    // 쪼갠 긴 문단 뒤에는 새 청크로 (조각이 여러 청크에 걸쳐도 순서는 그대로)
    if (units.length > 1) close();
  }
  close();
  return chunks;
}

/// 청크 번역(조각마다 한 줄) → 문단 번호별 번역 (쪼갠 문단은 다시 합쳐요)
Map<int, String> assembleParagraphs(Iterable<(NovelUnit, String)> pairs) {
  final out = <int, String>{};
  for (final (u, ko) in pairs) {
    final prev = out[u.para];
    out[u.para] = prev == null || u.part == 0 ? ko : '$prev${u.joiner}$ko';
  }
  return out;
}
