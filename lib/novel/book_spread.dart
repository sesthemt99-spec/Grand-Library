import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 펼침 한 장의 한 면(왼쪽/오른쪽)을 그리는 함수.
/// [unit] = 펼침 번호, [left] = 화면 왼쪽 면인지. 범위 밖이면 빈 종이를 그려요.
typedef SpreadHalfBuilder = Widget Function(int unit, bool left);

/// 펼침 한 장에서 화면 왼쪽 · 오른쪽 면에 오는 쪽 번호.
/// 왼→오 책: 왼쪽 = 앞 쪽(2u), 오른쪽 = 뒤 쪽(2u+1).
/// 오→왼 책: 오른쪽 면부터 읽으므로 오른쪽 = 2u, 왼쪽 = 2u+1.
/// 쪽이 없으면(마지막 펼침이 1장뿐) null.
({int? left, int? right}) spreadPages(int unit, int pageCount,
    {bool rtl = false}) {
  int? at(int i) => i < pageCount ? i : null;
  final a = at(unit * 2), b = at(unit * 2 + 1);
  return rtl ? (left: b, right: a) : (left: a, right: b);
}

/// 종이책처럼 가운데 제본선을 축으로 한 장(겉면)만 넘어가는 장면.
/// PageView(투명한 쪽들) 아래에 깔아 두고 [pager]의 위치만 따라 그려서,
/// 손가락으로 밀면 책장이 손을 따라 넘어가고 버튼 · 키 · 휠은 넘김 애니메이션으로 넘어가요.
///
/// 위치가 i와 i+1 사이(진행도 p)일 때 (왼→오 책):
/// - 바닥 왼쪽 = 펼침 i의 왼쪽 면, 바닥 오른쪽 = 펼침 i+1의 오른쪽 면(넘기면 드러나는 쪽)
/// - 넘어가는 장: p < ½ 이면 펼침 i의 오른쪽 면이 제본선을 축으로 일어서고,
///   p ≥ ½ 이면 그 뒷면 = 펼침 i+1의 왼쪽 면이 왼쪽으로 내려앉아요.
/// 오→왼 책은 좌우를 뒤집어 왼쪽 장이 오른쪽으로 넘어가요.
class BookFlipScene extends StatelessWidget {
  final PageController pager;
  final int unitCount;
  final bool rtl;
  final SpreadHalfBuilder half;

  const BookFlipScene({
    super.key,
    required this.pager,
    required this.unitCount,
    required this.half,
    this.rtl = false,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: pager,
      builder: (context, _) {
        final pos = (pager.hasClients && pager.position.haveDimensions
                ? (pager.page ?? pager.initialPage.toDouble())
                : pager.initialPage.toDouble())
            .clamp(0.0, math.max(0, unitCount - 1).toDouble());
        final i = pos.floor();
        final p = pos - i;
        return LayoutBuilder(builder: (context, c) {
          final w = c.maxWidth / 2;
          Widget at(bool left, Widget child) => Positioned(
              left: left ? 0 : w, top: 0, bottom: 0, width: w, child: child);
          if (p < 0.0005 || i + 1 >= unitCount) {
            return Stack(children: [
              at(true, half(i, true)),
              at(false, half(i, false)),
            ]);
          }
          // 넘기는 쪽(겉장)이 있는 면: 왼→오 책은 오른쪽, 오→왼 책은 왼쪽
          final turnSideLeft = rtl;
          final leaf = bookLeaf(p, rtl: rtl);
          final leafChild = leaf.front
              ? half(i, turnSideLeft) // 펼침 i의 넘어가는 면
              : half(i + 1, !turnSideLeft); // 그 뒷면 = 펼침 i+1의 반대쪽 면
          final shade = leaf.shade;
          return Stack(children: [
            // 바닥: 넘어가지 않는 쪽 면 = 펼침 i, 드러나는 쪽 면 = 펼침 i+1
            at(!turnSideLeft, half(i, !turnSideLeft)),
            at(turnSideLeft,
                _shaded(half(i + 1, turnSideLeft), 0.18 * (1 - p))),
            Positioned(
              left: leaf.onLeft ? 0 : w,
              top: 0,
              bottom: 0,
              width: w,
              child: Transform(
                key: const Key('book-leaf'),
                alignment:
                    leaf.onLeft ? Alignment.centerRight : Alignment.centerLeft,
                transform: Matrix4.identity()
                  // 원근: 장 너비에 맞춰 (일어선 장이 화면 밖으로 커지지 않게)
                  ..setEntry(3, 2, flipPerspective(w))
                  ..rotateY(leaf.angle),
                child: _shaded(leafChild, shade),
              ),
            ),
          ]);
        });
      },
    );
  }

