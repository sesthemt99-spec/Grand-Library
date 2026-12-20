/// 말풍선 오버레이 좌표 계산 (그림 → 화면).
///
/// 1. 쪽이 놓인 칸(slot): 한 쪽이면 화면 전체, 2쪽 펼침이면 왼쪽/오른쪽 절반
///    (오→왼 책은 순서가 바뀌고, 책장 넘기기 장면의 표지 · 마지막 쪽은 한쪽 절반에만)
/// 2. 칸 안에서 그림이 그려진 사각형: BoxFit.contain + 정렬(펼침은 가운데 제본선 쪽으로)
/// 3. 정규화 좌표(0~1) → 그 사각형 → 핀치 줌 · 팬 행렬([Matrix4])을 곱해 화면 좌표
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'models.dart';

/// 화면에 보이는 쪽 하나가 놓인 곳
class PageSlot {
  /// 0부터 시작하는 쪽
  final int index;

  /// 뷰어(그림 영역) 안의 칸
  final Rect slot;

  /// 칸 안에서 그림의 정렬 (펼침: 왼쪽 면은 오른쪽으로, 오른쪽 면은 왼쪽으로 붙어요)
  final Alignment alignment;

  /// 그림 원래 크기 (모르면 null → 이 쪽은 패널로)
  final Size? imageSize;

  const PageSlot(this.index, this.slot,
      {this.alignment = Alignment.center, this.imageSize});

  PageSlot withImageSize(Size? s) =>
      PageSlot(index, slot, alignment: alignment, imageSize: s);
}

/// 뷰어가 보여 주는 쪽들의 칸. [spread]는 지금 펼침의 쪽 번호들(1개 또는 2개).
/// [bookScene]: 2쪽 보기 + 책장 넘기기 — 한 쪽뿐인 펼침도 실제 책처럼 한쪽 절반에 놓여요.
List<PageSlot> slotsFor({
  required Size viewport,
  required List<int> spread,
  required bool rtl,
  bool isSpreadMode = false,
  bool bookScene = false,
  int unit = 0,
}) {
  final full = Offset.zero & viewport;
  final half = viewport.width / 2;
  final left = Rect.fromLTWH(0, 0, half, viewport.height);
  final right = Rect.fromLTWH(half, 0, half, viewport.height);
  if (!isSpreadMode || spread.isEmpty) {
    return [for (final i in spread.take(1)) PageSlot(i, full)];
  }
  if (spread.length >= 2) {
    final order = rtl ? spread.reversed.toList() : spread;
    return [
      PageSlot(order[0], left, alignment: Alignment.centerRight),
      PageSlot(order[1], right, alignment: Alignment.centerLeft),
    ];
  }
  if (bookScene) {
    // reader_screen._spreadHalf 와 같은 규칙: 왼→오 책은 표지가 오른쪽 · 마지막 쪽이 왼쪽
    final onRight = (unit == 0) != rtl;
    return [
      onRight
          ? PageSlot(spread.first, right, alignment: Alignment.centerLeft)
          : PageSlot(spread.first, left, alignment: Alignment.centerRight)
    ];
  }
  return [PageSlot(spread.first, full)];
}

/// 칸 안에 BoxFit.contain으로 그려진 그림의 사각형
Rect containRect(Size image, Rect slot, Alignment alignment) {
  if (image.isEmpty || slot.isEmpty) return Rect.zero;
  final fitted = applyBoxFit(BoxFit.contain, image, slot.size).destination;
  return alignment.inscribe(fitted, slot);
}

/// 정규화 좌표 → 화면 좌표 (줌 · 팬 행렬 포함)
Rect boxToView(NormBox box, Rect imageRect, Matrix4 transform) {
  final r = Rect.fromLTRB(
    imageRect.left + box.xmin * imageRect.width,
    imageRect.top + box.ymin * imageRect.height,
    imageRect.left + box.xmax * imageRect.width,
    imageRect.top + box.ymax * imageRect.height,
  );
  return MatrixUtils.transformRect(transform, r);
}

