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

  /// 최소 크기로도 다 안 들어가면 true → 작은 아이콘 칩 + 탭하면 팝업
  final bool fallback;
  const BubbleFit(this.fontSize, this.maxLines, {this.fallback = false});
  @override
  String toString() => 'BubbleFit($fontSize, $maxLines, fallback: $fallback)';
}

/// 상자 안에 들어가는 가장 큰 글자 크기를 찾아요 (줄 바꿈 · 줄 수 포함).
/// 좁은 상자 · 세로쓰기(가로보다 훨씬 높은) · 효과음도 같은 규칙: 못 넣으면 [BubbleFit.fallback].
BubbleFit fitBubbleText(
  String text,
  Size box, {
  double maxFont = 16,
  double minFont = 9,
  double padding = 3,
  TextScaler textScaler = TextScaler.noScaling,
}) {
  final w = box.width - padding * 2, h = box.height - padding * 2;
  if (text.trim().isEmpty || w < minFont || h < minFont) {
    return BubbleFit(minFont, 1, fallback: true);
  }
  for (var f = maxFont; f >= minFont - 0.01; f -= 1) {
    final lineH = f * 1.2;
    final lines = math.max(1, (h / lineH).floor());
    final tp = TextPainter(
      text: TextSpan(text: text, style: TextStyle(fontSize: f, height: 1.2)),
      textDirection: TextDirection.ltr,
      maxLines: lines,
      textScaler: textScaler,
    )..layout(maxWidth: w);
    final ok =
        !tp.didExceedMaxLines && tp.height <= h + 0.5 && tp.width <= w + 0.5;
    tp.dispose();
    if (ok) return BubbleFit(f, lines);
  }
  return BubbleFit(minFont, 1, fallback: true);
}
