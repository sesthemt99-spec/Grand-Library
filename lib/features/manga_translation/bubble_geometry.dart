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

  /// 칩 안쪽 여백 (상자 크기에 맞춰 1.5~4)
  final double padding;

  /// 실제로 그릴 글자 (세로쓰기면 줄바꿈으로 쌓은 글자)
  final String text;

  /// 줄 간격 배수
  final double lineHeight;

  const BubbleFit(this.fontSize, this.maxLines,
      {this.fallback = false,
      this.ellipsis = false,
      this.vertical = false,
      this.padding = 3,
      this.text = '',
      this.lineHeight = bubbleLineHeight});

  @override
  String toString() =>
      'BubbleFit($fontSize, $maxLines, fallback: $fallback, ellipsis: $ellipsis, vertical: $vertical, padding: $padding)';
}

/// 말풍선 칩 줄 간격 (빽빽하지 않게, 너무 벌어지지 않게)
const double bubbleLineHeight = 1.12;

/// 상자 크기에 맞춘 안쪽 여백: 짧은 변의 8%, 1.5~4
double bubblePadding(Size box) =>
    (math.min(box.width, box.height) * 0.08).clamp(1.5, 4.0).toDouble();

/// 모서리 라운드: 짧은 변의 30%, 3~8 (작은 칩이 동그랗게 뭉개지지 않게)
double bubbleRadius(Size box) =>
    (math.min(box.width, box.height) * 0.3).clamp(3.0, 8.0).toDouble();

TextPainter _painter(String text, double f, int lines, TextScaler scaler,
        {bool ellipsis = false}) =>
    TextPainter(
      text: TextSpan(
          text: text, style: TextStyle(fontSize: f, height: bubbleLineHeight)),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      maxLines: lines,
      ellipsis: ellipsis ? '…' : null,
      textScaler: scaler,
    );

bool _fits(
    String text, double f, int lines, double w, double h, TextScaler scaler) {
  final tp = _painter(text, f, lines, scaler)..layout(maxWidth: w);
  // width는 maxWidth로 잘려 보고되니, 쪼갤 수 없는 가장 긴 덩어리(minIntrinsicWidth)로 넘침을 봐요
  final ok = !tp.didExceedMaxLines &&
      tp.height <= h + 0.5 &&
      tp.minIntrinsicWidth <= w + 0.5;
  tp.dispose();
  return ok;
}

/// 상자 안에 들어가는 가장 큰 글자 크기를 찾아요 (줄 바꿈 · 줄 수 포함).
/// 1. 좁고 긴 상자(높이 ≥ 폭 × 1.8, 세로 말풍선): 한 자씩 세로로 쌓기
/// 2. 가로쓰기: [maxFont]부터 0.5씩 줄여 [minFont]까지 (짧은 대사 "…" · "!?" · "쾅"은 7까지)
/// 3. 최소 크기에서 절반 이상 보이면 끝을 …로 줄임
/// 4. 그래도 안 되면 [BubbleFit.fallback] (아이콘 칩 → 팝업)
BubbleFit fitBubbleText(
  String text,
  Size box, {
  double maxFont = 16,
  double minFont = 9,
  TextScaler textScaler = TextScaler.noScaling,
}) {
  final t = text.trim();
  final pad = bubblePadding(box);
  final w = box.width - pad * 2, h = box.height - pad * 2;
  final chars = t.replaceAll(RegExp(r'\s+'), '').runes.length;
  final short = chars > 0 && chars <= 4;
  final minF = short ? math.min(7.0, minFont) : minFont;
  BubbleFit fb() => BubbleFit(minF, 1, fallback: true, padding: pad, text: t);
  if (t.isEmpty || w < minF * 0.9 || h < minF * bubbleLineHeight * 0.9) {
    return fb();
  }
  // 1. 좁고 긴 세로 말풍선이면 먼저 한 자씩 세로로 쌓기 (띄어쓰기는 빼고)
  if (h >= w * 1.8 && chars > 1) {
    final stacked = [
      for (final r in t.replaceAll(RegExp(r'\s+'), '').runes)
        String.fromCharCode(r)
    ].join('\n');
    for (var f = math.min(maxFont, w); f >= minF - 0.01; f -= 0.5) {
      if (_fits(stacked, f, chars, w, h, textScaler)) {
        return BubbleFit(f, chars, vertical: true, padding: pad, text: stacked);
      }
    }
  }
  // 2. 가로쓰기
  for (var f = maxFont; f >= minF - 0.01; f -= 0.5) {
    final lines = math.max(1, (h / (f * bubbleLineHeight)).floor());
    if (_fits(t, f, lines, w, h, textScaler)) {
      return BubbleFit(f, lines, padding: pad, text: t);
    }
  }
  // 3. 최소 크기에서 끝을 …로: 절반 이상의 글자가 보일 때만 (아니면 뜻이 끊겨요)
  final lines = math.max(1, (h / (minF * bubbleLineHeight)).floor());
  var lo = 0, hi = t.length;
  while (lo < hi) {
    final mid = (lo + hi + 1) ~/ 2;
    if (_fits('${t.substring(0, mid)}…', minF, lines, w, h, textScaler)) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }
  if (lo >= (t.length / 2).ceil() && lo > 0) {
    return BubbleFit(minF, lines, ellipsis: true, padding: pad, text: t);
  }
  return fb();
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
