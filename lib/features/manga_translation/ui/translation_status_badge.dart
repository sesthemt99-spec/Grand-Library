import 'package:material_ui/material_ui.dart';

import '../manga_translation.dart';

/// 화면 위쪽 띠에 1줄로 보이는 짧은 번역 상태 (예: `실시간 · 미확정`, `429`, `HTTP 404`).
/// 보일 것이 없거나 번역 보기가 꺼져 있으면 아무것도 그리지 않아요.
/// 누르면 [onOpenSheet](번역 시트) 또는 [onOpenSettings](설정 · 진단 기록)로 가요.
class TranslationStatusBadge extends StatelessWidget {
  final TranslationSession session;
  final List<int> pages;
  final VoidCallback onOpenSheet;
  final VoidCallback onOpenSettings;
  const TranslationStatusBadge({
    super.key,
    required this.session,
    required this.pages,
    required this.onOpenSheet,
    required this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([session, session.settings]),
        builder: (context, _) {
          final st = session.statusFor(pages);
          if (st == null) return const SizedBox.shrink();
          final color =
              st.error ? const Color(0xFFEF9A9A) : const Color(0xFFFFB74D);
          return Semantics(
            button: true,
            label: '번역 상태: ${st.label}',
            child: GestureDetector(
              key: const Key('mt-status-badge'),
              behavior: HitTestBehavior.opaque,
              onTap: st.target == TranslationStatusTarget.settings
                  ? onOpenSettings
                  : onOpenSheet,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 160),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  st.label,
                  key: const Key('mt-status-badge-text'),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Colors.black87,
                      fontSize: 11,
                      height: 1.2,
                      fontWeight: FontWeight.w600),
                ),
              ),
            ),
          );
        },
      );
}