/// 말풍선 칩에 글자를 어떻게 넣을지
class BubbleFit {
  final double fontSize;
  final int maxLines;

  /// 최소 크기로도 의미 있게 못 넣으면 true → 작은 아이콘 칩 + 탭하면 팝업
  final bool fallback;

  /// 다 안 들어가 끝을 …로 줄였어요 (절반 이상은 보일 때만)
  final bool ellipsis;

  /// 좁고 긴 세로 말풍선: 글자를 한 자씩 세로로 쌓아요
  final bool vertical;

  /// 칩 안쪽 여백 (상자 크기에 맞춰 [bubblePaddingMin]~[bubblePaddingMax])
  final double padding;

  /// 실제로 그릴 글자 (세로쓰기면 줄바꿈으로 쌓은 글자)
  final String text;

  /// 줄 간격 배수 ([bubbleLineHeightMin]~[bubbleLineHeightMax])
  final double lineHeight;

  /// 글자를 배치할 폭 — 줄을 고르게 나눠 마지막 줄에 한두 글자만 남지 않게 잡은 폭
  /// (칩은 이 폭으로 그려서 측정과 실제 줄바꿈이 같아요)
  final double width;

  const BubbleFit(this.fontSize, this.maxLines,
      {this.fallback = false,
      this.ellipsis = false,
      this.vertical = false,
      this.padding = bubblePaddingMin,
      this.text = '',
      this.lineHeight = bubbleLineHeightMin,
      this.width = double.infinity});

  @override
  String toString() =>
      'BubbleFit($fontSize, $maxLines, fallback: $fallback, ellipsis: $ellipsis, vertical: $vertical, padding: $padding, lineHeight: $lineHeight, width: $width)';
}

/// 최소 글자 크기: 일반 대사 · 짧은 대사(4자 이하, "…" · "!?" · "쾅")
const double bubbleMinFont = 8.5;
const double bubbleMinFontShort = 7.5;

/// 줄 간격: 한 줄은 1.15, 여러 줄은 1.2 (1.15~1.22 안)
const double bubbleLineHeightMin = 1.15;
const double bubbleLineHeightMax = 1.22;
double bubbleLineHeightFor(int lines) => lines <= 1 ? 1.15 : 1.2;

/// 하위 호환: 여러 줄 기준 줄 간격
const double bubbleLineHeight = 1.2;

/// 안쪽 여백: 짧은 변의 9%, 2.0~4.5
const double bubblePaddingMin = 2.0;
const double bubblePaddingMax = 4.5;
double bubblePadding(Size box) => (math.min(box.width, box.height) * 0.09)
    .clamp(bubblePaddingMin, bubblePaddingMax)
    .toDouble();

/// 모서리 라운드: 짧은 변의 30%, 3~8 (작은 칩이 동그랗게 뭉개지지 않게)
double bubbleRadius(Size box) =>
    (math.min(box.width, box.height) * 0.3).clamp(3.0, 8.0).toDouble();

/// 칩 배경 불투명도: 대사는 원문이 비치지 않게, 효과음은 컷 윤곽이 남게
const double bubbleSpeechOpacity = 0.92;
const double bubbleSfxOpacity = 0.80;

TextPainter _painter(
        String text, TextStyle style, double f, int lines, TextScaler scaler,
        {bool ellipsis = false}) =>
    TextPainter(
      text: TextSpan(
          text: text,
          style:
              style.copyWith(fontSize: f, height: bubbleLineHeightFor(lines))),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      maxLines: lines,
      ellipsis: ellipsis ? '…' : null,
      textScaler: scaler,
    );

/// 이 폭 · 줄 수로 넘치지 않고 들어가는지 (들어가면 실제 줄 수, 아니면 0)
int _fitLines(String text, TextStyle style, double f, int lines, double w,
    double h, TextScaler scaler) {
  final tp = _painter(text, style, f, lines, scaler)..layout(maxWidth: w);
  // width는 maxWidth로 잘려 보고되니, 쪼갤 수 없는 가장 긴 덩어리(minIntrinsicWidth)로 넘침을 봐요
  final ok = !tp.didExceedMaxLines &&
      tp.height <= h + 0.5 &&
      tp.minIntrinsicWidth <= w + 0.5;
  final n = ok ? tp.computeLineMetrics().length : 0;
  tp.dispose();
  return n;
}

