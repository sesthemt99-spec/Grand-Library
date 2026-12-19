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
  bool _showSource = true;

  TranslationSession get s => widget.session;

  String _syncLabel() {
    if (!s.settings.remoteEnabled) return 'Drive 연동 꺼짐 · 저장된 번역만';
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

  /// 쪽마다 마지막 결과 (성공 · 실패 · 막힘) — 버튼 바로 아래에 보여요
  final Map<int, ({String text, bool error})> _status = {};

  /// 지금 요청을 막는 이유 (없으면 null)
  String? _blockedReason() => !s.onDemandEnabled
      ? '실시간 보조 번역이 꺼져 있어요'
      : !s.engineConfigured &&
              s.settings.geminiApiKey.isNotEmpty &&
              !s.settings.geminiEnabled
          ? 'Gemini 실시간 API가 꺼져 있어요 (보기 설정 · 설정 > 만화 번역에서 켜기, 키는 그대로)'
          : !s.engineConfigured
              ? '번역 엔진이 준비되지 않았어요 (${s.engineLabel}) · 설정 > 만화 번역 > 실시간 엔진에서 Gemini와 API 키를 넣어 주세요'
              : null;

  void _show(int index, String text, {required bool error}) {
    if (!mounted) return;
    setState(() => _status[index] = (text: text, error: error));
    // 시트를 닫은 뒤에도 남게 스낵바로도
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _ask(VisiblePage v, {bool force = false}) async {
    mtLog('sheet', '${v.index + 1}쪽 실시간 번역 버튼${force ? ' (다시 번역)' : ''}');
    final reason = _blockedReason();
    if (reason != null) {
      mtLog('sheet', '막힘: $reason', error: true);
      _show(v.index, reason, error: true);
      return;
    }
    setState(() {
      _busy.add(v.index);
      _status.remove(v.index);
    });
    try {
      final pt = await s.requestOnDemand(v.index,
          loadImage: () => widget.loadImage(v.index),
          fileName: v.fileName ?? '',
          force: force);
      final boxes = pt.lines.where((l) => l.box != null).length;
      _show(
          v.index,
          pt.lines.isEmpty
              ? '${v.index + 1}쪽: 글자를 찾지 못했어요'
              : '${v.index + 1}쪽: ${pt.lines.length}줄 받았어요 (말풍선 위치 $boxes개) · 기기에 저장',
          error: false);
    } on OnDemandFailure catch (e) {
      _show(v.index, e.userMessage(DateTime.now()), error: true);
    } catch (e) {
      // 어떤 예외도 삼키지 않아요
      mtLog('sheet', '예상 못 한 오류: $e', error: true);
      _show(v.index, '번역하지 못했어요: $e', error: true);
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
      // 확정 번역이 없는 쪽만 (실시간 결과가 있으면 '다시 번역'도)
      if (s.canAskOnDemand(v.index, fileName: v.fileName)) _onDemandControl(v),
      const SizedBox(height: 12),
    ];
  }

  Widget _onDemandControl(VisiblePage v) {
    final st = _status[v.index];
    final busy = _busy.contains(v.index);
    final reason = _blockedReason();
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!s.onDemandEnabled)
          SwitchListTile(
            key: const Key('mt-sheet-ondemand-toggle'),
            contentPadding: EdgeInsets.zero,
            title: const Text('실시간 보조 번역 켜기'),
            subtitle: const Text('누른 쪽 1장만 번역 엔진으로 보내요'),
            value: false,
            onChanged: (v) => s.settings.update((x) => x.onDemand = v),
          ),
        Wrap(spacing: 8, children: [
          // 막혀 있어도 누를 수 있어요: 누르면 이유를 바로 알려 줘요 (무반응 방지)
          FilledButton.tonalIcon(
            key: Key('mt-ondemand-${v.index}'),
            onPressed: busy ? null : () => _ask(v),
            icon: busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.bolt),
            label: Text(
                busy ? '${v.index + 1}쪽 번역 중…' : '${v.index + 1}쪽 실시간 번역 (1장)'),
          ),
          if (s.hasOnDemand(v.index) && !busy)
            TextButton.icon(
              key: Key('mt-ondemand-again-${v.index}'),
              onPressed: () => _ask(v, force: true),
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('다시 번역'),
            ),
        ]),
        if (reason != null && st == null)
          Text(reason,
              key: Key('mt-ondemand-reason-${v.index}'),
              style: theme.textTheme.bodySmall),
        if (st != null)
          Container(
            key: Key('mt-ondemand-status-${v.index}'),
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: st.error
                  ? theme.colorScheme.errorContainer
                  : theme.colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(st.text,
                style: TextStyle(
                    color: st.error
                        ? theme.colorScheme.onErrorContainer
                        : theme.colorScheme.onSecondaryContainer)),
          ),
      ],
    );
  }
}
