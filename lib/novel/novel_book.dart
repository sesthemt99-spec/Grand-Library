import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:cp949_codec/cp949_codec.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

/// 소설 한 화(챕터)
class NovelChapter {
  final String title;
  final List<String> paragraphs;
  const NovelChapter(this.title, this.paragraphs);

  int get length => paragraphs.fold(0, (n, s) => n + s.length);
}

/// 소설 한 권 (TXT · EPUB · 웹소설 한 화)
class NovelBook {
  final String path; // 파일 경로 또는 웹 주소
  final String title;
  final String? author;
  final List<NovelChapter> chapters;
  final Uint8List? cover;

  /// 읽어 들인 글자 인코딩 (TXT만: utf-8 · utf-16 · cp949)
  final String? encoding;

  const NovelBook({
    required this.path,
    required this.title,
    required this.chapters,
    this.author,
    this.cover,
    this.encoding,
  });

  static bool isNovelPath(String path) {
    final e = p.extension(path).toLowerCase();
    return e == '.txt' || e == '.epub';
  }

  static Future<NovelBook> open(String path) async {
    final ext = p.extension(path).toLowerCase();
    if (ext == '.txt') {
      final bytes = await File(path).readAsBytes();
      return parseTxt(bytes, path: path);
    }
    if (ext == '.epub') {
      final bytes = await File(path).readAsBytes();
      return parseEpub(bytes, path: path);
    }
    throw UnsupportedError('지원하지 않는 소설 형식이에요: $ext (TXT, EPUB만 가능)');
  }
}

// ---------------------------------------------------------------------------
// TXT
// ---------------------------------------------------------------------------

/// 글자 인코딩을 알아내서 문자열로. 깨짐 방지 순서:
/// 1) BOM(UTF-8 · UTF-16 LE/BE) 2) UTF-8(엄격) 3) CP949(EUC-KR 포함) 4) UTF-8(깨진 글자 허용)
({String text, String encoding}) decodeTextBytes(Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return (
      text: utf8.decode(bytes.sublist(3), allowMalformed: true),
      encoding: 'utf-8'
    );
  }
  if (bytes.length >= 2 &&
      ((bytes[0] == 0xFF && bytes[1] == 0xFE) ||
          (bytes[0] == 0xFE && bytes[1] == 0xFF))) {
    final le = bytes[0] == 0xFF;
    final units = <int>[];
    for (var i = 2; i + 1 < bytes.length; i += 2) {
      units.add(
          le ? bytes[i] | (bytes[i + 1] << 8) : (bytes[i] << 8) | bytes[i + 1]);
    }
    return (text: String.fromCharCodes(units), encoding: 'utf-16');
  }
  try {
    return (text: utf8.decode(bytes), encoding: 'utf-8');
  } on FormatException {
    // UTF-8이 아니면 한글 윈도우 인코딩(CP949 = EUC-KR 확장)으로
  }
  try {
    final t = cp949.decode(bytes);
    // 해석이 거의 안 되면(이상한 글자가 많으면) 마지막 수단으로
    final bad = '�'.allMatches(t).length;
    if (t.isNotEmpty && bad <= t.length ~/ 50) {
      return (text: t, encoding: 'cp949');
    }
  } catch (_) {}
  return (text: utf8.decode(bytes, allowMalformed: true), encoding: 'utf-8?');
}

/// 화(챕터) 제목처럼 보이는 줄: '제 12 화', '12화 - 시작', '3장', 'Chapter 5',
/// '프롤로그', '에필로그', '외전 1', '# 제목'
final _chapterLine = RegExp(
  r'^(?:'
  r'(?:제\s*)?\d{1,5}\s*(?:화|장|편|부|회|막)(?:$|[\s.:\-–—\]\)〉》』」]|\s*[\[(<〈《『「])'
  r'|(?:chapter|chap\.?|ch\.?|episode|ep\.?)\s*\d{1,5}\b'
  r'|(?:프롤로그|에필로그|서장|종장|외전|번외|후기|작가\s*후기|prologue|epilogue)'
  r'|#{1,3}\s+\S'
  r')',
  caseSensitive: false,
);

bool looksLikeChapterTitle(String line) {
  final t = line.trim();
  return t.isNotEmpty && t.length <= 40 && _chapterLine.hasMatch(t);
}