/// 마지막 줄의 글자 수 (띄어쓰기 · 문장부호 제외)
int _lastLineChars(String text, TextStyle style, double f, int lines, double w,
    TextScaler scaler) {
  final tp = _painter(text, style, f, lines, scaler)..layout(maxWidth: w);
  final range = tp.getLineBoundary(TextPosition(offset: text.length));
  tp.dispose();
  final last = text.substring(range.start, range.end);
  return last
      .replaceAll(RegExp('[\\s.,!?…·~"\'()\\[\\]\u2060-]'), '')
      .runes
      .length;
}

/// 같은 줄 수를 지키는 가장 좁은 폭 (줄을 고르게 나눠 마지막 줄 외톨이 글자를 줄여요)
double _balancedWidth(String text, TextStyle style, double f, int n, double w,
    double h, TextScaler scaler) {
  var lo = w * 0.4, hi = w;
  for (var i = 0; i < 12; i++) {
    final mid = (lo + hi) / 2;
    if (_fitLines(text, style, f, n, mid, h, scaler) == n) {
      hi = mid;
    } else {
      lo = mid;
    }
  }
  return math.min(w, hi + 0.5);
}

/// 상자 안에 들어가는 가장 큰 글자 크기를 찾아요 (줄 바꿈 · 줄 수 포함).
/// [style]은 칩이 실제로 그릴 글꼴 · 굵기 (측정과 그리기가 같아야 끝글자가 밀리지 않아요).
/// 1. 어절 단위 가로쓰기: [maxFont]부터 0.5씩 줄여 최소 크기까지
///    (일반 [bubbleMinFont], 4자 이하 짧은 대사 [bubbleMinFontShort]).
///    여러 줄이면 같은 줄 수의 가장 좁은 폭으로 고르게 나누고, 그래도 마지막 줄이
///    한두 글자(조사 등)뿐이면 한 단계 작은 글자로 다시 시도
/// 2. 좁고 긴 상자(높이 ≥ 폭 × 1.8): 한 자씩 세로로 쌓기
/// 3. 글자 단위 가로쓰기
/// 4. 최소 크기에서 절반 이상 보이면 끝을 …로 줄임, 아니면 [BubbleFit.fallback] (아이콘 칩 → 팝업)
BubbleFit fitBubbleText(
  String text,
  Size box, {
  double maxFont = 16,
  double minFont = bubbleMinFont,
  TextStyle style = const TextStyle(),
  TextScaler textScaler = TextScaler.noScaling,
}) {
  final t = text.trim();
  final pad = bubblePadding(box);
  final w = box.width - pad * 2, h = box.height - pad * 2;
  final chars = t.replaceAll(RegExp(r'\s+'), '').runes.length;
  final short = chars > 0 && chars <= 4;
  final minF = short ? math.min(bubbleMinFontShort, minFont) : minFont;
  BubbleFit fb() => BubbleFit(minF, 1, fallback: true, padding: pad, text: t);
  if (t.isEmpty || w < minF * 0.9 || h < minF * bubbleLineHeightMin * 0.9) {
    return fb();
  }
  // 1. 어절 단위 가로쓰기 ("만들어"가 "만들/어"로 갈리지 않게) — 세로로 긴 말풍선도 먼저
  final kept = keepWords(t);
  final byWord =
      _horizontal(kept, chars, maxFont, minF, w, h, pad, style, textScaler);
  if (byWord != null) return byWord;
  // 2. 좁고 긴 세로 말풍선이면 한 자씩 세로로 쌓기 (띄어쓰기는 빼고)
  if (h >= w * 1.8 && chars > 1) {
    final stacked = [
      for (final r in t.replaceAll(RegExp(r'\s+'), '').runes)
        String.fromCharCode(r)
    ].join('\n');
    for (var f = math.min(maxFont, w); f >= minF - 0.01; f -= 0.5) {
      if (_fitLines(stacked, style, f, chars, w, h, textScaler) > 0) {
        return BubbleFit(f, chars,
            vertical: true,
            padding: pad,
            text: stacked,
            lineHeight: bubbleLineHeightFor(chars),
            width: w);
      }
    }
  }
  // 3. 글자 단위 가로쓰기 (어절 하나가 칸보다 넓을 때)
  if (kept != t) {
    final byChar =
        _horizontal(t, chars, maxFont, minF, w, h, pad, style, textScaler);
    if (byChar != null) return byChar;
  }
  // 4. 최소 크기에서 끝을 …로: 절반 이상의 글자가 보일 때만 (아니면 뜻이 끊겨요)
  final lines = math.max(1, (h / (minF * bubbleLineHeightMax)).floor());
  var lo = 0, hi = t.length;
  while (lo < hi) {
    final mid = (lo + hi + 1) ~/ 2;
    if (_fitLines(
            '${t.substring(0, mid)}…', style, minF, lines, w, h, textScaler) >
        0) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }
  if (lo >= (t.length / 2).ceil() && lo > 0) {
    return BubbleFit(minF, lines,
        ellipsis: true,
        padding: pad,
        text: t,
        lineHeight: bubbleLineHeightFor(lines),
        width: w);
  }
  return fb();
}

