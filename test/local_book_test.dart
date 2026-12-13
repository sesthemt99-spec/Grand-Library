import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toonhub/reader/local_book.dart';

void main() {
  test('CBZ 안의 이미지만 사람 기준 순서(1,2,10)로 읽는다', () async {
    final dir = await Directory.systemTemp.createTemp('toonhub');
    final a = Archive();
    for (final n in ['10.jpg', '2.jpg', '1.jpg', 'readme.txt', '.hidden.png']) {
      a.addFile(ArchiveFile(n, 3, [1, 2, 3]));
    }
    final path = '${dir.path}/book.cbz';
    File(path).writeAsBytesSync(ZipEncoder().encode(a));

    final book = await LocalBook.open(path);
    expect(book.title, 'book');
    expect(book.pages.length, 3);

    final folder = await Directory('${dir.path}/folder').create();
    for (final n in ['p10.png', 'p2.png', 'p1.png']) {
      File('${folder.path}/$n').writeAsBytesSync([0]);
    }
    final b2 = await LocalBook.open(folder.path);
    expect(b2.pages.map((p) => p.file!.uri.pathSegments.last).toList(),
        ['p1.png', 'p2.png', 'p10.png']);
  });
}
