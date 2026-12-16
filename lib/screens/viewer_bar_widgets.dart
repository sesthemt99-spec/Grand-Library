import 'package:material_ui/material_ui.dart';

/// 웹 뷰어 하단 바 왼쪽: 방문 순서 '현재 / 전체' (예: 3 / 5).
/// 현재 번호는 굵고 진하게, 전체는 옅게. 숫자는 고정폭이라 바뀌어도 흔들리지 않고,
/// 큰 숫자는 칸 안에 맞게 줄어들어요. 누르는 영역은 최소 48×40.
class NavPositionBadge extends StatelessWidget {
  final int current;
  final int total;
  final VoidCallback? onTap;

  const NavPositionBadge({
    super.key,
    required this.current,
    required this.total,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // 기록을 아직 못 읽었으면 1 / 1
    final cur = total <= 0 ? 1 : current.clamp(1, total);
    final all = total <= 0 ? 1 : total;
    const num = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);
    return Semantics(
      button: true,
      label: '방문 순서 $cur번째, 전체 $all개. 눌러서 방문 기록 보기',
      excludeSemantics: true,
      child: Tooltip(
        message: '방문 순서 $cur번째 / 전체 $all · 눌러서 방문 기록 보기',
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 40),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.6),
                  border: Border.all(color: cs.outlineVariant),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text.rich(
                      TextSpan(style: num, children: [
                        TextSpan(
                          text: '$cur',
                          style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: cs.primary),
                        ),
                        TextSpan(
                          text: ' / $all',
                          style: TextStyle(
                              fontSize: 13, color: cs.onSurfaceVariant),
                        ),
                      ]),
                      key: const ValueKey('nav-position-text'),
                      maxLines: 1,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 웹 뷰어 오른쪽: 돌아가기 버튼.
/// - 같은 사이트 안 작품 목록으로: 목록 아이콘(view_list_rounded)
/// - 뷰어를 닫고 앱의 이전 화면(서비스 목록 · 북마크 · 최근 기록 · 서재)으로:
///   원 안의 왼쪽 화살표(arrow_circle_left_outlined). 옆의 ☆ · 새로고침 같은
///   선 아이콘과 굵기가 맞고, 꽉 찬 rounded보다 작은 크기에서도 화살표가 또렷해요.
/// 넓은 화면은 아이콘 + 이름(말줄임), 좁은 화면은 아이콘만(이름은 툴팁 · 읽어 주기)
class ReturnButton extends StatelessWidget {
  final String label;
  final bool toList;
  final bool showText;
  final bool compact;
  final VoidCallback onPressed;

  const ReturnButton({
    super.key,
    required this.label,
    required this.toList,
    required this.showText,
    required this.onPressed,
    this.compact = false,
  });

  static const listIcon = Icons.view_list_rounded;
  static const exitIcon = Icons.arrow_circle_left_outlined;

  @override
  Widget build(BuildContext context) {
    // 다른 하단 아이콘과 같은 크기(24)
    final icon =
        Icon(toList ? listIcon : exitIcon, size: ViewerBottomBar.iconSize);
    final tip = toList ? '작품 목록 "$label"(으)로 돌아가기' : '뷰어를 닫고 "$label"(으)로 나가기';
    if (!showText) {
      return ViewerBottomBar.action(
          tooltip: tip, icon: icon, onPressed: onPressed, compact: compact);
    }
    return Tooltip(
      message: tip,
      child: TextButton.icon(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 40),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          iconSize: ViewerBottomBar.iconSize,
        ),
        onPressed: onPressed,
        icon: icon,
        label: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: ViewerBottomBar.labelMax),
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
  }
}

/// 하단 바를 폭에 맞춰 줄이는 계획.
/// 좁아질 때 줄이는 순서(위가 먼저):
///  1) 돌아가기 버튼의 이름 글자를 숨기고 아이콘만
///  2) 버튼 크기를 촘촘하게 (48 → 40)
///  3) 새로고침을 ⋮ 메뉴로
/// 방문 위치 배지와 ‹ › · 돌아가기 · ☆ · ⋮ 는 끝까지 남고 서로 겹치지 않아요.
class BottomBarPlan {
  final bool returnText;
  final bool compact;
  final bool refreshInMenu;
  const BottomBarPlan({
    required this.returnText,
    required this.compact,
    required this.refreshInMenu,
  });

