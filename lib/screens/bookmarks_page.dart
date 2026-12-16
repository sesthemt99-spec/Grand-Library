import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../novel/novel_book.dart';
import '../reader/library_screen.dart';
import '../reader/library_store.dart';
import '../reader/reader_settings.dart';
import '../reader/tag_editor.dart';
import '../store.dart';
import '../web/bookmark_updates.dart';
import 'random_pick_dialog.dart';

/// 통합 북마크: 웹 북마크(☆)와 서재 즐겨찾기(♥)를 한 곳에서.
/// - 읽기 진도: 웹은 마지막 본 화 · 읽은 시각, 내 파일은 쪽 · 진행률
/// - 상태(읽는 중/연재중/완독/보류/하차)와 태그로 거르기
/// - 지우기: 스와이프 · 메뉴 · 선택 지우기 · 모두 지우기 (모두 되돌리기 가능)
///   북마크만 해제돼요. 사이트 · 기록 · 서재의 책과 파일은 그대로예요.
class BookmarksPage extends StatefulWidget {
  final AppStore store;
  final void Function(PageEntry entry, String url) onOpenWeb;
  final String Function(PageEntry entry) siteName;
  final Color Function(PageEntry entry) siteColor;

  const BookmarksPage({
    super.key,
    required this.store,
    required this.onOpenWeb,
    required this.siteName,
    required this.siteColor,
  });

  @override
  State<BookmarksPage> createState() => _BookmarksPageState();
}

enum _Source { all, web, local }

/// 목록 한 줄: 웹 북마크 또는 서재 즐겨찾기
class _Item {
  final PageEntry? web;
  final BookMeta? book;
  const _Item.web(PageEntry this.web) : book = null;
  const _Item.local(BookMeta this.book) : web = null;

  String get id => web != null ? 'w:${web!.url}' : 'l:${book!.path}';
  String get title => web?.title ?? book!.title;
  List<String> get tags => web?.tags ?? book!.tags;
  ReadStatus get status => web?.status ?? book!.status;
  int get lastActive => web != null
      ? (web!.readAt != 0 ? web!.readAt : web!.time)
      : (book!.lastReadAt != 0 ? book!.lastReadAt : book!.addedAt);
}

class _BookmarksPageState extends State<BookmarksPage> {
  final lib = LibraryStore.instance;
  AppStore get store => widget.store;

  _Source _source = _Source.all;
  ReadStatus? _status; // null = 전체
  String? _tag;
  final Set<String> _selected = {};
  bool get _selecting => _selected.isNotEmpty;

  List<_Item> _items() {
    final items = <_Item>[
      if (_source != _Source.local)
        for (final b in store.bookmarks) _Item.web(b),
      if (_source != _Source.web)
        for (final b in lib.query(favoritesOnly: true)) _Item.local(b),
    ].where((i) =>
        (_status == null || i.status == _status) &&
        (_tag == null || i.tags.contains(_tag)));
    return items.toList()..sort((a, b) => b.lastActive.compareTo(a.lastActive));
  }

