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
///   빠져나가기 아이콘(exit_to_app_rounded)
/// 넓은 화면은 아이콘 + 이름(말줄임), 좁은 화면은 아이콘만(이름은 툴팁 · 읽어 주기)
class ReturnButton extends StatelessWidget {
  final String label;
  final bool toList;
  final bool showText;
  final VoidCallback onPressed;

  const ReturnButton({
    super.key,
    required this.label,
    required this.toList,
    required this.showText,
    required this.onPressed,
  });

  static const listIcon = Icons.view_list_rounded;
  static const exitIcon = Icons.exit_to_app_rounded;

  @override
  Widget build(BuildContext context) {
    final icon = Icon(toList ? listIcon : exitIcon);
    final tip = toList ? '작품 목록 "$label"(으)로 돌아가기' : '뷰어를 닫고 "$label"(으)로 나가기';
    if (!showText) {
      return IconButton(tooltip: tip, icon: icon, onPressed: onPressed);
    }
    return Tooltip(
      message: tip,
      child: TextButton.icon(
        onPressed: onPressed,
        icon: icon,
        label: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 160),
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ),
    );
  }
}
