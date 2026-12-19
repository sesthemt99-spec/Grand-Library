import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../novel/novel_book.dart';
import '../novel/novel_reader_screen.dart';
import '../screens/random_pick_dialog.dart';
import '../screens/split_view.dart';
import 'library_store.dart';
import 'local_book.dart';
import 'media_permission_dialog.dart';
import 'reader_screen.dart';
import 'storage_access.dart';
import 'reader_settings.dart';
import 'series.dart';
import 'tag_editor.dart';

/// 폴더 선택 결과(Uri)를 파일 경로로 바꿉니다.
/// - PC·iOS: file:// 주소 → 그대로 경로
/// - 안드로이드: 저장소 선택기가 주는 content:// 트리 주소
///   (com.android.externalstorage.documents) → /storage/... 경로.
///   예전 getDirectoryPath()가 하던 변환과 같아서 동작이 바뀌지 않아요.
/// 경로로 바꿀 수 없는 위치(클라우드 드라이브 등)는 null.
String? directoryUriToPath(Uri uri) {
  if (uri.scheme == 'file') return uri.toFilePath();
  if (uri.scheme != 'content' ||
      uri.host != 'com.android.externalstorage.documents') {
    return null;
  }
  final segs = uri.pathSegments;
  final i = segs.indexOf('tree');
  if (i < 0 || i + 1 >= segs.length) return null;
  final docId =
      segs[i + 1]; // pathSegments는 이미 %-디코딩돼 있어요. 예: primary:Download/만화
  final colon = docId.indexOf(':');
  if (colon < 0) return null;
  final volume = docId.substring(0, colon);
  final rel = docId.substring(colon + 1);
  final root = volume == 'primary' ? '/storage/emulated/0' : '/storage/$volume';
  return rel.isEmpty ? root : '$root/$rel';
}