  // ---------- 지우기 (되돌리기 지원) ----------
  void _remove(List<_Item> items, {String? message}) {
    final webUrls = [
      for (final i in items)
        if (i.web != null) i.web!.url
    ];
    final paths = [
      for (final i in items)
        if (i.book != null) i.book!.path
    ];
    final removedWeb = store.removeBookmarks(webUrls);
    lib.setFavorite(paths, false);
    setState(() => _selected.removeAll(items.map((i) => i.id)));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message ??
            (items.length == 1
                ? '북마크를 해제했어요: ${items.first.title}'
                : '북마크 ${items.length}개를 해제했어요')),
        action: SnackBarAction(
          label: '되돌리기',
          onPressed: () {
            store.restoreBookmarks(removedWeb);
            lib.setFavorite(paths, true);
          },
        ),
      ));
  }

  Future<void> _clearAll() async {
    final all = _items();
    if (all.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('북마크 모두 해제'),
        content: Text('지금 보이는 북마크 ${all.length}개를 모두 해제할까요?\n'
            '사이트, 기록, 서재의 책과 파일은 지워지지 않아요.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('취소')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('모두 해제')),
        ],
      ),
    );
    if (ok == true && mounted) {
      _remove(all, message: '북마크 ${all.length}개를 모두 해제했어요');
    }
  }

  // ---------- 상태 · 태그 ----------
  void _setStatus(List<_Item> items, ReadStatus s) {
    store.setBookmarkStatus([
      for (final i in items)
        if (i.web != null) i.web!.url
    ], s);
    lib.setStatus([
      for (final i in items)
        if (i.book != null) i.book!.path
    ], s);
  }

  Set<String> get _allTags => {
        for (final b in store.bookmarks) ...b.tags,
        for (final e in lib.allTags) e.key,
      };

  Future<void> _editTags(List<_Item> items) async {
    // 내 파일 한 권이면 서재의 태그 편집기를 그대로 써요
    if (items.length == 1 && items.first.book != null) {
      return showTagEditor(context, [items.first.book!.path]);
    }
    final input = TextEditingController();
    final current = {for (final i in items) ...i.tags};
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: StatefulBuilder(builder: (ctx, setSheet) {
          void add(Iterable<String> tags) {
            final webUrls = [
              for (final i in items)
                if (i.web != null) i.web!.url
            ];
            final paths = [
              for (final i in items)
                if (i.book != null) i.book!.path
            ];
            store.addBookmarkTags(webUrls, tags);
            lib.addTags(paths, tags);
            setSheet(() => current.addAll(tags.map(normalizeTagName)));
          }

          void remove(String tag) {
            store.removeBookmarkTag([
              for (final i in items)
                if (i.web != null) i.web!.url
            ], tag);
            lib.removeTagFrom([
              for (final i in items)
                if (i.book != null) i.book!.path
            ], tag);
            setSheet(() => current.remove(tag));
          }

          final suggestions =
              (_allTags.difference(current).toList()..sort()).take(20);
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(items.length == 1 ? '태그 편집' : '${items.length}개 태그 편집',
                      style: Theme.of(ctx).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final t in current.toList()..sort())
                      InputChip(
                        label: Text(t),
                        onDeleted: () => remove(t),
                        deleteButtonTooltipMessage: '태그 빼기',
                      ),
                  ]),
                  const SizedBox(height: 12),
                  TextField(
                    controller: input,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: '태그 추가',
                      hintText: '입력 후 엔터 · 쉼표로 여러 개',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onSubmitted: (v) {
                      add(v.split(','));
                      input.clear();
                    },
                  ),
                  if (suggestions.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      for (final t in suggestions)
                        ActionChip(
                          avatar: const Icon(Icons.add, size: 16),
                          label: Text(t),
                          onPressed: () => add([t]),
                        ),
                    ]),
                  ],
                ],
              ),
            ),
          );
        }),
      ),
    );
    input.dispose();
  }

  Future<void> _pickStatus(List<_Item> items) async {
    final s = await showModalBottomSheet<ReadStatus>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          for (final s in ReadStatus.values)
            ListTile(
              leading: Icon(_statusIcon(s)),
              title: Text(s.label),
              selected: items.length == 1 && items.first.status == s,
              onTap: () => Navigator.pop(ctx, s),
            ),
        ]),
      ),
    );
    if (s != null) _setStatus(items, s);
  }

  static IconData _statusIcon(ReadStatus s) => switch (s) {
        ReadStatus.none => Icons.remove,
        ReadStatus.reading => Icons.auto_stories,
        ReadStatus.ongoing => Icons.update,
        ReadStatus.completed => Icons.task_alt,
        ReadStatus.onHold => Icons.pause_circle_outline,
        ReadStatus.dropped => Icons.block,
      };

  // ---------- 열기 ----------
  final updates = BookmarkUpdates.instance;

  /// 새 회차 확인 (사용자가 누를 때만)
  Future<void> _checkUpdates() async {
    final messenger = ScaffoldMessenger.of(context);
    updates.prune(store.bookmarks.map((b) => b.url));
    final r = await updates.checkAll(store.bookmarks);
    if (!mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(r.message)));
  }

  void _randomPick() => showRandomPick(
        context,
        candidates: pickCandidates(
          web: store.bookmarks,
          books: lib.query(),
          siteName: widget.siteName,
        ),
        onOpen: (id) {
          if (id.startsWith('w:')) {
            final url = id.substring(2);
            final w = store.bookmarks.where((b) => b.url == url).firstOrNull;
            if (w != null) _open(_Item.web(w));
          } else {
            LibraryPage.openPath(context, id.substring(2));
          }
        },
      );

  void _open(_Item i, {bool resume = true}) {
    if (i.web != null) {
      updates.markSeen(i.web!.url); // 열면 N 배지 지우기
      widget.onOpenWeb(i.web!, resume ? i.web!.resumeUrl : i.web!.url);
    } else {
      LibraryPage.openPath(context, i.book!.path);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([store, lib, updates]),
      builder: (context, _) {
        final items = _items();
        _selected.removeWhere((id) => !items.any((i) => i.id == id));
        final total =
            store.bookmarks.length + lib.query(favoritesOnly: true).length;
        if (total == 0) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                '북마크가 없어요.\n웹 뷰어에서 ☆를 누르거나, 서재에서 책을 즐겨찾기(♥)하면 여기에 모여요.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyLarge,
              ),
            ),
          );
        }
        return Column(children: [
          if (_selecting) _selectionBar(items) else _filters(items.length),
          const Divider(height: 1),
          Expanded(
            child: items.isEmpty
                ? const Center(child: Text('조건에 맞는 북마크가 없어요.'))
                : ListView.builder(
                    padding: const EdgeInsets.only(bottom: 24),
                    itemCount: items.length,
                    itemBuilder: (_, i) => _tile(items[i]),
                  ),
          ),
        ]);
      },
    );
  }

  Widget _filters(int count) {
    final tags = _allTags.toList()..sort();
    return Column(children: [
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: Row(children: [
          Text('$count개', style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(width: 10),
          SegmentedButton<_Source>(
            showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            segments: const [
              ButtonSegment(value: _Source.all, label: Text('전체')),
              ButtonSegment(
                  value: _Source.web,
                  icon: Icon(Icons.public, size: 16),
                  label: Text('웹')),
              ButtonSegment(
                  value: _Source.local,
                  icon: Icon(Icons.folder_outlined, size: 16),
                  label: Text('내 파일')),
            ],
            selected: {_source},
            onSelectionChanged: (v) => setState(() => _source = v.first),
          ),
          const SizedBox(width: 10),
          TextButton.icon(
            icon: const Icon(Icons.delete_sweep_outlined),
            label: const Text('모두 해제'),
            onPressed: count == 0 ? null : _clearAll,
          ),
          const SizedBox(width: 6),
          // 새 회차 확인: 누를 때만 목록 페이지를 한 번씩 받아 봐요 (자동 확인 없음)
          ActionChip(
            key: const Key('bookmarks-check-updates'),
            avatar: updates.checking
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.sync, size: 16),
            label: Text(updates.checking
                ? '확인 중 ${updates.done}/${updates.total}'
                : updates.newCount > 0
                    ? '새 회차 ${updates.newCount}'
                    : '업데이트 확인'),
            tooltip: '웹 북마크 작품 목록에 새 회차가 있는지 지금 확인',
            onPressed: updates.checking || store.bookmarks.isEmpty
                ? null
                : _checkUpdates,
          ),
          const SizedBox(width: 6),
          ActionChip(
            key: const Key('bookmarks-random'),
            avatar: const Icon(Icons.casino_outlined, size: 16),
            label: const Text('오늘 뭐 볼까?'),
            tooltip: '읽는 중 · 보류 작품 중에서 하나 골라 주기',
            onPressed: _randomPick,
          ),
        ]),
      ),
      SizedBox(
        height: 44,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          children: [
            for (final s in ReadStatus.values.skip(1))
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: FilterChip(
                  avatar: Icon(_statusIcon(s), size: 16),
                  label: Text(s.label),
                  selected: _status == s,
                  onSelected: (v) => setState(() => _status = v ? s : null),
                ),
              ),
            if (tags.isNotEmpty)
              const VerticalDivider(indent: 10, endIndent: 10),
            for (final t in tags)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: FilterChip(
                  avatar: const Icon(Icons.sell_outlined, size: 16),
                  label: Text(t),
                  selected: _tag == t,
                  onSelected: (v) => setState(() => _tag = v ? t : null),
                ),
              ),
          ],
        ),
      ),
    ]);
  }

  Widget _selectionBar(List<_Item> visible) {
    final cs = Theme.of(context).colorScheme;
    final sel = [
      for (final i in visible)
        if (_selected.contains(i.id)) i
    ];
    return Container(
      color: cs.secondaryContainer,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(children: [
        IconButton(
          tooltip: '선택 끝내기',
          icon: const Icon(Icons.close),
          onPressed: () => setState(_selected.clear),
        ),
        Expanded(
          child: Text('${sel.length}개 선택',
              style: Theme.of(context).textTheme.titleMedium),
        ),
        IconButton(
          tooltip: '보이는 북마크 모두 선택',
          icon: const Icon(Icons.select_all),
          onPressed: () =>
              setState(() => _selected.addAll(visible.map((i) => i.id))),
        ),
        IconButton(
          tooltip: '상태 바꾸기',
          icon: const Icon(Icons.flag_outlined),
          onPressed: () => _pickStatus(sel),
        ),
        IconButton(
          tooltip: '태그 편집',
          icon: const Icon(Icons.sell_outlined),
          onPressed: () => _editTags(sel),
        ),
        IconButton(
          tooltip: '선택한 북마크 해제',
          icon: const Icon(Icons.bookmark_remove_outlined),
          onPressed: sel.isEmpty ? null : () => _remove(sel),
        ),
      ]),
    );
  }

  String _ago(int ms) {
    if (ms == 0) return '';
    final d =
        DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ms));
    if (d.inMinutes < 1) return '방금';
    if (d.inHours < 1) return '${d.inMinutes}분 전';
    if (d.inDays < 1) return '${d.inHours}시간 전';
    if (d.inDays < 30) return '${d.inDays}일 전';
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${t.year}.${t.month}.${t.day}';
  }

  Widget _tile(_Item i) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final selected = _selected.contains(i.id);

    final Widget leading;
    final String progress;
    if (i.web != null) {
      final w = i.web!;
      final color = widget.siteColor(w);
      leading = CircleAvatar(
        backgroundColor: color,
        child: Text(widget.siteName(w).characters.first,
            style: TextStyle(
                color: color.computeLuminance() > 0.5
                    ? Colors.black87
                    : Colors.white,
                fontWeight: FontWeight.bold)),
      );
      final last = w.lastEpisodeTitle;
      progress = [
        widget.siteName(w),
        if (last != null && last.isNotEmpty) '마지막: $last',
        _ago(w.readAt != 0 ? w.readAt : w.time),
      ].where((s) => s.isNotEmpty).join(' · ');
    } else {
      final b = i.book!;
      leading = BookCover(path: b.path, size: 52);
      final lastPage = ReaderSettings.instance.lastPage(b.path);
      progress = [
        '내 파일',
        if (b.pageCount > 0)
          '${lastPage + 1}/${b.pageCount}${NovelBook.isNovelPath(b.path) ? '화' : '쪽'} · ${((lastPage + 1) * 100 / b.pageCount).round()}%',
        if (!b.exists) '파일 없음',
        _ago(b.lastReadAt),
      ].where((s) => s.isNotEmpty).join(' · ');
    }

    final tile = ListTile(
      selected: selected,
      selectedTileColor: cs.primaryContainer.withValues(alpha: 0.4),
      leading: _selecting
          ? Icon(selected ? Icons.check_circle : Icons.radio_button_unchecked,
              color: selected ? cs.primary : cs.outline)
          : leading,
      title: Row(children: [
        if (i.status != ReadStatus.none)
          Container(
            margin: const EdgeInsets.only(right: 6),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: cs.tertiaryContainer,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(i.status.short,
                style: TextStyle(fontSize: 11, color: cs.onTertiaryContainer)),
          ),
        if (i.web != null && updates.isNew(i.web!.url))
          Container(
            key: ValueKey('bookmark-new-${i.web!.url}'),
            margin: const EdgeInsets.only(right: 6),
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(
              color: cs.error,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text('N',
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: cs.onError)),
          ),
        Expanded(
          child: Text(i.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ]),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(progress,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.bodySmall),
        if (i.tags.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Wrap(spacing: 4, runSpacing: 4, children: [
              for (final t in i.tags)
                InkWell(
                  onTap: () => setState(() => _tag = t),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      color: cs.secondaryContainer,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(t,
                        style: TextStyle(
                            fontSize: 11, color: cs.onSecondaryContainer)),
                  ),
                ),
            ]),
          ),
      ]),
      isThreeLine: i.tags.isNotEmpty,
      onTap: _selecting
          ? () => setState(
              () => selected ? _selected.remove(i.id) : _selected.add(i.id))
          : () => _open(i),
      onLongPress: () => setState(
          () => selected ? _selected.remove(i.id) : _selected.add(i.id)),
      trailing: _selecting
          ? null
          : PopupMenuButton<String>(
              tooltip: '북마크 메뉴',
              onSelected: (v) {
                switch (v) {
                  case 'resume':
                    _open(i);
                  case 'start':
                    _open(i, resume: false);
                  case 'status':
                    _pickStatus([i]);
                  case 'tags':
                    _editTags([i]);
                  case 'remove':
                    _remove([i]);
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                    value: 'resume',
                    child: Text(
                        i.web?.lastEpisodeUrl != null ? '마지막 본 화 이어보기' : '열기')),
                if (i.web?.lastEpisodeUrl != null)
                  const PopupMenuItem(
                      value: 'start', child: Text('북마크한 페이지 열기')),
                const PopupMenuItem(value: 'status', child: Text('상태 바꾸기')),
                const PopupMenuItem(value: 'tags', child: Text('태그 편집')),
                const PopupMenuItem(value: 'remove', child: Text('북마크 해제')),
              ],
            ),
    );

    if (_selecting) return tile;
    return Dismissible(
      key: ValueKey(i.id),
      direction: DismissDirection.endToStart,
      background: Container(
        color: cs.errorContainer,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text('북마크 해제', style: TextStyle(color: cs.onErrorContainer)),
          const SizedBox(width: 8),
          Icon(Icons.bookmark_remove_outlined, color: cs.onErrorContainer),
        ]),
      ),
      onDismissed: (_) => _remove([i]),
      child: tile,
    );
  }
}