/// TXT를 문단 · 화로 나눠요. 제목 줄을 2개 이상 찾으면 그걸로 나누고,
/// 못 찾으면 읽기 좋은 크기(약 [chunkChars]자)로 나눠 '1 / n'처럼 이름 붙여요.
List<NovelChapter> splitTxtChapters(String text, {int chunkChars = 12000}) {
  final lines = const LineSplitter()
      .convert(text.replaceAll('\r\n', '\n'))
      .map((l) => l.trimRight())
      .toList();
  final paras = [
    for (final l in lines)
      if (l.trim().isNotEmpty) l.trim()
  ];
  final titleIdx = [
    for (var i = 0; i < paras.length; i++)
      if (looksLikeChapterTitle(paras[i])) i
  ];
  if (titleIdx.length >= 2) {
    final out = <NovelChapter>[];
    if (titleIdx.first > 0) {
      out.add(NovelChapter('처음', paras.sublist(0, titleIdx.first)));
    }
    for (var k = 0; k < titleIdx.length; k++) {
      final s = titleIdx[k];
      final e = k + 1 < titleIdx.length ? titleIdx[k + 1] : paras.length;
      out.add(NovelChapter(paras[s].replaceFirst(RegExp(r'^#{1,3}\s+'), ''),
          paras.sublist(s + 1, e)));
    }
    return out;
  }
  // 제목을 못 찾음: 일정 크기로
  final out = <List<String>>[[]];
  var size = 0;
  for (final para in paras) {
    if (size >= chunkChars && out.last.isNotEmpty) {
      out.add([]);
      size = 0;
    }
    out.last.add(para);
    size += para.length;
  }
  if (out.length == 1) return [NovelChapter('본문', out.first)];
  return [
    for (var i = 0; i < out.length; i++)
      NovelChapter('${i + 1} / ${out.length}', out[i])
  ];
}

NovelBook parseTxt(Uint8List bytes, {required String path}) {
  final d = decodeTextBytes(bytes);
  return NovelBook(
    path: path,
    title: p.basenameWithoutExtension(path),
    chapters: splitTxtChapters(d.text),
    encoding: d.encoding,
  );
}

// ---------------------------------------------------------------------------
// EPUB
// ---------------------------------------------------------------------------

/// XHTML(HTML) 본문 → 문단 목록. 문단 · 제목 · 목록 · 인용 단위로,
/// 겹친 블록은 안쪽 것만 써서 같은 글이 두 번 나오지 않게 해요.
List<String> htmlToParagraphs(String html) {
  final doc = html_parser.parse(html);
  final body = doc.body ?? doc.documentElement;
  if (body == null) return const [];
  for (final e in body.querySelectorAll('script,style,noscript')) {
    e.remove();
  }
  // 본문 속 목차(nav epub:type="toc") 같은 탐색 영역은 빼기
  for (final e in body.querySelectorAll('nav')) {
    if (e.attributes.keys.any((k) => '$k'.endsWith('type'))) e.remove();
  }
  for (final br in body.querySelectorAll('br')) {
    br.replaceWith(dom.Text('\n'));
  }
  const blocks = 'p,h1,h2,h3,h4,h5,h6,li,blockquote,pre,dt,dd,figcaption';
  final els = body.querySelectorAll(blocks);
  final out = <String>[];
  void addText(String t) {
    for (final line in t.split('\n')) {
      final s = line.replaceAll(RegExp(r'[ \t ]+'), ' ').trim();
      if (s.isNotEmpty) out.add(s);
    }
  }

  if (els.isEmpty) {
    addText(body.text);
    return out;
  }
  for (final e in els) {
    if (e.querySelector(blocks) != null) continue; // 안쪽 블록이 따로 나옴
    addText(e.text);
  }
  return out;
}

String _resolve(String baseDir, String href) {
  final clean = Uri.decodeFull(href.split('#').first);
  return p.posix
      .normalize(baseDir.isEmpty ? clean : p.posix.join(baseDir, clean));
}

String? _firstText(XmlElement e, String localName) => e.descendants
    .whereType<XmlElement>()
    .where((x) => x.name.local == localName)
    .map((x) => x.innerText.trim())
    .where((t) => t.isNotEmpty)
    .firstOrNull;