/// '내 파일' 탭 = 서재.
/// 기기에 있는 폴더·ZIP·CBZ와 소설(TXT·EPUB)을 등록해 표지 목록으로 보고,
/// 태그 · 즐겨찾기 · 검색(tag:태그 -tag:제외) · 정렬 · 스와이프 동작을 지원합니다.
class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  static Future<void> openPath(BuildContext context, String path) async {
    if (NovelBook.isNovelPath(path)) return openNovel(context, path);
    final nav = Navigator.of(context);
    // 2단 보기 중이면 오른쪽 칸에서 열어요 (앞 화면은 닫고)
    final detail = SplitDetailScope.maybeOf(context)?.navigatorKey.currentState;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final book = await _openWithAccess(context, path,
          reopen: (ctx) => openPath(ctx, path));
      if (book == null) return;
      ReaderSettings.instance.addRecentBook(path);
      LibraryStore.instance.touch(path, pageCount: book.pages.length);
      final route =
          MaterialPageRoute<void>(builder: (_) => ReaderScreen(book: book));
      detail != null
          ? await detail.pushAndRemoveUntil(route, (r) => r.isFirst)
          : await nav.push(route);
      LibraryStore.instance.touch(path, pageCount: book.pages.length);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('열지 못했어요: $e')));
    }
  }

  /// 폴더면 사진 읽기 권한을 확인 · 요청한 뒤 책을 열어요.
  /// 권한이 없어 그림을 하나도 못 읽었으면 안내 창(권한 허용 · 설정 열기 · ZIP · CBZ)을 띄우고 null.
  /// 권한이 있는데도 0장이면 정말 빈 폴더라 그대로 돌려줘요 (뷰어의 빈 폴더 안내).
  static Future<LocalBook?> _openWithAccess(BuildContext context, String path,
      {required Future<void> Function(BuildContext) reopen}) async {
    final sa = StorageAccess.instance;
    final isDir = await FileSystemEntity.isDirectory(path);
    var access = isDir ? await sa.ensure(path) : MediaAccess.notNeeded;
    final book = await LocalBook.open(path);
    if (!context.mounted) return null;
    if (book.pages.isNotEmpty) {
      if (access == MediaAccess.limited) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text('"선택한 사진만" 허용이라 일부 그림만 보일 수 있어요.'),
          action:
              SnackBarAction(label: '설정', onPressed: () => sa.openSettings()),
        ));
      }
      return book;
    }
    if (!isDir ||
        access == MediaAccess.notNeeded ||
        access == MediaAccess.granted) {
      return book; // 정말 비어 있는 폴더 · 압축 파일
    }
    while (context.mounted) {
      final choice = await showMediaPermissionDialog(context, access);
      if (!context.mounted) return null;
      switch (choice) {
        case MediaPermissionChoice.retry:
          access = await sa.request(path);
          if (!context.mounted) return null;
          if (access.canRead)
            return _openWithAccess(context, path, reopen: reopen);
          continue; // 또 거부 → 안내 다시 (다시 묻지 않음이면 '설정 열기'로 바뀜)
        case MediaPermissionChoice.settings:
          // 설정에서 돌아오면 다시 확인해서, 허용됐으면 그대로 열어요
          callOnNextResume(() async {
            final now = await sa.status(path);
            if (now.canRead && context.mounted) await reopen(context);
          });
          await sa.openSettings();
          return null;
        case MediaPermissionChoice.openZip:
          await pickFile(context);
          return null;
        case MediaPermissionChoice.close:
          return null;
      }
    }
    return null;
  }

  /// 지금 화면(뷰어)을 [path] 책으로 바꿔 열기 (시리즈 앞/뒤 권)
  static Future<void> replacePath(BuildContext context, String path) async {
    if (NovelBook.isNovelPath(path)) {
      return openNovel(context, path, replace: true);
    }
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final book = await _openWithAccess(context, path,
          reopen: (ctx) => replacePath(ctx, path));
      if (book == null) return;
      ReaderSettings.instance.addRecentBook(path);
      LibraryStore.instance.touch(path, pageCount: book.pages.length);
      await nav.pushReplacement(
          MaterialPageRoute(builder: (_) => ReaderScreen(book: book)));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('열지 못했어요: $e')));
    }
  }

  /// TXT · EPUB 소설: 소설 리더로 열고, 서재에 등록 (쪽수 = 화 수, 이어보기 = 화 번호)
  static Future<void> openNovel(BuildContext context, String path,
      {bool replace = false}) async {
    final nav = Navigator.of(context);
    final detail = SplitDetailScope.maybeOf(context)?.navigatorKey.currentState;
    final messenger = ScaffoldMessenger.of(context);
    final lib = LibraryStore.instance;
    final rs = ReaderSettings.instance;
    try {
      final book = await NovelBook.open(path);
      final isNew = lib[path] == null;
      rs.addRecentBook(path);
      lib.touch(path, pageCount: book.chapters.length);
      // EPUB은 파일 이름 대신 책 제목으로 (처음 등록할 때만, 직접 바꾼 이름은 그대로)
      if (isNew && book.title.trim().isNotEmpty) lib.rename(path, book.title);
      if (book.encoding == 'cp949') {
        messenger.showSnackBar(const SnackBar(
            content: Text('한글 인코딩(EUC-KR/CP949) 파일로 읽었어요.'),
            duration: Duration(seconds: 2)));
      }
      final route = MaterialPageRoute<void>(
        builder: (_) => NovelReaderScreen(
          book: book,
          isBookmarked: (b) => lib[b.path]?.favorite ?? false,
          onToggleBookmark: (b) => lib.toggleFavorite(b.path),
          onProgress: (b, pos) => rs.saveLastPage(b.path, pos.chapter),
        ),
      );
      if (replace) {
        await nav.pushReplacement(route);
      } else if (detail != null) {
        await detail.pushAndRemoveUntil(route, (r) => r.isFirst);
      } else {
        await nav.push(route);
      }
      lib.touch(path, pageCount: book.chapters.length);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('열지 못했어요: $e')));
    }
  }

  static Future<void> pickFile(BuildContext context,
      {List<String> extensions = const ['zip', 'cbz']}) async {
    final f = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: extensions,
    );
    if (f == null) return;
    // 안드로이드 저장소 선택기는 content:// 주소를 주기도 해서,
    // 그럴 땐 앱 저장 공간에 복사해 둔 뒤 엽니다.
    var path = f.path;
    if (path == null) {
      final dir = await Directory('${Directory.systemTemp.path}/picked')
          .create(recursive: true);
      final copy = File(p.join(dir.path, f.name));
      final sink = copy.openWrite();
      await sink.addStream(f.readAsByteStream());
      await sink.close();
      path = copy.path;
    }
    if (context.mounted) await openPath(context, path);
  }

  static Future<void> pickFolder(BuildContext context) async {
    final uri = await FilePicker.pickDirectory();
    if (uri == null || !context.mounted) return;
    final path = directoryUriToPath(uri);
    if (path == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('이 위치의 폴더는 열 수 없어요. '
            '기기 저장공간의 폴더를 고르거나 ZIP·CBZ로 열어 주세요.'),
      ));
      return;
    }
    await openPath(context, path);
  }

  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final lib = LibraryStore.instance;
  final _search = TextEditingController();
  final _focus = FocusNode();
  bool _favOnly = false;

  /// 펼쳐 본 시리즈 (열쇠)
  final Set<String> _expanded = {};

  /// 여러 권 선택 모드 (길게 눌러 시작)
  final Set<String> _selected = {};
  bool get _selecting => _selected.isNotEmpty;

  @override
  void dispose() {
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  // ---------- 검색창 ← 칩 ----------
  void _setSearch(String text) => _search.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );

  void _searchTag(String tag, {bool exclude = false}) =>
      _setSearch(LibraryQuery.applyTag(_search.text, tag, exclude: exclude));

  void _toggleSelect(String path) => setState(() {
        _selected.contains(path) ? _selected.remove(path) : _selected.add(path);
      });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([lib, _search]),
      builder: (context, _) {
        if (lib.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                '기기에 있는 만화 파일을 서재에 넣어 보세요.\n'
                '아래 + 버튼으로 폴더, ZIP·CBZ, 소설(TXT·EPUB) 파일을 고를 수 있어요.',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        final books = lib.query(
            search: _search.text, favoritesOnly: _favOnly, sort: lib.sort);
        // 사라진 책은 선택에서도 뺍니다
        _selected.removeWhere((p) => lib[p] == null);

        return Column(children: [
          if (_selecting) _selectionBar(books) else _searchBar(),
          if (!_selecting) _chipRow(),
          _controlBar(books.length),
          const Divider(height: 1),
          Expanded(
            child: books.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _search.text.trim().isEmpty
                            ? '즐겨찾기한 책이 없어요.'
                            : '"${_search.text.trim()}"에 맞는 책이 없어요.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : lib.groupSeries && !_selecting
                    ? _groupedList(books)
                    : ListView.builder(
                        padding: const EdgeInsets.only(bottom: 88),
                        itemCount: books.length,
                        itemBuilder: (_, i) => _tile(books[i]),
                      ),
          ),
        ]);
      },
    );
  }

  void _toggleExpanded(String key) => setState(() =>
      _expanded.contains(key) ? _expanded.remove(key) : _expanded.add(key));

  /// 시리즈로 묶은 목록 (묶기를 켰고 여러 권 선택 중이 아닐 때)
  Widget _groupedList(List<BookMeta> books) {
    final entries = groupSeries(books, ungrouped: lib.ungroupedSeries);
    final rows = <Widget Function()>[];
    for (final e in entries) {
      final g = e.series;
      if (g == null) {
        final b = e.book!;
        rows.add(() => _tile(b));
        continue;
      }
      rows.add(() => _seriesCard(g));
      if (_expanded.contains(g.key)) {
        for (final b in g.books) {
          rows.add(() => Padding(
                key: ValueKey('series-child-${b.path}'),
                padding: const EdgeInsets.only(left: 28),
                child: _tile(b),
              ));
        }
      }
    }
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 88),
      itemCount: rows.length,
      itemBuilder: (_, i) => rows[i](),
    );
  }

  /// 시리즈 카드: 표지 · 권 수 · 전체 진행률 · 다음 이어볼 권 바로 열기 · 펼치기 · 묶음 풀기
  Widget _seriesCard(SeriesGroup g) {
    final rs = ReaderSettings.instance;
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final progress = g.progress(rs.lastPage);
    final done = g.finishedCount(rs.lastPage);
    final next = g.next(rs.lastPage);
    final open = _expanded.contains(g.key);
    final nextNo = splitSeriesTitle(next.title).number;
    return Card(
      key: ValueKey('series-${g.key}'),
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: InkWell(
        onTap: () => _toggleExpanded(g.key),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(children: [
            Stack(children: [
              BookCover(path: g.books.first.path, size: 64),
              Positioned(
                right: 0,
                bottom: 0,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                      color: cs.primary,
                      borderRadius: BorderRadius.circular(8)),
                  child: Text('${g.books.length}',
                      style: text.labelSmall?.copyWith(color: cs.onPrimary)),
                ),
              ),
            ]),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Icon(Icons.collections_bookmark_outlined,
                        size: 16, color: cs.primary),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(g.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.titleMedium),
                    ),
                  ]),
                  const SizedBox(height: 2),
                  Text(
                      '${g.books.length}권 · $done권 완독 · 전체 ${(progress * 100).round()}%',
                      key: ValueKey('series-progress-${g.key}'),
                      style: text.bodySmall),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(value: progress),
                  Row(children: [
                    Flexible(
                      child: FilledButton.tonalIcon(
                        key: ValueKey('series-continue-${g.key}'),
                        style: const ButtonStyle(
                            visualDensity: VisualDensity.compact),
                        icon: const Icon(Icons.play_arrow, size: 18),
                        label: Text(nextNo != null ? '이어보기 · $nextNo' : '이어보기',
                            overflow: TextOverflow.ellipsis),
                        onPressed: () =>
                            LibraryPage.openPath(context, next.path),
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: open ? '접기' : '권 · 화 펼치기',
                      icon: Icon(open ? Icons.expand_less : Icons.expand_more),
                      onPressed: () => _toggleExpanded(g.key),
                    ),
                    PopupMenuButton<String>(
                      key: ValueKey('series-menu-${g.key}'),
                      onSelected: (v) {
                        if (v != 'ungroup') return;
                        lib.ungroupSeries(g.key);
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          content: Text('"${g.title}" 묶음을 풀었어요'),
                          action: SnackBarAction(
                              label: '되돌리기',
                              onPressed: () => lib.regroupSeries(g.key)),
                        ));
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                            value: 'ungroup', child: Text('이 시리즈 묶음 풀기')),
                      ],
                    ),
                  ]),
                ],
              ),
            ),
          ]),
        ),
      ),
    );
  }

  // ---------- 1줄: 검색창 ----------
  Widget _searchBar() => Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: TextField(
          controller: _search,
          focusNode: _focus,
          decoration: InputDecoration(
            hintText: '제목 또는 tag:태그  -tag:제외할태그',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _search.text.isEmpty
                ? null
                : IconButton(
                    tooltip: '검색어 지우기',
                    icon: const Icon(Icons.clear),
                    onPressed: _search.clear,
                  ),
            border: const OutlineInputBorder(),
            isDense: true,
          ),
        ),
      );

  // ---------- 2줄: 적용 중인 태그 칩 + 추천/자동완성 칩 ----------
  Widget _chipRow() {
    final q = LibraryQuery.parse(_search.text);
    final active = {...q.include, ...q.exclude};
    final typing = !_search.text.endsWith(' ') && _search.text.isNotEmpty;
    final suggestions = typing
        ? lib.suggestTags(_search.text)
        : [
            ...lib.favoriteTags,
            for (final e in lib.allTags) e.key,
          ].toSet().take(12).toList();
    final shown = suggestions.where((t) => !active.contains(t)).toList();
    if (active.isEmpty && shown.isEmpty) return const SizedBox(height: 4);

    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          // 지금 검색에 들어간 태그: x로 빼기
          for (final t in q.include)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: InputChip(
                label: Text(t),
                avatar: const Icon(Icons.sell, size: 16),
                selected: true,
                showCheckmark: false,
                onDeleted: () =>
                    _setSearch(LibraryQuery.removeTag(_search.text, t)),
                deleteButtonTooltipMessage: '검색에서 빼기',
              ),
            ),
          for (final t in q.exclude)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: InputChip(
                label: Text(t,
                    style: const TextStyle(
                        decoration: TextDecoration.lineThrough)),
                avatar: Icon(Icons.block, size: 16, color: cs.error),
                onDeleted: () =>
                    _setSearch(LibraryQuery.removeTag(_search.text, t)),
                deleteButtonTooltipMessage: '검색에서 빼기',
              ),
            ),
          if (active.isNotEmpty && shown.isNotEmpty)
            const VerticalDivider(indent: 10, endIndent: 10),
          // 추천: 누르면 바로 검색, 길게 누르면 '빼고 검색'
          for (final t in shown)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: GestureDetector(
                onLongPress: () => _searchTag(t, exclude: true),
                child: ActionChip(
                  avatar: Icon(
                      lib.favoriteTags.contains(t) ? Icons.star : Icons.add,
                      size: 16),
                  label: Text(t),
                  tooltip: '누르면 이 태그로 검색 · 길게 누르면 빼고 검색',
                  onPressed: () => _searchTag(t),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ---------- 3줄: 개수 · 즐겨찾기 · 정렬 · 보기 방식 (한눈에) ----------
  Widget _controlBar(int count) {
    final text = Theme.of(context).textTheme;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
      child: Row(children: [
        Text('$count권', style: text.labelLarge),
        const SizedBox(width: 10),
        FilterChip(
          avatar: const Icon(Icons.favorite, size: 16),
          label: const Text('즐겨찾기'),
          selected: _favOnly,
          onSelected: (v) => setState(() => _favOnly = v),
        ),
        const SizedBox(width: 10),
        SegmentedButton<LibrarySort>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: [
            for (final s in LibrarySort.values)
              ButtonSegment(
                value: s,
                label: Text(s.short),
                tooltip: s.label,
                icon: Icon(
                    switch (s) {
                      LibrarySort.recentRead => Icons.history,
                      LibrarySort.added => Icons.schedule,
                      LibrarySort.title => Icons.sort_by_alpha,
                    },
                    size: 16),
              ),
          ],
          selected: {lib.sort},
          onSelectionChanged: (v) => lib.setSort(v.first),
        ),
        const SizedBox(width: 10),
        SegmentedButton<bool>(
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: const [
            ButtonSegment(
                value: false,
                icon: Icon(Icons.view_agenda_outlined, size: 18),
                label: Text('기본'),
                tooltip: '기본: 큰 표지 · 진행률 · 태그'),
            ButtonSegment(
                value: true,
                icon: Icon(Icons.view_list, size: 18),
                label: Text('간략'),
                tooltip: '간략: 한 줄에 한 권'),
          ],
          selected: {lib.compact},
          onSelectionChanged: (v) => lib.setCompact(v.first),
        ),
        const SizedBox(width: 10),
        ActionChip(
          avatar: const Icon(Icons.sell_outlined, size: 16),
          label: Text('태그 ${lib.allTags.length}'),
          tooltip: '모든 태그 보기 · 이름 바꾸기 · 지우기',
          onPressed: () => showAllTagsSheet(context, onSearch: _searchTag),
        ),
        const SizedBox(width: 10),
        FilterChip(
          key: const Key('library-group-series'),
          avatar: const Icon(Icons.collections_bookmark_outlined, size: 16),
          label: const Text('시리즈 묶기'),
          tooltip: "'작품명 1권 · 2권'처럼 이어지는 파일을 한 카드로",
          selected: lib.groupSeries,
          onSelected: lib.setGroupSeries,
        ),
        const SizedBox(width: 10),
        ActionChip(
          key: const Key('library-random'),
          avatar: const Icon(Icons.casino_outlined, size: 16),
          label: const Text('오늘 뭐 볼까?'),
          tooltip: '읽는 중 · 보류 작품 중에서 하나 골라 주기',
          onPressed: () => showLibraryRandomPick(context,
              openPath: (p) => LibraryPage.openPath(context, p)),
        ),
      ]),
    );
  }

  // ---------- 선택 모드 막대 ----------
  Widget _selectionBar(List<BookMeta> visible) {
    final cs = Theme.of(context).colorScheme;
    final allFav = _selected.every((p) => lib[p]?.favorite ?? false);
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
          child: Text('${_selected.length}권 선택',
              style: Theme.of(context).textTheme.titleMedium),
        ),
        IconButton(
          tooltip: '보이는 책 모두 선택',
          icon: const Icon(Icons.select_all),
          onPressed: () =>
              setState(() => _selected.addAll(visible.map((b) => b.path))),
        ),
        IconButton(
          tooltip: '태그 한 번에 편집',
          icon: const Icon(Icons.sell_outlined),
          onPressed: () => showTagEditor(context, _selected.toList()),
        ),
        IconButton(
          tooltip: allFav ? '즐겨찾기 해제' : '즐겨찾기',
          icon: Icon(
              allFav ? Icons.heart_broken_outlined : Icons.favorite_border),
          onPressed: () => lib.setFavorite(_selected, !allFav),
        ),
        IconButton(
          tooltip: '서재에서 빼기 (파일은 그대로)',
          icon: const Icon(Icons.playlist_remove),
          onPressed: _removeSelected,
        ),
      ]),
    );
  }

  void _removeSelected() {
    final removed = [
      for (final p in _selected)
        if (lib[p] != null) (lib[p]!, ReaderSettings.instance.lastPage(p))
    ];
    for (final r in removed) {
      lib.remove(r.$1.path);
    }
    setState(_selected.clear);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('${removed.length}권을 서재에서 뺐어요 (파일은 그대로)'),
      action: SnackBarAction(
        label: '되돌리기',
        onPressed: () {
          for (final r in removed) {
            lib.restore(r.$1, r.$2);
          }
        },
      ),
    ));
  }

  // ---------- 책 카드 ----------
  // 탭: 열기(선택 중엔 선택) · 길게: 선택 시작 · 태그 버튼: 태그/제목 편집
  // 스와이프: 오른쪽 = 즐겨찾기, 왼쪽 = 서재에서 빼기
  Widget _tile(BookMeta b) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final exists = b.exists;
    final selected = _selected.contains(b.path);
    final last = ReaderSettings.instance.lastPage(b.path);
    final progress = b.pageCount > 0 ? (last + 1) / b.pageCount : 0.0;
    final compact = lib.compact;

    final status = !exists
        ? '파일을 찾을 수 없어요'
        : b.pageCount == 0
            ? '아직 안 읽음'
            : '${last + 1} / ${b.pageCount}${NovelBook.isNovelPath(b.path) ? '화' : '쪽'} · ${(progress * 100).round()}%';

    Widget tagChip(String t) => InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: () => _searchTag(t),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: cs.secondaryContainer,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(t,
                style: TextStyle(fontSize: 11, color: cs.onSecondaryContainer)),
          ),
        );

    final content = Material(
      color: selected ? cs.primaryContainer.withValues(alpha: 0.5) : null,
      child: InkWell(
        onTap: _selecting
            ? () => _toggleSelect(b.path)
            : exists
                ? () => LibraryPage.openPath(context, b.path)
                : null,
        onLongPress: () => _toggleSelect(b.path),
        child: Padding(
          padding:
              EdgeInsets.symmetric(horizontal: 12, vertical: compact ? 4 : 8),
          child: Row(
            crossAxisAlignment:
                compact ? CrossAxisAlignment.center : CrossAxisAlignment.start,
            children: [
              if (_selecting)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Icon(
                      selected
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      color: selected ? cs.primary : cs.outline),
                ),
              BookCover(path: b.path, size: compact ? 44 : 104),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      if (b.favorite)
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child:
                              Icon(Icons.favorite, size: 16, color: cs.error),
                        ),
                      Expanded(
                        child: Text(b.title,
                            maxLines: compact ? 1 : 2,
                            overflow: TextOverflow.ellipsis,
                            style: text.titleSmall),
                      ),
                    ]),
                    const SizedBox(height: 2),
                    Text(
                      compact && b.tags.isNotEmpty
                          ? '$status · 태그 ${b.tags.length}'
                          : status,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall
                          ?.copyWith(color: exists ? null : cs.error),
                    ),
                    if (!compact && b.pageCount > 0) ...[
                      const SizedBox(height: 4),
                      LinearProgressIndicator(value: progress.clamp(0.0, 1.0)),
                    ],
                    if (!compact && b.tags.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: [for (final t in b.tags) tagChip(t)]),
                    ],
                  ],
                ),
              ),
              if (!_selecting)
                IconButton(
                  tooltip: '태그 · 제목 편집',
                  icon: Badge(
                    isLabelVisible: b.tags.isNotEmpty,
                    label: Text('${b.tags.length}'),
                    child: const Icon(Icons.sell_outlined),
                  ),
                  onPressed: () => showTagEditor(context, [b.path]),
                ),
            ],
          ),
        ),
      ),
    );

    if (_selecting) return content;
    return Dismissible(
      key: ValueKey(b.path),
      background: Container(
        color: cs.primaryContainer,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 24),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(b.favorite ? Icons.heart_broken : Icons.favorite,
              color: cs.onPrimaryContainer),
          const SizedBox(width: 8),
          Text(b.favorite ? '즐겨찾기 해제' : '즐겨찾기',
              style: TextStyle(color: cs.onPrimaryContainer)),
        ]),
      ),
      secondaryBackground: Container(
        color: cs.errorContainer,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Text('서재에서 빼기', style: TextStyle(color: cs.onErrorContainer)),
          const SizedBox(width: 8),
          Icon(Icons.playlist_remove, color: cs.onErrorContainer),
        ]),
      ),
      confirmDismiss: (dir) async {
        if (dir == DismissDirection.startToEnd) {
          lib.toggleFavorite(b.path);
          return false; // 즐겨찾기는 목록에서 사라지지 않게
        }
        return true;
      },
      onDismissed: (_) {
        final lastPage = ReaderSettings.instance.lastPage(b.path);
        lib.remove(b.path);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('서재에서 뺐어요 (파일은 그대로): ${b.title}'),
          action: SnackBarAction(
            label: '되돌리기',
            onPressed: () => lib.restore(b, lastPage),
          ),
        ));
      },
      child: content,
    );
  }
}

