import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../novel_translation_queue.dart';

/// 상단바 아래 1줄 상태 배지: 모드 · 대기 / 진행(n/m, %) / 429 대기(Ns) / 일시정지
/// + 일시정지 · 재개 · 취소
class NovelTranslationBadge extends StatefulWidget {
  final NovelTranslationQueue queue;
  final Color? color;
  const NovelTranslationBadge({super.key, required this.queue, this.color});

  @override
  State<NovelTranslationBadge> createState() => _NovelTranslationBadgeState();
}

class _NovelTranslationBadgeState extends State<NovelTranslationBadge> {
  Timer? _tick;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  /// 429 대기 중엔 1초마다 남은 시간을 다시 그려요
  void _syncTick(NovelQueueState s) {
    if (s == NovelQueueState.rateLimited) {
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else {
      _tick?.cancel();
      _tick = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = widget.queue;
    return ListenableBuilder(
      listenable: q,
      builder: (context, _) {
        _syncTick(q.state);
        final fg = widget.color ?? Theme.of(context).colorScheme.onSurface;
        final canPause = q.busy;
        final canResume = q.state == NovelQueueState.paused ||
            q.state == NovelQueueState.stopped ||
            (q.state == NovelQueueState.idle && !q.complete && q.total > 0);
        final canCancel = q.busy || q.state == NovelQueueState.paused;
        Widget btn(String key, IconData icon, String tip, VoidCallback f) =>
            IconButton(
              key: Key(key),
              tooltip: tip,
              visualDensity: VisualDensity.compact,
              iconSize: 18,
              color: fg,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 28),
              onPressed: f,
              icon: Icon(icon),
            );
        return SizedBox(
          height: 30,
          child: Row(children: [
            const SizedBox(width: 12),
            Icon(Icons.translate_rounded, size: 16, color: fg),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                q.statusLine,
                key: const Key('nt-badge'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: fg),
              ),
            ),
            if (canPause)
              btn('nt-pause', Icons.pause_rounded, '일시정지', () => q.pause()),
            if (canResume)
              btn('nt-resume', Icons.play_arrow_rounded, '재개', q.resume),
            if (canCancel)
              btn('nt-cancel', Icons.close_rounded, '취소', q.cancel),
            const SizedBox(width: 4),
          ]),
        );
      },
    );
  }
}
