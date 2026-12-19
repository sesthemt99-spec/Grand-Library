import 'package:material_ui/material_ui.dart';

import '../models.dart';

/// 폰 · 태블릿 · 넓은 화면(PC) 구분. 넓은 화면은 폭 840dp 이상 (향후 데스크톱도 같은 기준)
enum TranslationLayout { phone, tablet, wide }

TranslationLayout translationLayoutFor(double width) => width >= 840
    ? TranslationLayout.wide
    : width >= 600
        ? TranslationLayout.tablet
        : TranslationLayout.phone;

/// `status == "ondemand"` 표시
class OnDemandBadge extends StatelessWidget {
  const OnDemandBadge({super.key});

  @override
  Widget build(BuildContext context) => Container(
        key: const Key('mt-ondemand-badge'),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: const Color(0xFFFFB74D).withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(6),
        ),
        child: const Text('실시간 · 미확정',
            style: TextStyle(
                color: Colors.black87,
                fontSize: 11,
                fontWeight: FontWeight.w600)),
      );
}

/// 쪽 머리: '12쪽' + (실시간이면) 배지 + 쪽 메모
class PageHeader extends StatelessWidget {
  final PageTranslation page;
  final bool showPageNumber;
  final Color color;
  const PageHeader(this.page,
      {super.key, this.showPageNumber = true, this.color = Colors.white70});

  @override
  Widget build(BuildContext context) {
    if (!showPageNumber && !page.isOnDemand && page.note.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Wrap(
        spacing: 6,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (showPageNumber)
            Text('${page.page}쪽', style: TextStyle(color: color, fontSize: 12)),
          if (page.isOnDemand) const OnDemandBadge(),
          if (page.note.isNotEmpty)
            Text(page.note,
                key: const Key('mt-page-note'),
                style: TextStyle(color: color, fontSize: 11)),
        ],
      ),
    );
  }
}

/// 대사 한 줄: 번역(크게) · 원문(작게, 선택) · 메모
class LineTile extends StatelessWidget {
  final TranslationLine line;
  final bool showSource;
  final bool dark;
  const LineTile(this.line,
      {super.key, this.showSource = false, this.dark = true});

  @override
  Widget build(BuildContext context) {
    final main = dark ? Colors.white : Theme.of(context).colorScheme.onSurface;
    final sub =
        dark ? Colors.white60 : Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(line.ko.isEmpty ? line.src : line.ko,
              style: TextStyle(color: main, fontSize: 15, height: 1.35)),
          if (showSource && line.src.isNotEmpty && line.src != line.ko)
            Text(line.src, style: TextStyle(color: sub, fontSize: 12)),
          if (line.hasNote)
            Text('※ ${line.note}',
                key: Key('mt-line-note-${line.id}'),
                style: const TextStyle(color: Color(0xFFFFCC80), fontSize: 11)),
        ],
      ),
    );
  }
}
