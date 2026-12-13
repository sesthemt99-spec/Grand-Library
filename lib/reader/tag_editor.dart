import 'package:material_ui/material_ui.dart';

import 'library_store.dart';

/// 태그 편집 시트.
/// - 책 1권: 제목 바꾸기 + 태그 추가/삭제
/// - 여러 권(일괄): 모두에게 태그 더하기, 일부에만 있는 태그를 모두에게 맞추기,
///   태그를 모두에게서 빼기
/// 바꾼 내용은 누르는 즉시 저장돼요 (저장 버튼 없음).
Future<void> showTagEditor(BuildContext context, List<String> paths) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => Padding(
      padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: TagEditor(paths: paths),
    ),
  );
}

class TagEditor extends StatefulWidget {
  final List<String> paths;
  const TagEditor({super.key, required this.paths});

  @override
  State<TagEditor> createState() => _TagEditorState();
}

class _TagEditorState extends State<TagEditor> {
  final lib = LibraryStore.instance;
  final _input = TextEditingController();
  final _focus = FocusNode();
  late final TextEditingController _title;

  bool get _single => widget.paths.length == 1;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(
        text: _single ? lib[widget.paths.first]?.title ?? '' : '');
  }

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    _title.dispose();
    super.dispose();
  }

  /// 입력칸 내용을 태그로 추가 (쉼표로 여러 개 가능)
  void _commitInput([String? text]) {
    final parts = (text ?? _input.text).split(',');
    lib.addTags(widget.paths, parts);
    _input.clear();
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: Listenable.merge([lib, _input]),
      builder: (context, _) {
        final counts = lib.tagCounts(widget.paths);
        final n = widget.paths.length;
        final q = normalizeTag(_input.text.split(',').last);
        final suggestions = [
          for (final e in lib.allTags)
            if ((counts[e.key] ?? 0) < n && (q.isEmpty || e.key.contains(q)))
              e.key
        ].take(16).toList();

        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_single ? '책 정보 · 태그' : '$n권 태그 한 번에 편집',
                    style: text.titleMedium),
                if (_single) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _title,
                    onChanged: (v) => lib.rename(widget.paths.first, v),
                    decoration: const InputDecoration(
                      labelText: '제목',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Text(
                  _single
                      ? '붙은 태그 (x를 누르면 빠져요)'
                      : '붙은 태그 · 숫자는 이 태그가 있는 권 수 '
                          '(누르면 모두에게, x는 모두에게서 빼기)',
                  style: text.bodySmall,
                ),
                const SizedBox(height: 6),
                if (counts.isEmpty)
                  Text('아직 태그가 없어요.',
                      style: text.bodyMedium?.copyWith(color: cs.outline))
                else
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final e in (counts.entries.toList()
                      ..sort((a, b) => a.key.compareTo(b.key))))
                      InputChip(
                        label: Text(_single || e.value == n
                            ? e.key
                            : '${e.key}  ${e.value}/$n'),
                        // 일부 책에만 있으면 옅게 표시하고, 누르면 모두에게 붙여요
                        selected: e.value == n,
                        showCheckmark: false,
                        onPressed: e.value == n
                            ? null
                            : () => lib.addTags(widget.paths, [e.key]),
                        onDeleted: () =>
                            lib.removeTagFrom(widget.paths, e.key),
                        deleteButtonTooltipMessage: '태그 빼기',
                      ),
                  ]),
                const SizedBox(height: 16),
                TextField(
                  controller: _input,
                  focusNode: _focus,
                  autofocus: !_single,
                  textInputAction: TextInputAction.done,
                  onSubmitted: _commitInput,
                  onChanged: (v) {
                    if (v.endsWith(',')) _commitInput(v);
                  },
                  decoration: InputDecoration(
                    labelText: '태그 추가',
                    hintText: '입력 후 엔터 · 쉼표로 여러 개',
                    prefixIcon: const Icon(Icons.sell_outlined),
                    suffixIcon: IconButton(
                      tooltip: '추가',
                      icon: const Icon(Icons.add),
                      onPressed: _input.text.trim().isEmpty
                          ? null
                          : () => _commitInput(),
                    ),
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                if (suggestions.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text('추천 태그 (누르면 바로 붙어요)', style: text.bodySmall),
                  const SizedBox(height: 6),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final t in suggestions)
                      ActionChip(
                        avatar: const Icon(Icons.add, size: 16),
                        label: Text(t),
                        onPressed: () {
                          lib.addTags(widget.paths, [t]);
                          _input.clear();
                        },
                      ),
                  ]),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 서재 전체 태그 관리: 검색에 넣기 · 즐겨찾는 태그 · 이름 바꾸기 · 지우기
Future<void> showAllTagsSheet(
  BuildContext context, {
  required void Function(String tag, {bool exclude}) onSearch,
}) {
  final lib = LibraryStore.instance;
  return showModalBottomSheet(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.6,
      builder: (context, scroll) => ListenableBuilder(
        listenable: lib,
        builder: (context, _) {
          final tags = lib.allTags;
          if (tags.isEmpty) {
            return const Padding(
              padding: EdgeInsets.all(24),
              child: Text('아직 태그가 없어요. 책 카드의 태그 버튼으로 붙여 보세요.'),
            );
          }
          return ListView(controller: scroll, children: [
            for (final e in tags)
              ListTile(
                leading: IconButton(
                  tooltip: '즐겨찾는 태그',
                  icon: Icon(lib.favoriteTags.contains(e.key)
                      ? Icons.star
                      : Icons.star_border),
                  onPressed: () => lib.toggleFavoriteTag(e.key),
                ),
                title: Text(e.key),
                subtitle: Text('${e.value}권'),
                onTap: () {
                  Navigator.pop(sheet);
                  onSearch(e.key);
                },
                trailing: PopupMenuButton<String>(
                  onSelected: (v) async {
                    switch (v) {
                      case 'exclude':
                        Navigator.pop(sheet);
                        onSearch(e.key, exclude: true);
                      case 'rename':
                        final to = await _askText(context, '태그 이름 바꾸기', e.key);
                        if (to != null) lib.renameTag(e.key, to);
                      case 'delete':
                        lib.deleteTag(e.key);
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'exclude', child: Text('이 태그 빼고 검색')),
                    PopupMenuItem(value: 'rename', child: Text('이름 바꾸기')),
                    PopupMenuItem(value: 'delete', child: Text('모든 책에서 지우기')),
                  ],
                ),
              ),
          ]);
        },
      ),
    ),
  );
}

Future<String?> _askText(BuildContext context, String title, String init) {
  final c = TextEditingController(text: init);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: c,
        autofocus: true,
        onSubmitted: (v) => Navigator.pop(ctx, v),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, c.text),
            child: const Text('바꾸기')),
      ],
    ),
  ).whenComplete(c.dispose);
}
