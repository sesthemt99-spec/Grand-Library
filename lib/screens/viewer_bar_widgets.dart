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
/// - 하단 바를 숨기면(전체화면): 기기 내비게이션/제스처 영역(viewPadding.bottom)이 있으면
///   그만큼만 비우고, 없으면 화면 끝까지 — 남는 빈 여백 없이.
/// - 키보드가 뜨면 바를 숨기고 웹뷰가 키보드 바로 위에서 끝나요.
class ViewerBodyLayout extends StatelessWidget {
  final Widget body;
  final Widget? bottomBar;

  /// 웹뷰 영역 크기가 바뀔 때 (페이지에 보이는 크기를 알려 줄 때 사용)
  final ValueChanged<Size>? onBodySize;

  /// 키보드가 떠 있는지. Scaffold가 본문에서 키보드 높이를 빼고 알려 주지 않아서
  /// Scaffold 바깥(화면 전체)의 MediaQuery로 판단해 넘겨줘요.
  final bool keyboardOpen;

  const ViewerBodyLayout({
    super.key,
    required this.body,
    this.bottomBar,
    this.onBodySize,
    this.keyboardOpen = false,
  });

  @override
  Widget build(BuildContext context) {
    final keyboard =
        keyboardOpen || MediaQuery.viewInsetsOf(context).bottom > 0;
    final bar = keyboard ? null : bottomBar;
    // 바가 없을 때만 직접 비움 (바는 스스로 인셋 위로 올라가요). 키보드가 떠 있으면
    // 내비게이션 바는 키보드 밑이라 비울 필요 없음.
    final gap =
        bar != null || keyboard ? 0.0 : ViewerBottomBar.bottomInset(context);
    return Column(children: [
      Expanded(
        child: LayoutBuilder(builder: (context, c) {
          final size = c.biggest;
          if (onBodySize != null) {
            WidgetsBinding.instance
                .addPostFrameCallback((_) => onBodySize!(size));
          }
          // 웹뷰 영역 안쪽 위젯(떠 있는 버튼 등)은 아래 인셋을 다시 비우지 않게
          return MediaQuery.removePadding(
            context: context,
            removeBottom: true,
            child: MediaQuery.removeViewInsets(
              context: context,
              removeBottom: true,
              child: KeyedSubtree(
                  key: const ValueKey('viewer-web-area'), child: body),
            ),
          );
        }),
      ),
      if (bar != null) bar,
      if (gap > 0)
        ColoredBox(
          key: const ValueKey('viewer-bottom-gap'),
          color: Theme.of(context).colorScheme.surface,
          child: SizedBox(height: gap, width: double.infinity),
        ),
    ]);
  }
}