  @override
  String toString() =>
      'BottomBarPlan(text: $returnText, compact: $compact, refreshInMenu: $refreshInMenu)';
}

BottomBarPlan planBottomBar(double width) {
  const b = ViewerBottomBar.badgeWidth;
  double need(
      {required bool text, required bool compact, required bool refresh}) {
    final btn =
        compact ? ViewerBottomBar.compactButton : ViewerBottomBar.button;
    final count = refresh ? 5 : 4; // ‹ › (새로고침) ☆ ⋮
    final ret = text ? ViewerBottomBar.labelMax + 58 : btn;
    // 칸 사이 최소 간격 4 × 7칸 + 양 끝 여백
    return b + btn * count + ret + 4.0 * 7 + 16;
  }

  if (width >= need(text: true, compact: false, refresh: true)) {
    return const BottomBarPlan(
        returnText: true, compact: false, refreshInMenu: false);
  }
  if (width >= need(text: false, compact: false, refresh: true)) {
    return const BottomBarPlan(
        returnText: false, compact: false, refreshInMenu: false);
  }
  if (width >= need(text: false, compact: true, refresh: true)) {
    return const BottomBarPlan(
        returnText: false, compact: true, refreshInMenu: false);
  }
  return const BottomBarPlan(
      returnText: false, compact: true, refreshInMenu: true);
}

/// 웹 뷰어 하단 바: [방문 위치] [‹] [›] [돌아가기] [새로고침] [☆] [⋮]
/// 엄지가 닿는 아래쪽에 고르게 놓고, 기기 내비게이션 바 · 제스처 영역
/// (viewPadding.bottom) 위로 올려서 바닥에 붙거나 잘리지 않아요.
class ViewerBottomBar extends StatelessWidget {
  static const double iconSize = 24;
  static const double button = 48; // 기본 터치 영역
  static const double compactButton = 40; // 좁은 화면
  static const double height = 56; // 버튼 줄 높이 (아래 인셋 제외)
  static const double badgeWidth = 76;
  static const double labelMax = 140;

  final int navCurrent;
  final int navTotal;
  final VoidCallback? onNavTap;
  final bool canBack;
  final bool canForward;
  final VoidCallback onBack;
  final VoidCallback onForward;
  final String returnLabel;
  final bool returnToList;
  final VoidCallback onReturn;
  final VoidCallback onRefresh;
  final bool bookmarked;
  final VoidCallback onBookmark;

  /// ⋮ 메뉴. 인자: 새로고침을 메뉴에 넣어야 하는지
  final Widget Function(bool refreshInMenu) menu;

  const ViewerBottomBar({
    super.key,
    required this.navCurrent,
    required this.navTotal,
    this.onNavTap,
    required this.canBack,
    required this.canForward,
    required this.onBack,
    required this.onForward,
    required this.returnLabel,
    required this.returnToList,
    required this.onReturn,
    required this.onRefresh,
    required this.bookmarked,
    required this.onBookmark,
    required this.menu,
  });

  /// 아이콘 버튼 하나 (크기 · 터치 영역 통일)
  static Widget action({
    required String tooltip,
    required Widget icon,
    required VoidCallback? onPressed,
    bool compact = false,
  }) {
    final s = compact ? compactButton : button;
    return IconButton(
      tooltip: tooltip,
      icon: icon,
      iconSize: iconSize,
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      constraints: BoxConstraints.tightFor(width: s, height: s),
      style:
          IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
    );
  }

