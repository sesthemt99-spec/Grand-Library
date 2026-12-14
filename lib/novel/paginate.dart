import 'package:material_ui/material_ui.dart';

/// 한 쪽에 들어가는 글 조각 (제목이거나 문단 일부)
class PageSegment {
  final String text;
  final bool isTitle;

  /// 문단이 앞쪽에서 이어지는 조각인지 (들여쓰기 · 문단 간격 없이 붙여 보여 줌)
  final bool continued;
  const PageSegment(this.text, {this.isTitle = false, this.continued = false});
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
}) {
  if (width <= 0 || height <= 0) return [const []];
  final pages = <List<PageSegment>>[[]];
  var used = 0.0;

  TextPainter layout(String text, TextStyle s) => TextPainter(
        text: TextSpan(text: text, style: s),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
      )..layout(maxWidth: width);

  void newPage() {
    pages.add([]);
    used = 0;
  }

  if (title != null && title.isNotEmpty) {
    final ts = titleStyle ?? style;
    final tp = layout(title, ts);
    pages.last.add(PageSegment(title, isTitle: true));
    used += tp.height + (ts.fontSize ?? 16) * 1.2;
    tp.dispose();
  }

  final gap = (style.fontSize ?? 16) * paragraphGap;
  for (final para in paragraphs) {
    var rest = para;
    var continued = false;
    while (rest.isNotEmpty) {
      final before = pages.last.isEmpty || continued ? 0.0 : gap;
      final tp = layout(rest, style);
      final remain = height - used - before;
      if (tp.height <= remain) {
        pages.last.add(PageSegment(rest, continued: continued));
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
          pages.last.add(PageSegment(rest, continued: continued));
          break;
        }
        newPage();
        continue;
      }
      final cutY = h - lines[fit - 1].height / 2;
      final pos = tp.getPositionForOffset(Offset(width, cutY));
      var cut = tp.getLineBoundary(pos).end;
      tp.dispose();
      if (cut <= 0 || cut >= rest.length) cut = rest.length;
      pages.last.add(PageSegment(rest.substring(0, cut).trimRight(),
          continued: continued));
      rest = rest.substring(cut).trimLeft();
      continued = true;
      if (rest.isNotEmpty) newPage();
    }
    if (used >= height - 1) newPage();
  }
  if (pages.length > 1 && pages.last.isEmpty) pages.removeLast();
  return pages;
}
