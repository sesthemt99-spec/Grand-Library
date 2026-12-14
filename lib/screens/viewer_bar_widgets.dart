import 'package:material_ui/material_ui.dart';

/// 웹 뷰어 왼쪽 위: 방문 순서 '현재 / 전체' (예: 3 / 5).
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
    // 다른 상단 아이콘과 같은 크기(24)
    final icon =
        Icon(toList ? listIcon : exitIcon, size: ViewerTopBar.iconSize);
    final tip = toList ? '작품 목록 "$label"(으)로 돌아가기' : '뷰어를 닫고 "$label"(으)로 나가기';
    if (!showText) {
      return ViewerTopBar.action(
          tooltip: tip, icon: icon, onPressed: onPressed, compact: compact);
    }
    return Tooltip(
      message: tip,
      child: TextButton.icon(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 40),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          iconSize: ViewerTopBar.iconSize,
        ),
        onPressed: onPressed,
        icon: icon,
        label: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: ViewerTopBar.labelMax),
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
  }
}

/// 상단 바를 폭에 맞춰 줄이는 계획.
/// 좁아질 때 줄이는 순서(위가 먼저):
///  1) 제목이 줄어들고 '…' (가장 먼저, 최소 너비까지)
///  2) 돌아가기 버튼의 이름 글자를 숨기고 아이콘만
///  3) 버튼 간격 · 크기를 촘촘하게 (48 → 40)
///  4) 새로고침을 ⋮ 메뉴로, 제목 아래 주소 줄 숨김
/// 방문 위치 배지와 ‹ › · 돌아가기 · ☆ · ⋮ 는 끝까지 남고 서로 겹치지 않아요.
class TopBarPlan {
  final bool returnText;
  final bool compact;
  final bool refreshInMenu;
  final bool showHost;
  const TopBarPlan({
    required this.returnText,
    required this.compact,
    required this.refreshInMenu,
    required this.showHost,
  });

  @override
  String toString() =>
      'TopBarPlan(text: $returnText, compact: $compact, refreshInMenu: $refreshInMenu, host: $showHost)';
}

TopBarPlan planTopBar(double width) {
  // 필요한 폭 (배지 76 + 사이 간격 + 제목 최소 + 버튼들)
  const badge = ViewerTopBar.badgeWidth;
  double need(
      {required bool text, required bool compact, required bool refresh}) {
    final btn = compact ? ViewerTopBar.compactButton : ViewerTopBar.button;
    final gap = compact ? 4.0 : ViewerTopBar.gap;
    final count = refresh ? 5 : 4; // ‹ › (새로고침) ☆ ⋮
    final ret = text ? ViewerTopBar.labelMax + 58 : btn;
    return badge + gap * 2 + ViewerTopBar.titleMin + btn * count + ret + 8;
  }

  if (width >= need(text: true, compact: false, refresh: true)) {
    return const TopBarPlan(
        returnText: true, compact: false, refreshInMenu: false, showHost: true);
  }
  if (width >= need(text: false, compact: false, refresh: true)) {
    return const TopBarPlan(
        returnText: false,
        compact: false,
        refreshInMenu: false,
        showHost: true);
  }
  if (width >= need(text: false, compact: true, refresh: true)) {
    return const TopBarPlan(
        returnText: false, compact: true, refreshInMenu: false, showHost: true);
  }
  return const TopBarPlan(
      returnText: false, compact: true, refreshInMenu: true, showHost: false);
}

/// 웹 뷰어 상단 바 내용 전체: [방문 위치] [제목 · 주소] [‹ › 돌아가기 새로고침 ☆ ⋮]
/// 폭은 [planTopBar]로 나눠요. 제목은 남는 자리만 쓰고 '…'로 줄어들어,
/// 왼쪽 배지와 오른쪽 버튼이 서로 침범하지 않아요.
class ViewerTopBar extends StatelessWidget {
  static const double iconSize = 24;
  static const double button = 48; // 기본 터치 영역
  static const double compactButton = 40; // 좁은 화면
  static const double gap = 8;
  static const double badgeWidth = 76;
  static const double titleMin = 88;
  static const double labelMax = 140;

  final int navCurrent;
  final int navTotal;
  final VoidCallback? onNavTap;
  final String title;
  final String host;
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

  const ViewerTopBar({
    super.key,
    required this.navCurrent,
    required this.navTotal,
    this.onNavTap,
    required this.title,
    required this.host,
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

  /// 상단 아이콘 버튼 하나 (크기 · 터치 영역 통일)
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

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final plan = planTopBar(c.maxWidth);
      final g = plan.compact ? 4.0 : gap;
      Widget act(String tip, IconData icon, VoidCallback? onPressed,
              {Key? key}) =>
          KeyedSubtree(
            key: key,
            child: action(
                tooltip: tip,
                icon: Icon(icon),
                onPressed: onPressed,
                compact: plan.compact),
          );
      return Row(children: [
        SizedBox(
          width: badgeWidth,
          child: Center(
            child: NavPositionBadge(
                current: navCurrent, total: navTotal, onTap: onNavTap),
          ),
        ),
        SizedBox(width: g),
        // 제목: 남는 자리만, 넘치면 '…'
        Expanded(
          child: Column(
            key: const ValueKey('top-bar-title'),
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16)),
              if (plan.showHost && host.isNotEmpty)
                Text(host,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall),
            ],
          ),
        ),
        SizedBox(width: g),
        Row(
          key: const ValueKey('top-bar-actions'),
          mainAxisSize: MainAxisSize.min,
          children: [
            act('사이트 안 이전 페이지', Icons.chevron_left, canBack ? onBack : null),
            act('사이트 안 다음 페이지', Icons.chevron_right,
                canForward ? onForward : null),
            ReturnButton(
              label: returnLabel,
              toList: returnToList,
              showText: plan.returnText,
              compact: plan.compact,
              onPressed: onReturn,
            ),
            if (!plan.refreshInMenu) act('새로고침', Icons.refresh, onRefresh),
            act(bookmarked ? '책갈피 해제' : '책갈피',
                bookmarked ? Icons.star : Icons.star_border, onBookmark),
            SizedBox(
              width: plan.compact ? compactButton : button,
              height: plan.compact ? compactButton : button,
              child: Center(child: menu(plan.refreshInMenu)),
            ),
          ],
        ),
        SizedBox(width: plan.compact ? 2 : 4),
      ]);
    });
  }
}
