import 'package:material_ui/material_ui.dart';

/// 한 쪽에 들어가는 글 조각 (제목이거나 문단 일부)
class PageSegment {
  final String text;
  final bool isTitle;

  /// 문단이 앞쪽에서 이어지는 조각인지 (들여쓰기 · 문단 간격 없이 붙여 보여 줌)
  final bool continued;

  /// 쪽 나눔에 넣은 문단 목록에서의 번호 (제목은 -1)
  final int para;
  const PageSegment(this.text,
      {this.isTitle = false, this.continued = false, this.para = -1});
}

/// 좌우 페이지 넘김용 쪽 나누기.
/// 문단을 차례로 채우고, 쪽 끝에 걸치는 문단은 '줄 단위'로 잘라 다음 쪽에 이어 붙여요.
/// 글자 크기 · 줄 간격 · 여백(=width/height)이 바뀌면 다시 계산해요.
List<List<PageSegment>> paginate(
  List<String> paragraphs, {
  required TextStyle style,
  required double width,
  required double height,
  double paragraphGap = 0,
  String? title,
  TextStyle? titleStyle,
  TextScaler textScaler = TextScaler.noScaling,
  double? titleGap,
  StrutStyle? strutStyle,
  StrutStyle? titleStrut,
  Locale? locale,
}) {
  if (width <= 0 || height <= 0) return [const []];
  final pages = <List<PageSegment>>[[]];
  var used = 0.0;

  // 화면의 Text와 똑같은 조건(글자 모양 · 고정 줄 높이 · 언어 · 배율)으로 재요
  TextPainter layout(String text, TextStyle s) => TextPainter(
        text: TextSpan(text: text, style: s),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
        strutStyle: identical(s, titleStyle) ? titleStrut : strutStyle,
        locale: locale,
      )..layout(maxWidth: width);

  void newPage() {
    pages.add([]);
    used = 0;
  }

  if (title != null && title.isNotEmpty) {
    final ts = titleStyle ?? style;
    final tp = layout(title, ts);
    pages.last.add(PageSegment(title, isTitle: true));
    used += tp.height + (titleGap ?? (ts.fontSize ?? 16) * 1.2);
    tp.dispose();
  }

  final gap = (style.fontSize ?? 16) * paragraphGap;
  for (final (pi, para) in paragraphs.indexed) {
    var rest = para;
    var continued = false;
    while (rest.isNotEmpty) {
      final before = pages.last.isEmpty || continued ? 0.0 : gap;
      final tp = layout(rest, style);
      final remain = height - used - before;
      if (tp.height <= remain) {
        pages.last.add(PageSegment(rest, continued: continued, para: pi));
        used += before + tp.height;
        tp.dispose();
        break;
      }
      // 남은 높이에 들어가는 줄까지만
      final lines = tp.computeLineMetrics();
      var h = 0.0;
      var fit = 0;
      for (final l in lines) {
        if (h + l.height > remain) break;
        h += l.height;
        fit++;
      }
      if (fit == 0) {
        tp.dispose();
        if (pages.last.isEmpty) {
          // 한 줄도 못 들어가는 아주 작은 화면: 그냥 넣고 넘어감 (무한 반복 방지)
          pages.last.add(PageSegment(rest, continued: continued, para: pi));
          break;
        }
        newPage();
        continue;
      }
      // 들어가는 마지막 줄 다음 줄의 '첫 글자' 위치에서 자르기. 줄 끝 위치로 자르면
      // 줄바꿈 지점의 커서 방향(affinity)에 따라 한 줄이 더 붙어 아래로 넘칠 수 있어요.
      var cut = rest.length;
      if (fit < lines.length) {
        final nextTop = h + lines[fit].height / 2;
        cut = tp.getPositionForOffset(Offset(0, nextTop)).offset;
      }
      tp.dispose();
      if (cut <= 0 || cut >= rest.length) cut = rest.length;
      // 자른 조각을 다시 재서, 혹시라도 넘치면 한 줄씩 줄여요 (끝까지 안전하게)
      var piece = rest.substring(0, cut).trimRight();
      while (cut < rest.length || piece.length < rest.length) {
        final check = layout(piece, style);
        final ok = check.height <= remain + 0.01;
        final pl = check.computeLineMetrics().length;
        int? shorter;
        if (!ok && pl > 1) {
          var y = 0.0;
          final ms = check.computeLineMetrics();
          for (var k = 0; k < pl - 1; k++) {
            y += ms[k].height;
          }
          shorter = check
              .getPositionForOffset(Offset(0, y + ms[pl - 1].height / 2))
              .offset;
        }
        check.dispose();
        if (ok || shorter == null || shorter <= 0) break;
        cut = shorter;
        piece = rest.substring(0, cut).trimRight();
      }
      pages.last.add(PageSegment(piece, continued: continued, para: pi));
      rest = rest.substring(cut).trimLeft();
      continued = true;
      if (rest.isNotEmpty) newPage();
    }
    if (used >= height - 1) newPage();
  }
  if (pages.length > 1 && pages.last.isEmpty) pages.removeLast();
  return pages;
}