/// 어절 안의 글자 사이에 줄바꿈 금지 문자(U+2060)를 넣어 띄어쓰기에서만 줄이 바뀌게 해요
String keepWords(String t) => t
    .split(' ')
    .map(
        (w) => [for (final r in w.runes) String.fromCharCode(r)].join('\u2060'))
    .join(' ');

BubbleFit? _horizontal(String t, int chars, double maxFont, double minF,
    double w, double h, double pad, TextStyle style, TextScaler textScaler) {
  BubbleFit? firstFit;
  for (var f = maxFont; f >= minF - 0.01; f -= 0.5) {
    // 한 줄로 먼저, 안 되면 들어가는 만큼 여러 줄
    final maxLines = math.max(1, (h / (f * bubbleLineHeightMax)).floor());
    var n = _fitLines(t, style, f, 1, w, h, textScaler);
    var allowed = 1;
    if (n == 0 && maxLines > 1) {
      n = _fitLines(t, style, f, maxLines, w, h, textScaler);
      allowed = maxLines;
    }
    if (n == 0) continue;
    final bw = n > 1 ? _balancedWidth(t, style, f, n, w, h, textScaler) : w;
    final fit = BubbleFit(f, allowed,
        padding: pad,
        // 한 줄이면 줄바꿈 금지 문자는 필요 없어요 (원문 그대로)
        text: n == 1 ? t.replaceAll('\u2060', '') : t,
        lineHeight: bubbleLineHeightFor(allowed),
        width: bw);
    firstFit ??= fit;
    if (n == 1 ||
        _lastLineChars(t, style, f, allowed, bw, textScaler) > 2 ||
        chars <= 6) {
      return fit;
    }
  }
  return firstFit;
}

/// 칩이 화면 가장자리에 조금(크기의 25% 이하) 걸치면 안쪽으로 밀어 잘리지 않게.
/// 그보다 많이 벗어나면(확대 · 이동으로 화면 밖) 위치를 그대로 둬요.
Rect nudgeIntoView(Rect r, Rect view) {
  double shift(double lo, double hi, double vLo, double vHi, double size) {
    if (size > vHi - vLo) return 0;
    if (lo < vLo && vLo - lo <= size * 0.25) return vLo - lo;
    if (hi > vHi && hi - vHi <= size * 0.25) return vHi - hi;
    return 0;
  }

  return r.translate(
    shift(r.left, r.right, view.left, view.right, r.width),
    shift(r.top, r.bottom, view.top, view.bottom, r.height),
  );
}
