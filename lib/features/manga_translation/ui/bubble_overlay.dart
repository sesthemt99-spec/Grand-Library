import 'package:material_ui/material_ui.dart';

import '../bubble_geometry.dart';
import '../models.dart';
import '../translation_settings.dart' show TranslationOverlayMode;
import 'ondemand_badge.dart';

/// 말풍선 좌표가 있는 쪽 하나 (화면에 그려진 그림 사각형과 함께)
class BubblePage {
  final PageTranslation page;

  /// 줌 전, 뷰어 안에서 그림이 그려진 사각형
  final Rect imageRect;
  const BubblePage(this.page, this.imageRect);
}

/// 말풍선 위 번역 칩 · 컷 번호 배지 층. 칩 밖은 터치가 그림으로 가요.
class BubbleLayer extends StatelessWidget {
  final List<BubblePage> pages;
  final Matrix4 transform;
  final TranslationOverlayMode mode;
  const BubbleLayer({
    super.key,
    required this.pages,
    required this.transform,
    required this.mode,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final view = Offset.zero & c.biggest;
        final children = <Widget>[];
        for (final bp in pages) {
          var n = 0;
          for (final l in bp.page.lines) {
            final box = l.box;
            if (box == null) continue;
            n++;
            final r =
                nudgeIntoView(boxToView(box, bp.imageRect, transform), view);
            if (!r.overlaps(view)) continue; // 줌 · 팬으로 화면 밖
            children.add(mode == TranslationOverlayMode.badges
                ? _badge(context, l, n, r, bp.page)
                : BubbleChip(
                    key: Key('mt-bubble-${bp.page.page}-${l.id}'),
                    line: l,
                    rect: r,
                    onDemand: bp.page.isOnDemand));
          }
        }
        return Stack(clipBehavior: Clip.hardEdge, children: children);
      });

  Widget _badge(BuildContext context, TranslationLine l, int n, Rect r,
      PageTranslation pt) {
    const d = 20.0;
    return Positioned(
      left: r.left - 4,
      top: r.top - 4,
      width: d,
      height: d,
      child: GestureDetector(
        key: Key('mt-badge-${pt.page}-$n'),
        behavior: HitTestBehavior.opaque,
        onTap: () =>
            showBubblePopup(context, l, onDemand: pt.isOnDemand, number: n),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: pt.isOnDemand
                ? const Color(0xFFFFB74D)
                : const Color(0xFF8BD5A8),
            shape: BoxShape.circle,
            border: Border.all(color: Colors.black54),
          ),
          child: Center(
            child: Text('$n',
                style: const TextStyle(
                    color: Colors.black,
                    fontSize: 11,
                    fontWeight: FontWeight.w700)),
          ),
        ),
      ),
    );
  }
}

/// 말풍선 하나에 얹는 반투명 칩.
/// - 탭: 번역 ↔ 원문
/// - 길게 누르기: 원문 · 번역 · 메모 팝업
/// - 좁은 말풍선 · 세로쓰기 · 효과음처럼 최소 글자로도 안 들어가면 작은 아이콘 칩 → 탭하면 팝업
class BubbleChip extends StatefulWidget {
  final TranslationLine line;
  final Rect rect;
  final bool onDemand;
  const BubbleChip(
      {super.key,
      required this.line,
      required this.rect,
      this.onDemand = false});

  @override
  State<BubbleChip> createState() => _BubbleChipState();
}

class _BubbleChipState extends State<BubbleChip> {
  bool _source = false;

  @override
  Widget build(BuildContext context) {
    final l = widget.line;
    final text = _source && l.src.isNotEmpty ? l.src : l.ko;
    final r = widget.rect;
    // 측정과 그리기에 같은 글꼴 · 굵기를 써야 끝글자가 다음 줄로 밀리지 않아요
    final style = DefaultTextStyle.of(context).style.merge(TextStyle(
          color: Colors.black87,
          fontStyle: l.isSfx ? FontStyle.italic : FontStyle.normal,
          fontWeight: l.isSfx ? FontWeight.w700 : FontWeight.w500,
          letterSpacing: 0,
        ));
    final fit = fitBubbleText(text, r.size,
        maxFont: l.isSfx ? 14 : 16,
        style: style,
        textScaler: MediaQuery.textScalerOf(context));
    if (fit.fallback) {
      final d = (r.shortestSide.clamp(16.0, 22.0)).toDouble();
      return Positioned(
        left: r.center.dx - d / 2,
        top: r.center.dy - d / 2,
        width: d,
        height: d,
        child: GestureDetector(
          key: Key('mt-bubble-fallback-${l.id}'),
          behavior: HitTestBehavior.opaque,
          onTap: () => showBubblePopup(context, l, onDemand: widget.onDemand),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.85),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.black38),
            ),
            child: Icon(Icons.translate, size: d * 0.6, color: Colors.black87),
          ),
        ),
      );
    }
    // 칩은 말풍선 상자 안에서 글자 크기만큼만 (컷을 덜 가리게), 가운데 정렬
    return Positioned.fromRect(
      rect: r,
      child: Center(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _source = !_source),
          onLongPress: () =>
              showBubblePopup(context, l, onDemand: widget.onDemand),
          child: Container(
            key: Key('mt-bubble-chip-${l.id}'),
            constraints: BoxConstraints(maxWidth: r.width, maxHeight: r.height),
            padding: EdgeInsets.all(fit.padding),
            decoration: BoxDecoration(
              color: Colors.white.withValues(
                  alpha: l.isSfx ? bubbleSfxOpacity : bubbleSpeechOpacity),
              borderRadius: BorderRadius.circular(bubbleRadius(r.size)),
              border: widget.onDemand
                  ? Border.all(
                      color: const Color(0xFFFFB74D).withValues(alpha: 0.85))
                  : null,
            ),
            // 계산한 폭으로 그려 측정과 같은 줄바꿈 (칩은 글자만큼만 → 커지지 않아요)
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: fit.width),
              child: Text(
                fit.ellipsis ? text : fit.text,
                key: Key('mt-bubble-text-${l.id}'),
                maxLines: fit.maxLines,
                // 혹시 넘치면 잘린 글자 대신 …
                overflow: TextOverflow.ellipsis,
                softWrap: true,
                textAlign: TextAlign.center,
                style: style.copyWith(
                    fontSize: fit.fontSize, height: fit.lineHeight),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 원문 · 번역 · 메모 팝업 (좁은 말풍선 폴백 · 길게 누르기 · 배지 탭)
Future<void> showBubblePopup(BuildContext context, TranslationLine l,
        {bool onDemand = false, int? number}) =>
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('mt-bubble-popup'),
        title: Row(children: [
          Text(number == null ? '말풍선' : '$number번'),
          if (onDemand) ...[const SizedBox(width: 8), const OnDemandBadge()],
        ]),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(l.ko, style: Theme.of(ctx).textTheme.titleMedium),
              if (l.src.isNotEmpty && l.src != l.ko) ...[
                const SizedBox(height: 8),
                SelectableText(l.src,
                    style: Theme.of(ctx).textTheme.bodyMedium),
              ],
              if (l.hasNote) ...[
                const SizedBox(height: 8),
                Text('※ ${l.note}', style: Theme.of(ctx).textTheme.bodySmall),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('닫기')),
        ],
      ),
    );