  /// 기기 아래쪽 가림 (내비게이션 바 · 제스처 막대). 키보드는 제외.
  static double bottomInset(BuildContext context) {
    final v = MediaQuery.viewPaddingOf(context).bottom;
    final p = MediaQuery.paddingOf(context).bottom;
    return v > p ? v : p;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final mq = MediaQuery.of(context);
    final inset = bottomInset(context);
    return Material(
      key: const ValueKey('viewer-bottom-bar'),
      color: cs.surfaceContainer,
      child: DecoratedBox(
        decoration: BoxDecoration(
            border: Border(top: BorderSide(color: cs.outlineVariant))),
        child: Padding(
          // 아래: 내비게이션 바 · 제스처 영역 위로. 옆: 가로 화면의 노치 · 내비 바
          padding: EdgeInsets.only(
            bottom: inset,
            left: mq.viewPadding.left,
            right: mq.viewPadding.right,
          ),
          child: SizedBox(
            height: height,
            child: LayoutBuilder(builder: (context, c) {
              final plan = planBottomBar(c.maxWidth);
              final s = plan.compact ? compactButton : button;
              Widget act(String tip, IconData icon, VoidCallback? onPressed) =>
                  action(
                      tooltip: tip,
                      icon: Icon(icon),
                      onPressed: onPressed,
                      compact: plan.compact);
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  key: const ValueKey('bottom-bar-actions'),
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    SizedBox(
                      width: badgeWidth,
                      child: Center(
                        child: NavPositionBadge(
                            current: navCurrent,
                            total: navTotal,
                            onTap: onNavTap),
                      ),
                    ),
                    act('사이트 안 이전 페이지', Icons.chevron_left,
                        canBack ? onBack : null),
                    act('사이트 안 다음 페이지', Icons.chevron_right,
                        canForward ? onForward : null),
                    ReturnButton(
                      label: returnLabel,
                      toList: returnToList,
                      showText: plan.returnText,
                      compact: plan.compact,
                      onPressed: onReturn,
                    ),
                    if (!plan.refreshInMenu)
                      act('새로고침', Icons.refresh, onRefresh),
                    act(
                        bookmarked ? '책갈피 해제' : '책갈피',
                        bookmarked ? Icons.star : Icons.star_border,
                        onBookmark),
                    SizedBox(
                      width: s,
                      height: s,
                      child: Center(child: menu(plan.refreshInMenu)),
                    ),
                  ],
                ),
              );
            }),
          ),
        ),
      ),
    );
  }
}

/// 웹 뷰어 본문 + 하단 바 배치.
/// - 웹뷰 영역은 하단 바 '바로 위'에서 끝나요 (바 · 기기 내비게이션 바 뒤로 겹쳐 들어가지 않음).
///   그래서 페이지의 오른쪽 아래 고정 버튼(^/v 화살표 등)이 바에 가리지 않아요.
/// - [barVisible]이 false면(아래로 스크롤) 바가 아래로 미끄러져 숨고, 웹뷰는 내비게이션/제스처
///   영역 바로 위까지 넓어져요. 숨길 땐 웹뷰를 먼저 넓히고 바가 그 위를 덮으며 내려가고,
///   보일 땐 바가 올라온 뒤에 웹뷰를 줄여서 — 페이지 내용이 튀거나 빈 틈이 생기지 않아요.
///   (웹뷰 위쪽 끝은 그대로라 보던 내용이 움직이지 않아요)
/// - 하단 바가 없으면(전체화면): 기기 내비게이션/제스처 영역(viewPadding.bottom)만 비우고,
///   없으면 화면 끝까지.
/// - 키보드가 뜨면 바를 숨기고 웹뷰가 키보드 바로 위에서 끝나요.
class ViewerBodyLayout extends StatefulWidget {
  final Widget body;
  final Widget? bottomBar;

