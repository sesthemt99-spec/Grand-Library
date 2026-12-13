import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'local_book.dart';
import 'reader_screen.dart';
import 'reader_settings.dart';

/// '내 파일' 탭: 기기에 있는 폴더·ZIP·CBZ를 골라 이미지 뷰어로 엽니다.
/// (구매 후 DRM 없이 받은 파일, 직접 스캔한 책, 내 그림 등)
class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key});

  static Future<void> openPath(BuildContext context, String path) async {
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final book = await LocalBook.open(path);
      ReaderSettings.instance.addRecentBook(path);
      await nav.push(
          MaterialPageRoute(builder: (_) => ReaderScreen(book: book)));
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
    // 그럴 땐 앱 캐시에 복사해 둔 뒤 엽니다.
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
    final path = await FilePicker.getDirectoryPath();
    if (path != null && context.mounted) await openPath(context, path);
  }

  @override
  Widget build(BuildContext context) {
    final s = ReaderSettings.instance;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final books = s.recentBooks;
        if (books.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                '기기에 있는 만화 파일을 열어 보세요.\n'
                '아래 + 버튼으로 폴더나 ZIP·CBZ 파일을 고를 수 있어요.',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        return ListView.builder(
          itemCount: books.length,
          itemBuilder: (_, i) {
            final path = books[i];
            final isDir = FileSystemEntity.isDirectorySync(path);
            final exists = isDir || File(path).existsSync();
            return ListTile(
              leading: Icon(isDir ? Icons.folder_outlined : Icons.archive_outlined),
              title: Text(p.basename(path), maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                exists ? '${s.lastPage(path) + 1}쪽부터 이어보기' : '파일을 찾을 수 없어요',
                maxLines: 1,
              ),
              enabled: exists,
              onTap: () => openPath(context, path),
              trailing: IconButton(
                tooltip: '목록에서 지우기 (파일은 그대로)',
                icon: const Icon(Icons.close),
                onPressed: () => s.removeRecentBook(path),
              ),
            );
          },
        );
      },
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
