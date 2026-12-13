import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'library_store.dart';
import 'local_book.dart';
import 'reader_screen.dart';
import 'reader_settings.dart';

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
  final docId = segs[i + 1]; // pathSegments는 이미 %-디코딩돼 있어요. 예: primary:Download/만화
  final colon = docId.indexOf(':');
  if (colon < 0) return null;
  final volume = docId.substring(0, colon);
  final rel = docId.substring(colon + 1);
  final root =
      volume == 'primary' ? '/storage/emulated/0' : '/storage/$volume';
  return rel.isEmpty ? root : '$root/$rel';
}

/// '내 파일' 탭 = 서재.
/// 기기에 있는 폴더·ZIP·CBZ를 등록해 표지 목록으로 보고,
/// 태그 · 즐겨찾기 · 검색(tag:태그 -tag:제외) · 정렬 · 스와이프 동작을 지원합니다.
class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});

  static Future<void> openPath(BuildContext context, String path) async {
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final book = await LocalBook.open(path);
      ReaderSettings.instance.addRecentBook(path);
      LibraryStore.instance.touch(path, pageCount: book.pages.length);
      await nav.push(
          MaterialPageRoute(builder: (_) => ReaderScreen(book: book)));
      LibraryStore.instance.touch(path, pageCount: book.pages.length);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('열지 못했어요: $e')));
    }
  }

  static Future<void> pickFile(BuildContext context) async {
    final f = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['zip', 'cbz'],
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
  bool _favOnly = false;
  LibrarySort _sort = LibrarySort.recentRead;

  @override
  void dispose() {
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _addTagToSearch(String tag) {
    final cur = _search.text.trim();
    final token = 'tag:$tag';
    if (cur.split(RegExp(r'\s+')).contains(token)) return;
    _search.text = cur.isEmpty ? token : '$cur $token';
  }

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
                '아래 + 버튼으로 폴더나 ZIP·CBZ 파일을 고를 수 있어요.',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        final books = lib.query(
            search: _search.text, favoritesOnly: _favOnly, sort: _sort);
        return Column(children: [
          _searchBar(),
          _filterRow(),
          if (lib.favoriteTags.isNotEmpty) _favoriteTagRow(),
          Expanded(
            child: books.isEmpty
                ? Center(
                    child: Text(_search.text.trim().isEmpty
                        ? '즐겨찾기한 책이 없어요.'
                        : '"${_search.text.trim()}"에 맞는 책이 없어요.'),
                  )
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

  // ---------- 검색창 + 태그 자동완성 ----------
  Widget _searchBar() => Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: RawAutocomplete<String>(
          textEditingController: _search,
          focusNode: _focus,
          optionsBuilder: (v) => lib.suggestTags(v.text),
          onSelected: (t) {
            // 입력 중이던 마지막 단어를 태그 검색어로 바꿉니다.
            final words = _search.text.trimRight().split(RegExp(r'\s+'));
            final neg = words.isNotEmpty && words.last.startsWith('-');
            if (words.isNotEmpty) words.removeLast();
            words.add('${neg ? '-' : ''}tag:$t');
            final text = '${words.where((w) => w.isNotEmpty).join(' ')} ';
            _search.value = TextEditingValue(
              text: text,
              selection: TextSelection.collapsed(offset: text.length),
            );
          },
          fieldViewBuilder: (context, controller, focus, onSubmit) => TextField(
            controller: controller,
            focusNode: focus,
            decoration: InputDecoration(
              hintText: '제목 또는 tag:태그  -tag:제외할태그',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: controller.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: controller.clear,
                    ),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
          optionsViewBuilder: (context, onSelected, options) => Align(
            alignment: Alignment.topLeft,
            child: Material(
              elevation: 4,
              borderRadius: BorderRadius.circular(8),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240, maxWidth: 360),
                child: ListView(
                  padding: EdgeInsets.zero,
                  shrinkWrap: true,
                  children: [
                    for (final t in options)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.sell_outlined, size: 18),
                        title: Text(t),
                        onTap: () => onSelected(t),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  final _focus = FocusNode();

  Widget _filterRow() => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(children: [
          FilterChip(
            avatar: const Icon(Icons.favorite, size: 16),
            label: const Text('즐겨찾기'),
            selected: _favOnly,
            onSelected: (v) => setState(() => _favOnly = v),
          ),
          const SizedBox(width: 8),
          PopupMenuButton<LibrarySort>(
            initialValue: _sort,
            onSelected: (v) => setState(() => _sort = v),
            itemBuilder: (_) => const [
              PopupMenuItem(
                  value: LibrarySort.recentRead, child: Text('최근 읽은 순')),
              PopupMenuItem(value: LibrarySort.added, child: Text('추가한 순')),
              PopupMenuItem(value: LibrarySort.title, child: Text('제목 순')),
            ],
            child: Chip(
              avatar: const Icon(Icons.sort, size: 16),
              label: Text(switch (_sort) {
                LibrarySort.recentRead => '최근 읽은 순',
                LibrarySort.added => '추가한 순',
                LibrarySort.title => '제목 순',
              }),
            ),
          ),
          const SizedBox(width: 8),
          ActionChip(
            avatar: Icon(lib.compact ? Icons.view_list : Icons.view_agenda,
                size: 16),
            label: Text(lib.compact ? '간단히 보기' : '기본 보기'),
            onPressed: () => lib.setCompact(!lib.compact),
          ),
          const SizedBox(width: 8),
          ActionChip(
            avatar: const Icon(Icons.sell_outlined, size: 16),
            label: Text('태그 ${lib.allTags.length}'),
            onPressed: _showAllTags,
          ),
        ]),
      );

  Widget _favoriteTagRow() => SizedBox(
        height: 44,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          children: [
            for (final t in lib.favoriteTags)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ActionChip(
                  avatar: const Icon(Icons.star, size: 14),
                  label: Text(t),
                  onPressed: () => _addTagToSearch(t),
                ),
              ),
          ],
        ),
      );

  void _showAllTags() => showModalBottomSheet(
        context: context,
        showDragHandle: true,
        builder: (sheet) => ListenableBuilder(
          listenable: lib,
          builder: (_, __) {
            final tags = lib.allTags;
            if (tags.isEmpty) {
              return const Padding(
                padding: EdgeInsets.all(24),
                child: Text('아직 태그가 없어요. 책을 길게 눌러 태그를 붙여 보세요.'),
              );
            }
            return ListView(
              shrinkWrap: true,
              children: [
                for (final e in tags)
                  ListTile(
                    title: Text(e.key),
                    subtitle: Text('${e.value}권'),
                    onTap: () {
                      Navigator.pop(sheet);
                      _addTagToSearch(e.key);
                    },
                    trailing: IconButton(
                      tooltip: '즐겨찾는 태그',
                      icon: Icon(lib.favoriteTags.contains(e.key)
                          ? Icons.star
                          : Icons.star_border),
                      onPressed: () => lib.toggleFavoriteTag(e.key),
                    ),
                  ),
              ],
            );
          },
        ),
      );

  // ---------- 목록 한 줄 (스와이프: 오른쪽 = 즐겨찾기, 왼쪽 = 서재에서 빼기) ----------
  Widget _tile(BookMeta b) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final exists = b.exists;
    final last = ReaderSettings.instance.lastPage(b.path);
    final progress = b.pageCount > 0 ? (last + 1) / b.pageCount : 0.0;

    final content = InkWell(
      onTap: exists ? () => LibraryPage.openPath(context, b.path) : null,
      onLongPress: () => _editBook(b),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _Cover(path: b.path, size: lib.compact ? 48 : 96),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                if (b.favorite)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Icon(Icons.favorite, size: 16, color: cs.error),
                  ),
                Expanded(
                  child: Text(b.title,
                      maxLines: lib.compact ? 1 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleSmall),
                ),
              ]),
              const SizedBox(height: 2),
              Text(
                !exists
                    ? '파일을 찾을 수 없어요'
                    : b.pageCount == 0
                        ? '아직 안 읽음'
                        : '${last + 1} / ${b.pageCount}쪽',
                style: text.bodySmall
                    ?.copyWith(color: exists ? null : cs.error),
              ),
              if (!lib.compact && b.pageCount > 0) ...[
                const SizedBox(height: 4),
                LinearProgressIndicator(value: progress.clamp(0.0, 1.0)),
              ],
              if (!lib.compact && b.tags.isNotEmpty) ...[
                const SizedBox(height: 6),
                Wrap(spacing: 4, runSpacing: 4, children: [
                  for (final t in b.tags)
                    InkWell(
                      onTap: () => _addTagToSearch(t),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: cs.secondaryContainer,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(t,
                            style: TextStyle(
                                fontSize: 11,
                                color: cs.onSecondaryContainer)),
                      ),
                    ),
                ]),
              ],
            ]),
          ),
        ]),
      ),
    );

    return Dismissible(
      key: ValueKey(b.path),
      background: Container(
        color: cs.primaryContainer,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 24),
        child: Icon(b.favorite ? Icons.heart_broken : Icons.favorite,
            color: cs.onPrimaryContainer),
      ),
      secondaryBackground: Container(
        color: cs.errorContainer,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        child: Icon(Icons.playlist_remove, color: cs.onErrorContainer),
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

  // ---------- 길게 누르기: 제목·태그 편집 ----------
  Future<void> _editBook(BookMeta b) async {
    final title = TextEditingController(text: b.title);
    final tags = TextEditingController(text: b.tags.join(', '));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('책 정보'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: title,
            decoration: const InputDecoration(labelText: '제목'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: tags,
            decoration: const InputDecoration(
              labelText: '태그 (쉼표로 구분)',
              hintText: '예: 액션, 판타지, 완결',
            ),
          ),
          const SizedBox(height: 8),
          Text(b.path,
              style: Theme.of(ctx).textTheme.bodySmall,
              maxLines: 2,
              overflow: TextOverflow.ellipsis),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('취소')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('저장')),
        ],
      ),
    );
    if (ok == true) {
      lib.rename(b.path, title.text);
      lib.setTags(b.path, tags.text.split(','));
    }
    title.dispose();
    tags.dispose();
  }
}

/// 표지 썸네일 (첫 페이지, 표시 크기에 맞춰 줄여서 메모리 절약)
class _Cover extends StatelessWidget {
  final String path;
  final double size;
  const _Cover({required this.path, required this.size});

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
                snap.connectionState == ConnectionState.done
                    ? Icons.menu_book_outlined
                    : Icons.hourglass_empty,
                color: cs.onSurfaceVariant,
              );
            }
            return Image.memory(
              bytes,
              fit: BoxFit.cover,
              cacheWidth:
                  (w * MediaQuery.devicePixelRatioOf(context)).round(),
              gaplessPlayback: true,
              errorBuilder: (_, __, ___) => Icon(
                  Icons.broken_image_outlined,
                  color: cs.onSurfaceVariant),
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
        ]),
      ),
    );