  static Widget _shaded(Widget child, double alpha) => alpha <= 0.001
      ? child
      : Stack(fit: StackFit.passthrough, children: [
          child,
          Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(color: Colors.black.withValues(alpha: alpha)),
            ),
          ),
        ]);
}

/// 책장 원근 강도: 카메라를 장 너비의 약 3.3배 거리에 둔 정도.
/// 45°에서 장 끝이 1.3배쯤 다가와 보이고, 화면 밖으로는 나가지 않아요.
double flipPerspective(double leafWidth) =>
    leafWidth <= 0 ? 0.0005 : 0.3 / leafWidth;

/// 넘어가는 장의 상태 (테스트용으로 따로).
/// [p] = 넘긴 정도 0 → 1. 장은 제본선을 축으로 0° → 180° 돌아요.
/// - front: 앞면(넘기기 전 면)이 보이는지 (p < ½)
/// - onLeft: 장이 화면 왼쪽 반에 그려지는지
/// - angle: 그 반쪽에서의 rotateY 각 (|angle| ≤ 90°, 평평할수록 0)
/// - shade: 세울수록 어둡게
({bool front, bool onLeft, double angle, double shade}) bookLeaf(double p,
    {bool rtl = false}) {
  p = p.clamp(0.0, 1.0);
  final theta = p * math.pi; // 0 → π
  final front = p < 0.5;
  // 왼→오 책: 앞면은 오른쪽 반(축 = 왼쪽 가장자리), 뒷면은 왼쪽 반(축 = 오른쪽 가장자리)
  final onLeft = rtl ? front : !front;
  final raw = front ? theta : theta - math.pi; // 0→90°, −90°→0
  final angle = rtl ? -raw : raw;
  final shade = 0.35 * math.sin(theta);
  return (front: front, onLeft: onLeft, angle: angle, shade: shade);
}

/// 펼침의 한 면 종이: 바탕색 + 가운데 제본선 쪽 그림자 + 바깥/안쪽 여백.
class SpreadPaper extends StatelessWidget {
  final bool left; // 화면 왼쪽 면인지 (제본선은 이 면의 안쪽 가장자리)
  final Color paper;
  final Widget? child;
  const SpreadPaper(
      {super.key, required this.left, required this.paper, this.child});

  @override
  Widget build(BuildContext context) {
    final dark = paper.computeLuminance() < 0.3;
    final spine = Colors.black.withValues(alpha: dark ? 0.45 : 0.13);
    return ColoredBox(
      color: paper,
      child: Stack(fit: StackFit.expand, children: [
        if (child != null) child!,
        // 제본선: 안쪽 가장자리로 갈수록 살짝 어두워지는 그림자
        Positioned(
          top: 0,
          bottom: 0,
          left: left ? null : 0,
          right: left ? 0 : null,
          width: 28,
          child: IgnorePointer(
            child: DecoratedBox(
              key: const Key('spread-spine'),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: left ? Alignment.centerRight : Alignment.centerLeft,
                  end: left ? Alignment.centerLeft : Alignment.centerRight,
                  colors: [spine, spine.withValues(alpha: 0)],
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}
