import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:cp949_codec/cp949_codec.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:toonhub/novel/novel_book.dart';
import 'package:toonhub/novel/novel_settings.dart';

Uint8List _zip(Map<String, String> files) {
  final a = Archive();
  files.forEach((name, text) {
    final b = utf8.encode(text);
    a.addFile(ArchiveFile(name, b.length, b));
  });
  return Uint8List.fromList(ZipEncoder().encode(a));
}

void main() {
  group('TXT 인코딩', () {
    const ko = '제1화 시작\n안녕하세요. 한글 소설입니다.';
    test('UTF-8 (BOM 있음/없음)', () {
      final plain = Uint8List.fromList(utf8.encode(ko));
      expect(decodeTextBytes(plain).text, ko);
      expect(decodeTextBytes(plain).encoding, 'utf-8');
      final bom = Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(ko)]);
      expect(decodeTextBytes(bom).text, ko);
    });
    test('EUC-KR / CP949 폴백 (깨지지 않음)', () {
      final bytes = Uint8List.fromList(cp949.encode(ko));
      final d = decodeTextBytes(bytes);
      expect(d.encoding, 'cp949');
      expect(d.text, ko);
      // CP949 확장 글자(EUC-KR에 없는 '똠', '햏')도
      final ext = Uint8List.fromList(cp949.encode('똠방각하 햏'));
      expect(decodeTextBytes(ext).text, '똠방각하 햏');
    });
    test('UTF-16 LE/BE (BOM)', () {
      List<int> le(String s) => [
            0xFF,
            0xFE,
            for (final c in s.codeUnits) ...[c & 0xFF, c >> 8]
          ];
      List<int> be(String s) => [
            0xFE,
            0xFF,
            for (final c in s.codeUnits) ...[c >> 8, c & 0xFF]
          ];
      expect(decodeTextBytes(Uint8List.fromList(le(ko))).text, ko);
      expect(decodeTextBytes(Uint8List.fromList(be(ko))).text, ko);
    });
  });

  group('TXT 화 나누기', () {
    test('제목 줄로 나누기 (앞부분은 "처음")', () {
      const t = '작가의 말\n\n제 1 화 시작\n첫 문단.\n\n둘째 문단.\n'
          '2화 - 만남\n만남 문단\n프롤로그 아님 이건 본문 문장입니다 왜냐하면 길기 때문이에요 정말로 길어요 아주 길게 써 봅니다\n'
          'Chapter 3\n영어 제목\n에필로그\n끝.';
      final ch = splitTxtChapters(t);
      expect(ch.map((c) => c.title).toList(),
          ['처음', '제 1 화 시작', '2화 - 만남', 'Chapter 3', '에필로그']);
      expect(ch[1].paragraphs, ['첫 문단.', '둘째 문단.']);
      expect(ch[2].paragraphs.length, 2); // 긴 문장은 제목으로 안 봄
    });
    test('제목 줄이 없으면 크기로 나누기', () {
      final t = List.generate(30, (i) => '문단 $i ' * 50).join('\n');
      final ch = splitTxtChapters(t, chunkChars: 2000);
      expect(ch.length, greaterThan(1));
      expect(ch.first.title, '1 / ${ch.length}');
      expect(ch.expand((c) => c.paragraphs).length, 30);
      expect(splitTxtChapters('한 줄').single.title, '본문');
    });
    test('제목처럼 보이는 줄', () {
      expect(looksLikeChapterTitle('제12화'), isTrue);
      expect(looksLikeChapterTitle('12화 [특별편]'), isTrue);
      expect(looksLikeChapterTitle('외전 2'), isTrue);
      expect(looksLikeChapterTitle('# 첫 장'), isTrue);
      expect(looksLikeChapterTitle('그는 12화분을 샀다'), isFalse);
      expect(looksLikeChapterTitle('100화를 넘긴 연재가 끝났다. 독자들은 기뻐했고 작가는 울었다.'),
          isFalse);
    });
  });

  group('EPUB', () {
    Uint8List book({bool nav = true}) => _zip({
          'mimetype': 'application/epub+zip',
          'META-INF/container.xml': '''<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>''',
          'OEBPS/content.opf': '''<?xml version="1.0"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>테스트 소설</dc:title><dc:creator>홍길동</dc:creator>
    <meta name="cover" content="cov"/>
  </metadata>
  <manifest>
    ${nav ? '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>' : ''}
    <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
    <item id="cov" href="img/cover.jpg" media-type="image/jpeg"/>
    <item id="c0" href="text/cover.xhtml" media-type="application/xhtml+xml"/>
    <item id="c1" href="text/ch%201.xhtml" media-type="application/xhtml+xml"/>
    <item id="c2" href="text/ch2.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine toc="ncx"><itemref idref="c0"/><itemref idref="c1"/><itemref idref="c2"/></spine>
</package>''',
          'OEBPS/nav.xhtml':
              '''<html xmlns:epub="http://www.idpf.org/2007/ops"><body>
<nav epub:type="toc"><ol>
  <li><a href="text/ch%201.xhtml">1화 출발</a></li>
  <li><a href="text/ch2.xhtml#s1">2화 도착</a></li>
</ol></nav></body></html>''',
          'OEBPS/toc.ncx':
              '''<?xml version="1.0"?><ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><navMap>
  <navPoint id="a"><navLabel><text>NCX 1장</text></navLabel><content src="text/ch%201.xhtml"/></navPoint>
  <navPoint id="b"><navLabel><text>NCX 2장</text></navLabel><content src="text/ch2.xhtml"/></navPoint>
</navMap></ncx>''',
          'OEBPS/img/cover.jpg': 'JPEGDATA',
          'OEBPS/text/cover.xhtml':
              '<html><body><img src="../img/cover.jpg"/></body></html>',
          'OEBPS/text/ch 1.xhtml': '''<html><head><title>t</title></head><body>
<h1>1화 출발</h1><p>첫 문단입니다.</p><div><p>둘째&#160; 문단<br/>이어지는 줄</p></div>
<blockquote><p>인용 문단</p></blockquote><script>var x=1;</script></body></html>''',
          'OEBPS/text/ch2.xhtml': '<html><body><p>마지막 문단.</p></body></html>',
        });

    test('목차(nav) 제목 · spine 순서 · 문단 · 표지', () {
      final b = parseEpub(book(), path: '/x/t.epub');
      expect(b.title, '테스트 소설');
      expect(b.author, '홍길동');
      expect(b.chapters.map((c) => c.title).toList(), ['1화 출발', '2화 도착']);
      expect(
          b.chapters[0].paragraphs, ['첫 문단입니다.', '둘째 문단', '이어지는 줄', '인용 문단']);
      expect(b.chapters[1].paragraphs, ['마지막 문단.']);
      expect(utf8.decode(b.cover!), 'JPEGDATA');
    });
    test('nav가 없으면 NCX 목차', () {
      final b = parseEpub(book(nav: false), path: '/x/t.epub');
      expect(b.chapters.map((c) => c.title).toList(), ['NCX 1장', 'NCX 2장']);
    });
    test('EPUB가 아니면 알기 쉬운 오류', () {
      expect(() => parseEpub(_zip({'a.txt': 'x'}), path: 'a.epub'),
          throwsFormatException);
    });
  });

  test('읽던 곳 저장 형식', () {
    expect(NovelPosition.parse('3:0.5').chapter, 3);
    expect(NovelPosition.parse('3:0.5').offset, 0.5);
    expect(NovelPosition.parse(null).chapter, 0);
    expect(NovelPosition.parse('x:9').offset, 1.0);
    expect(const NovelPosition(2, 0.25).toString(), '2:0.2500');
  });
}
