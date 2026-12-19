/// 뷰어에서 여는 바텀 시트(보기 설정 · 만화 번역)가 함께 쓰는 여백 · 크기 규칙.
///
/// - 아래 여백 = 24 + 하단 컨트롤 바(보일 때만, 시스템 영역 제외) + 시스템 하단 영역(viewPadding.bottom)
/// - 최대 높이 = 화면의 85%, 내용이 길면 시트 안에서 스크롤 (isScrollControlled)
library;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// 시트 목록의 기본 아래 여백
const double viewerSheetBaseBottom = 24;

/// 시트 최대 높이 (화면 대비)
const double viewerSheetMaxHeightFactor = 0.85;

/// 시트 아래 여백(기본 24 빼고): 시스템 하단 영역 + 보이는 하단 컨트롤 바 높이.
/// 바가 숨겨져 있으면 시스템 하단 영역만 남겨 빈 공간이 생기지 않게 해요.
double sheetBottomInset({
  required double viewPaddingBottom,
  required double bottomBarHeight,
  required bool bottomBarVisible,
}) =>
    viewPaddingBottom +
    (bottomBarVisible && bottomBarHeight > 0 ? bottomBarHeight : 0);

/// 시트를 연 화면의 하단 컨트롤 바 상태
class SheetBottomBar {
  /// 바 높이 (그 안의 시스템 하단 영역은 빼고)
  final double height;
  final bool visible;
  const SheetBottomBar({this.height = 0, this.visible = true});

  /// 하단 바가 없는 화면: 시스템 하단 영역만 비켜요
  static const none = SheetBottomBar(height: 0, visible: false);
}

/// 아래 여백 전체: 24 + (보이는 하단 바) + 시스템 하단 영역 — 시트 목록 · 그림 위 패널이 함께 써요
double viewerBottomGap(BuildContext context, SheetBottomBar bar) =>
    viewerSheetBaseBottom +
    sheetBottomInset(
      viewPaddingBottom: MediaQuery.viewPaddingOf(context).bottom,
      bottomBarHeight: bar.height,
      bottomBarVisible: bar.visible,
    );

/// 시트 안 목록의 여백 (좌우 16, 위 0, 아래 24 + [sheetBottomInset])
EdgeInsets viewerSheetListPadding(BuildContext context, SheetBottomBar bar,
        {double horizontal = 16}) =>
    EdgeInsets.fromLTRB(
        horizontal, 0, horizontal, viewerBottomGap(context, bar));

/// 시트 크기 제한: 높이는 화면의 85%까지
BoxConstraints viewerSheetConstraints(BuildContext context,
        {double maxWidth = 640}) =>
    BoxConstraints(
      maxWidth: maxWidth,
      maxHeight: MediaQuery.sizeOf(context).height * viewerSheetMaxHeightFactor,
    );

/// 뷰어 시트 열기: 드래그 손잡이 · 높이 제한 · 시트 안 스크롤
Future<T?> showViewerSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  double maxWidth = 640,
}) =>
    showModalBottomSheet<T>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      constraints: viewerSheetConstraints(context, maxWidth: maxWidth),
      builder: builder,
    );

/// 그림 위 패널(번역 오버레이)이 쓸 수 있는 높이: 위 · 아래 여백을 빼고, 비율 한도 안에서.
/// 낮은 화면에서 한도보다 남은 높이가 작으면 남은 높이까지만 (0 밑으로는 안 내려가요).
/// [bottomInset]은 아래 여백 전체([viewerBottomGap]: 24 + 바 + 시스템 영역), [topGap]은 위 앱 바와의 틈.
double overlayMaxHeight({
  required double available,
  required double topInset,
  required double bottomInset,
  required double factor,
  double topGap = 8,
}) {
  final room = available - topInset - topGap - bottomInset;
  final cap = available * factor;
  final h = room < cap ? room : cap;
  return h < 0 ? 0 : h;
}

/// 자식의 그려진 크기를 알려 줘요 (레이아웃이 끝난 뒤 다음 프레임에, 바뀔 때만)
class SizeReporter extends SingleChildRenderObjectWidget {
  final ValueChanged<Size> onSize;
  const SizeReporter({super.key, required this.onSize, super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSizeReporter(onSize);

  @override
  void updateRenderObject(
          BuildContext context, _RenderSizeReporter renderObject) =>
      renderObject.onSize = onSize;
}

class _RenderSizeReporter extends RenderProxyBox {
  _RenderSizeReporter(this.onSize);
  ValueChanged<Size> onSize;
  Size? _last;

  @override
  void performLayout() {
    super.performLayout();
    final s = size;
    if (s != _last) {
      _last = s;
      SchedulerBinding.instance.addPostFrameCallback((_) => onSize(s));
    }
  }
}
