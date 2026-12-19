import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

/// 기기에 있는 내 파일(폴더 / ZIP / CBZ)을 '책'으로 읽어 들입니다.
/// 네트워크에서 내려받는 기능은 없고, 사용자가 직접 고른 파일만 엽니다.
class LocalBook {
  final String path;
  final String title;
  final List<BookPage> pages;

  /// 폴더에서 연 책인지 (빈 폴더 안내용)
  final bool isFolder;

  LocalBook(this.path, this.title, this.pages, {this.isFolder = false});

  static const _imageExt = {
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.gif',
    '.bmp',
    '.avif'
  };

  static bool isImage(String name) =>
      _imageExt.contains(p.extension(name).toLowerCase()) &&
      !p.basename(name).startsWith('.');

  /// '1.jpg, 2.jpg, 10.jpg'를 사람이 기대하는 순서로 정렬
  static int naturalCompare(String a, String b) {
    final re = RegExp(r'(\d+)|(\D+)');
    final ma = re.allMatches(a.toLowerCase()).toList();
    final mb = re.allMatches(b.toLowerCase()).toList();
    for (var i = 0; i < ma.length && i < mb.length; i++) {
      final x = ma[i].group(0)!, y = mb[i].group(0)!;
      final nx = int.tryParse(x), ny = int.tryParse(y);
      final c = (nx != null && ny != null) ? nx.compareTo(ny) : x.compareTo(y);
      if (c != 0) return c;
    }
    return ma.length.compareTo(mb.length);
  }

  static Future<LocalBook> open(String path) async {
    final type = await FileSystemEntity.type(path);
    if (type == FileSystemEntityType.directory) {
      final files = Directory(path)
          .listSync()
          .whereType<File>()
          .where((f) => isImage(f.path))
          .toList()
        ..sort((a, b) => naturalCompare(a.path, b.path));
      return LocalBook(
          path, p.basename(path), [for (final f in files) BookPage.file(f)],
          isFolder: true);
    }

    final ext = p.extension(path).toLowerCase();
    if (ext == '.zip' || ext == '.cbz') {
      final input = InputFileStream(path);
      try {
        final archive = ZipDecoder().decodeStream(input);
        final entries = archive.files
            .where((e) => e.isFile && isImage(e.name))
            .toList()
          ..sort((a, b) => naturalCompare(a.name, b.name));
        final pages = [
          for (final e in entries) BookPage.memory(e.readBytes()!)
        ];
        return LocalBook(path, p.basenameWithoutExtension(path), pages);
      } finally {
        await input.close();
      }
    }
    throw UnsupportedError('지원하지 않는 형식이에요: $ext (폴더, ZIP, CBZ만 가능)');
  }
}

/// 한 페이지: 파일이거나(폴더) 메모리 바이트(압축 파일)
class BookPage {
  final File? file;
  final Uint8List? bytes;
  BookPage.file(File this.file) : bytes = null;
  BookPage.memory(Uint8List this.bytes) : file = null;
}