  /// 하단 바를 보일지 (자동 숨김). [bottomBar]가 있을 때만 의미가 있어요.
  final bool barVisible;

  /// 웹뷰 영역 크기가 바뀔 때 (페이지에 보이는 크기를 알려 줄 때 사용)
  final ValueChanged<Size>? onBodySize;

  /// 키보드가 떠 있는지. Scaffold가 본문에서 키보드 높이를 빼고 알려 주지 않아서
  /// Scaffold 바깥(화면 전체)의 MediaQuery로 판단해 넘겨줘요.
  final bool keyboardOpen;

  static const Duration slide = Duration(milliseconds: 200);

  const ViewerBodyLayout({
    super.key,
    required this.body,
    this.bottomBar,
    this.barVisible = true,
    this.onBodySize,
    this.keyboardOpen = false,
  });

  @override
  State<ViewerBodyLayout> createState() => _ViewerBodyLayoutState();
}

class _ViewerBodyLayoutState extends State<ViewerBodyLayout>
    with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(
    vsync: this,
    duration: ViewerBodyLayout.slide,
    value: widget.barVisible ? 1 : 0,
  );

  /// 웹뷰가 바 위에서 끝나는지 (바가 다 올라온 뒤에만 true)
  late bool _webAboveBar = widget.barVisible;

  @override
  void didUpdateWidget(ViewerBodyLayout old) {
    super.didUpdateWidget(old);
    if (old.barVisible == widget.barVisible) return;
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (!widget.barVisible) {
      // 숨김: 웹뷰를 먼저 넓히고(바가 덮고 있음) 바가 내려가요
      _webAboveBar = false;
      reduce ? _a.value = 0 : _a.reverse();
    } else {
      // 보임: 바가 올라온 뒤 웹뷰를 줄여요
      if (reduce) {
        _a.value = 1;
        _webAboveBar = true;
      } else {
        _a.forward().whenCompleteOrCancel(() {
          if (mounted && widget.barVisible && !_webAboveBar) {
            setState(() => _webAboveBar = true);
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final keyboard =
        widget.keyboardOpen || MediaQuery.viewInsetsOf(context).bottom > 0;
    final bar = keyboard ? null : widget.bottomBar;
    // 내비게이션/제스처 영역 (키보드가 떠 있으면 그 밑이라 비울 필요 없음)
    final inset = keyboard ? 0.0 : ViewerBottomBar.bottomInset(context);
    final barH = ViewerBottomBar.height + inset;
    final webBottom = bar != null && _webAboveBar ? barH : inset;
    final web = LayoutBuilder(builder: (context, c) {
      final size = c.biggest;
      final cb = widget.onBodySize;
      if (cb != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => cb(size));
      }
      // 웹뷰 영역 안쪽 위젯(떠 있는 버튼 등)은 아래 인셋을 다시 비우지 않게
      return MediaQuery.removePadding(
        context: context,
        removeBottom: true,
        child: MediaQuery.removeViewInsets(
          context: context,
          removeBottom: true,
          child: KeyedSubtree(
              key: const ValueKey('viewer-web-area'), child: widget.body),
        ),
      );
    });
    return Stack(children: [
      Positioned(left: 0, right: 0, top: 0, bottom: webBottom, child: web),
      if (inset > 0)
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: inset,
          child: ColoredBox(
            key: const ValueKey('viewer-bottom-gap'),
            color: Theme.of(context).colorScheme.surface,
          ),
        ),
      if (bar != null)
        AnimatedBuilder(
          animation: _a,
          builder: (context, child) => Positioned(
            left: 0,
            right: 0,
            bottom: -(1 - Curves.easeOutCubic.transform(_a.value)) * barH,
            height: barH,
            // 다 숨으면 누름 · 읽어 주기에서 빠져요
            child: _a.value == 0
                ? ExcludeSemantics(child: IgnorePointer(child: child))
                : child!,
          ),
          child: bar,
        ),
    ]);
  }
}