/// 표지 썸네일 (첫 페이지, 표시 크기에 맞춰 줄여서 메모리 절약)
class BookCover extends StatelessWidget {
  final String path;
  final double size;
  const BookCover({super.key, required this.path, required this.size});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final w = size * 0.72;
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Container(
        width: w,
        height: size,
        color: cs.surfaceContainerHighest,
        child: FutureBuilder<Uint8List?>(
          future: LibraryStore.instance.cover(path),
          builder: (context, snap) {
            final bytes = snap.data;
            if (bytes == null) {
              return Icon(
                snap.connectionState != ConnectionState.done
                    ? Icons.hourglass_empty
                    : NovelBook.isNovelPath(path)
                        ? Icons.auto_stories_outlined
                        : Icons.menu_book_outlined,
                color: cs.onSurfaceVariant,
              );
            }
            return Image.memory(
              bytes,
              fit: BoxFit.cover,
              cacheWidth: (w * MediaQuery.devicePixelRatioOf(context)).round(),
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) =>
                  Icon(Icons.broken_image_outlined, color: cs.onSurfaceVariant),
            );
          },
        ),
      ),
    );
  }
}

/// '내 파일' 탭의 + 버튼: 폴더 또는 압축 파일 선택
Future<void> showOpenBookSheet(BuildContext context) => showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.folder_open),
            title: const Text('이미지 폴더 열기'),
            onTap: () {
              Navigator.pop(sheet);
              LibraryPage.pickFolder(context);
            },
          ),
          ListTile(
            leading: const Icon(Icons.archive_outlined),
            title: const Text('ZIP · CBZ 파일 열기'),
            onTap: () {
              Navigator.pop(sheet);
              LibraryPage.pickFile(context);
            },
          ),
          ListTile(
            key: const Key('open-novel-file'),
            leading: const Icon(Icons.auto_stories_outlined),
            title: const Text('소설 파일 열기 (TXT · EPUB)'),
            subtitle: const Text('UTF-8 · EUC-KR(CP949) 자동 인식'),
            onTap: () {
              Navigator.pop(sheet);
              LibraryPage.pickFile(context, extensions: const ['txt', 'epub']);
            },
          ),
        ]),
      ),
    );