/// EPUB(zip) 바이트 → 책. container.xml → OPF(spine 순서) → 목차(nav 또는 NCX) 제목.
NovelBook parseEpub(Uint8List bytes, {required String path}) {
  final arc = ZipDecoder().decodeBytes(bytes);
  final files = <String, ArchiveFile>{
    for (final f in arc.files)
      if (f.isFile) p.posix.normalize(f.name): f
  };
  String? readText(String name) {
    final f = files[p.posix.normalize(name)];
    if (f == null) return null;
    return utf8.decode(f.content as List<int>, allowMalformed: true);
  }

  final container = readText('META-INF/container.xml');
  if (container == null) {
    throw const FormatException('EPUB 파일이 아니에요 (container.xml 없음).');
  }
  final opfPath = XmlDocument.parse(container)
      .descendants
      .whereType<XmlElement>()
      .firstWhere((e) => e.name.local == 'rootfile',
          orElse: () =>
              throw const FormatException('EPUB 목차 정보(OPF)를 찾지 못했어요.'))
      .getAttribute('full-path')!;
  final opfDir =
      p.posix.dirname(opfPath) == '.' ? '' : p.posix.dirname(opfPath);
  final opfText = readText(opfPath);
  if (opfText == null) throw const FormatException('EPUB OPF 파일이 없어요.');
  final opf = XmlDocument.parse(opfText).rootElement;

  final title = _firstText(opf, 'title') ?? p.basenameWithoutExtension(path);
  final author = _firstText(opf, 'creator');

  // manifest
  final items = <String, ({String href, String type, String props})>{};
  for (final e in opf.descendants.whereType<XmlElement>()) {
    if (e.name.local != 'item') continue;
    final id = e.getAttribute('id');
    final href = e.getAttribute('href');
    if (id == null || href == null) continue;
    items[id] = (
      href: _resolve(opfDir, href),
      type: e.getAttribute('media-type') ?? '',
      props: e.getAttribute('properties') ?? '',
    );
  }

  // spine 순서
  XmlElement? spine;
  for (final e in opf.descendants.whereType<XmlElement>()) {
    if (e.name.local == 'spine') {
      spine = e;
      break;
    }
  }
  final order = <String>[
    if (spine != null)
      for (final r in spine.childElements)
        if (r.name.local == 'itemref' &&
            r.getAttribute('linear') != 'no' &&
            items[r.getAttribute('idref')] != null)
          items[r.getAttribute('idref')]!.href
  ];

  // 목차 제목: 파일 → 첫 목차 제목
  final tocTitles = <String, String>{};
  final navItem =
      items.values.where((i) => i.props.split(' ').contains('nav')).firstOrNull;
  if (navItem != null) {
    final navHtml = readText(navItem.href);
    if (navHtml != null) {
      final navDir = p.posix.dirname(navItem.href) == '.'
          ? ''
          : p.posix.dirname(navItem.href);
      final doc = html_parser.parse(navHtml);
      final navs = doc.querySelectorAll('nav');
      final toc = navs.firstWhere(
          (n) => (n.attributes['epub:type'] ?? n.attributes['type'] ?? '')
              .contains('toc'),
          orElse: () => navs.isEmpty ? dom.Element.tag('nav') : navs.first);
      for (final a in toc.querySelectorAll('a[href]')) {
        final f = _resolve(navDir, a.attributes['href']!);
        final t = a.text.replaceAll(RegExp(r'\s+'), ' ').trim();
        if (t.isNotEmpty) tocTitles.putIfAbsent(f, () => t);
      }
    }
  }
  if (tocTitles.isEmpty) {
    final ncxId = spine?.getAttribute('toc');
    final ncx = (ncxId != null ? items[ncxId] : null) ??
        items.values
            .where((i) => i.type == 'application/x-dtbncx+xml')
            .firstOrNull;
    final ncxText = ncx == null ? null : readText(ncx.href);
    if (ncx != null && ncxText != null) {
      final ncxDir =
          p.posix.dirname(ncx.href) == '.' ? '' : p.posix.dirname(ncx.href);
      for (final np in XmlDocument.parse(ncxText)
          .descendants
          .whereType<XmlElement>()
          .where((e) => e.name.local == 'navPoint')) {
        final label = np.childElements
            .where((e) => e.name.local == 'navLabel')
            .map((e) => e.innerText.replaceAll(RegExp(r'\s+'), ' ').trim())
            .firstOrNull;
        final src = np.childElements
            .where((e) => e.name.local == 'content')
            .map((e) => e.getAttribute('src'))
            .firstOrNull;
        if (label != null && label.isNotEmpty && src != null) {
          tocTitles.putIfAbsent(_resolve(ncxDir, src), () => label);
        }
      }
    }
  }

  // 본문
  final chapters = <NovelChapter>[];
  for (final href in order) {
    final x = readText(href);
    if (x == null) continue;
    final paras = htmlToParagraphs(x);
    if (paras.isEmpty) continue; // 표지 그림뿐인 쪽 등
    var t = tocTitles[href];
    if (t == null) {
      final doc = html_parser.parse(x);
      t = doc.querySelector('h1,h2,h3')?.text.trim() ??
          doc.querySelector('title')?.text.trim();
    }
    if (t == null || t.isEmpty) t = '${chapters.length + 1}장';
    // 본문 첫 문단이 제목과 같으면 빼기 (화면에 제목을 따로 보여 줌)
    final body = paras.first == t ? paras.sublist(1) : paras;
    chapters.add(NovelChapter(t, body));
  }
  if (chapters.isEmpty) {
    throw const FormatException('EPUB에서 읽을 글을 찾지 못했어요.');
  }

  // 표지
  Uint8List? cover;
  String? coverHref = items.values
      .where((i) => i.props.split(' ').contains('cover-image'))
      .firstOrNull
      ?.href;
  if (coverHref == null) {
    final coverId = opf.descendants
        .whereType<XmlElement>()
        .where(
            (e) => e.name.local == 'meta' && e.getAttribute('name') == 'cover')
        .map((e) => e.getAttribute('content'))
        .firstOrNull;
    coverHref = coverId == null ? null : items[coverId]?.href;
  }
  final cf = coverHref == null ? null : files[coverHref];
  if (cf != null) cover = Uint8List.fromList(cf.content as List<int>);

  return NovelBook(
    path: path,
    title: title,
    author: author,
    chapters: chapters,
    cover: cover,
  );
}

/// 서재 표지용: EPUB 표지만 빠르게 (본문은 안 읽음)
Uint8List? epubCoverFromFile(String path) {
  try {
    return parseEpub(File(path).readAsBytesSync(), path: path).cover;
  } catch (_) {
    return null;
  }
}
