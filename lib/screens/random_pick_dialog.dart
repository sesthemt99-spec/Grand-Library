import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../reader/library_store.dart';
import '../reader/random_pick.dart';
import '../reader/reader_settings.dart';
import '../reader/series.dart';

/// 웹 북마크 · 서재 책을 뽑기 후보로
List<PickCandidate> pickCandidates({
  Iterable<PageEntry> web = const [],
  Iterable<BookMeta> books = const [],
  String Function(PageEntry e)? siteName,
}) {
  final rs = ReaderSettings.instance;
  return [
    for (final w in web)
      PickCandidate(
        id: 'w:${w.url}',
        title: w.title,
        tags: w.tags,
        status: w.status,
        finished: w.status == ReadStatus.completed,
        isWeb: true,
        detail: [
          if (siteName != null) siteName(w),
          if ((w.lastEpisodeTitle ?? '').isNotEmpty)
            '마지막: ${w.lastEpisodeTitle}',
        ].join(' · '),
      ),
    for (final b in books)
      () {
        final last = rs.isLoaded ? rs.lastPage(b.path) : 0;
        final pr = bookProgress(b, last);
        return PickCandidate(
          id: 'l:${b.path}',
          title: b.title,
          tags: b.tags,
          status: b.status,
          finished: bookFinished(b, last),
          isWeb: false,
          detail: b.pageCount > 0
              ? '내 파일 · ${(pr * 100).round()}% (${last + 1}/${b.pageCount})'
              : '내 파일',
        );
      }(),
  ];
}

/// "오늘 뭐 볼까?" — 조건에 맞는 작품 하나를 무작위로 골라 미리 보고 바로 열기.
/// [onOpen]에 뽑힌 후보 id ('w:주소' 또는 'l:경로')를 넘겨요.
Future<void> showRandomPick(
  BuildContext context, {
  required List<PickCandidate> candidates,
  required void Function(String id) onOpen,
  PickFilter initial = const PickFilter(),
  Random? random,
}) =>
    showDialog<void>(
      context: context,
      builder: (_) => _RandomPickDialog(
          candidates: candidates,
          onOpen: onOpen,
          initial: initial,
          random: random ?? Random()),
    );

class _RandomPickDialog extends StatefulWidget {
  final List<PickCandidate> candidates;
  final void Function(String id) onOpen;
  final PickFilter initial;
  final Random random;
  const _RandomPickDialog(
      {required this.candidates,
      required this.onOpen,
      required this.initial,
      required this.random});

  @override
  State<_RandomPickDialog> createState() => _RandomPickDialogState();
}

class _RandomPickDialogState extends State<_RandomPickDialog> {
  late PickFilter _f = widget.initial;
  PickCandidate? _pick;

  @override
  void initState() {
    super.initState();
    _roll();
  }

  void _roll() => setState(() => _pick = pickRandom(widget.candidates, _f,
      random: widget.random, avoid: _pick?.id));

  void _change(PickFilter f) {
    _f = f;
    _pick = null;
    _roll();
  }

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    final tags = {for (final c in widget.candidates) ...c.tags}.toList()
      ..sort();
    final hasWeb = widget.candidates.any((c) => c.isWeb);
    final hasLocal = widget.candidates.any((c) => !c.isWeb);
    final count = widget.candidates.where(_f.matches).length;
    Widget status(ReadStatus s) => FilterChip(
          label: Text(s.label),
          selected: _f.statuses.contains(s),
          onSelected: (v) => _change(_f.copyWith(
              statuses:
                  v ? {..._f.statuses, s} : ({..._f.statuses}..remove(s)))),
        );
    final p = _pick;
    return AlertDialog(
      key: const Key('random-pick-dialog'),
      icon: const Icon(Icons.casino_outlined),
      title: const Text('오늘 뭐 볼까?'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(spacing: 6, runSpacing: 4, children: [
                status(ReadStatus.reading),
                status(ReadStatus.onHold),
                status(ReadStatus.ongoing),
                FilterChip(
                  key: const Key('random-unfinished'),
                  label: const Text('안 끝난 것만'),
                  selected: _f.unfinishedOnly,
                  onSelected: (v) => _change(_f.copyWith(unfinishedOnly: v)),
                ),
              ]),
              if (hasWeb && hasLocal) ...[
                const SizedBox(height: 6),
                SegmentedButton<PickSource>(
                  showSelectedIcon: false,
                  style:
                      const ButtonStyle(visualDensity: VisualDensity.compact),
                  segments: const [
                    ButtonSegment(value: PickSource.all, label: Text('전체')),
                    ButtonSegment(value: PickSource.web, label: Text('웹')),
                    ButtonSegment(value: PickSource.local, label: Text('내 파일')),
                  ],
                  selected: {_f.source},
                  onSelectionChanged: (v) =>
                      _change(_f.copyWith(source: v.first)),
                ),
              ],
              if (tags.isNotEmpty) ...[
                const SizedBox(height: 6),
                DropdownButton<String?>(
                  key: const Key('random-tag'),
                  isExpanded: true,
                  value: _f.tag,
                  hint: const Text('태그: 전체'),
                  items: [
                    const DropdownMenuItem<String?>(
                        value: null, child: Text('태그: 전체')),
                    for (final t in tags)
                      DropdownMenuItem<String?>(
                          value: t, child: Text('태그: $t')),
                  ],
                  onChanged: (t) => _change(t == null
                      ? _f.copyWith(clearTag: true)
                      : _f.copyWith(tag: t)),
                ),
              ],
              const SizedBox(height: 10),
              Text('조건에 맞는 작품 $count개',
                  style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
              const SizedBox(height: 6),
              if (p == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text('조건에 맞는 작품이 없어요. 조건을 바꿔 보세요.'),
                )
              else
                Card(
                  key: const Key('random-pick-card'),
                  margin: EdgeInsets.zero,
                  child: ListTile(
                    leading:
                        Icon(p.isWeb ? Icons.public : Icons.folder_outlined),
                    title: Text(p.title,
                        key: const Key('random-pick-title'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                    subtitle: Text([
                      if (p.status != ReadStatus.none) p.status.label,
                      if (p.detail.isNotEmpty) p.detail,
                      if (p.tags.isNotEmpty) p.tags.map((t) => '#$t').join(' '),
                    ].join(' · ')),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('닫기')),
        TextButton.icon(
          key: const Key('random-reroll'),
          icon: const Icon(Icons.refresh),
          onPressed: count == 0 ? null : _roll,
          label: const Text('다시 뽑기'),
        ),
        FilledButton.icon(
          key: const Key('random-open'),
          icon: const Icon(Icons.open_in_new),
          onPressed: p == null
              ? null
              : () {
                  Navigator.pop(context);
                  widget.onOpen(p.id);
                },
          label: const Text('열기'),
        ),
      ],
    );
  }
}

/// 서재 책들만으로 뽑기 (서재 화면 버튼)
Future<void> showLibraryRandomPick(BuildContext context,
        {required void Function(String path) openPath}) =>
    showRandomPick(context,
        candidates: pickCandidates(books: LibraryStore.instance.query()),
        onOpen: (id) => openPath(id.substring(2)));
