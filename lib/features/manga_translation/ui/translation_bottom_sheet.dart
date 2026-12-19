import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../../assist/viewer_sheet.dart';

import '../drive_remote_adapter.dart';
import '../manga_sync_service.dart';
import '../manga_translation.dart';

/// 뷰어의 번역 버튼 → 지금 쪽의 원문 · 번역 · 메모, 오버레이 토글, 실시간 1장 번역.
/// 폰은 전체 폭, 태블릿은 최대 640, 넓은 화면(PC)은 최대 720.
Future<void> showTranslationBottomSheet(
  BuildContext context, {
  required TranslationSession session,
  required List<VisiblePage> pages,
  required Future<Uint8List?> Function(int index) loadImage,
  SheetBottomBar bottomBar = SheetBottomBar.none,
}) {
  final w = MediaQuery.sizeOf(context).width;
  final layout = translationLayoutFor(w);
  // 보기 설정 시트와 같은 규칙: 높이 85%까지 · 시트 안 스크롤 · 하단 바 + 시스템 영역 비키기
  return showViewerSheet<void>(
    context,
    maxWidth: switch (layout) {
      TranslationLayout.phone => double.infinity,
      TranslationLayout.tablet => 640,
      TranslationLayout.wide => 720,
    },
    builder: (_) => TranslationBottomSheet(
        session: session,
        pages: pages,
        loadImage: loadImage,
        bottomBar: bottomBar),
  );
}

class TranslationBottomSheet extends StatefulWidget {
  final TranslationSession session;
  final List<VisiblePage> pages;
  final Future<Uint8List?> Function(int index) loadImage;

  /// 시트를 연 뷰어의 하단 컨트롤 바 (아래 여백 계산용)
  final SheetBottomBar bottomBar;
  const TranslationBottomSheet({
    super.key,
    required this.session,
    required this.pages,
    required this.loadImage,
    this.bottomBar = SheetBottomBar.none,
  });

  @override
  State<TranslationBottomSheet> createState() => _TranslationBottomSheetState();
}

class _TranslationBottomSheetState extends State<TranslationBottomSheet> {
  final Set<int> _busy = {};
  final Map<int, String> _errors = {};
  bool _showSource = true;

  TranslationSession get s => widget.session;

  String _syncLabel() {
    if (s.syncing) return '동기화 중…';
    final e = s.lastError;
    if (e != null) return e.code.message;
    final diff = s.glossaryDiff;
    final g = diff == null || diff.isEmpty ? '' : ' · 용어집 갱신 $diff';
    return switch (s.lastStatus) {
          SyncStatus.updated => '최신 번역을 받았어요',
          SyncStatus.unchanged => '최신 상태예요',
          SyncStatus.keptNewer => '기기의 번역이 더 새것이라 그대로 뒀어요',
          SyncStatus.notFound => '이 화의 확정 번역이 아직 없어요',
          SyncStatus.failed => RemoteErrorCode.offline.message,
          null => s.chapter == null ? '불러오는 중…' : '저장된 번역',
        } +
        g;
  }

  Future<void> _ask(VisiblePage v) async {
    setState(() {
      _busy.add(v.index);
      _errors.remove(v.index);
    });
    try {
      await s.requestOnDemand(v.index,
          loadImage: () => widget.loadImage(v.index),
          fileName: v.fileName ?? '');
    } on OnDemandFailure catch (e) {
      _errors[v.index] = e.userMessage(DateTime.now());
    } finally {
      if (mounted) setState(() => _busy.remove(v.index));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([s, s.settings]),
      builder: (context, _) => ListView(
        key: const Key('mt-sheet'),
        shrinkWrap: true,
        padding: viewerSheetListPadding(context, widget.bottomBar),
        children: [
          Row(children: [
            const Icon(Icons.translate),
            const SizedBox(width: 8),
            Expanded(
              child: Text('${s.ref.series} · ${s.ref.chapterFolder}',
                  style: theme.textTheme.titleMedium),
            ),
            IconButton(
              key: const Key('mt-refresh'),
              tooltip: '다시 동기화',
              onPressed: s.syncing ? null : s.refresh,
              icon: const Icon(Icons.sync),
            ),
          ]),
          Text(_syncLabel(),
              key: const Key('mt-sync-label'),
              style: theme.textTheme.bodySmall),
          SwitchListTile(
            key: const Key('mt-overlay-toggle'),
            contentPadding: EdgeInsets.zero,
            title: const Text('그림 위에 번역 보기'),
            value: s.overlayOn,
            onChanged: s.setOverlay,
          ),
          SegmentedButton<TranslationOverlayMode>(
            key: const Key('mt-sheet-overlay-mode'),
            showSelectedIcon: false,
            segments: [
              for (final m in TranslationOverlayMode.values)
                ButtonSegment(value: m, label: Text(m.label)),
            ],
            selected: {s.settings.overlayMode},
            onSelectionChanged: (v) =>
                s.settings.update((x) => x.overlayMode = v.first),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('원문도 함께 보기'),
            value: _showSource,
            onChanged: (v) => setState(() => _showSource = v),
          ),
          const Divider(),
          for (final v in widget.pages) ..._pageSection(context, v),
        ],
      ),
    );
  }

  List<Widget> _pageSection(BuildContext context, VisiblePage v) {
    final pt = s.pageFor(v.index, fileName: v.fileName);
    final theme = Theme.of(context);
    return [
      if (pt != null) ...[
        PageHeader(pt, color: theme.colorScheme.onSurfaceVariant),
        for (final l in pt.lines)
          LineTile(l, showSource: _showSource, dark: false),
      ] else
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text('${v.index + 1}쪽: 확정 번역이 없어요',
              style: theme.textTheme.bodyMedium),
        ),
      if (pt == null && s.canAskOnDemand(v.index, fileName: v.fileName))
        _onDemandControl(v),
      const SizedBox(height: 12),
    ];
  }

  Widget _onDemandControl(VisiblePage v) {
    final err = _errors[v.index];
    final String? reason = !s.onDemandEnabled
        ? '실시간 보조 번역이 꺼져 있어요 (설정 > 읽기 · 뷰어 > 만화 번역)'
        : !s.engineConfigured
            ? '번역 엔진: ${s.engineLabel}'
            : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FilledButton.tonalIcon(
          key: Key('mt-ondemand-${v.index}'),
          onPressed:
              reason != null || _busy.contains(v.index) ? null : () => _ask(v),
          icon: _busy.contains(v.index)
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.bolt),
          label: Text('${v.index + 1}쪽 실시간 번역 (1장)'),
        ),
        if (reason != null)
          Text(reason,
              key: Key('mt-ondemand-reason-${v.index}'),
              style: Theme.of(context).textTheme.bodySmall),
        if (err != null)
          Text(err,
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ],
    );
  }
}
