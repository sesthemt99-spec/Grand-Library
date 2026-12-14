import 'dart:convert';

import '../novel/novel_book.dart';
import '../novel/novel_reader_screen.dart';

/// 웹소설 페이지에서 뽑아낸 한 화
class WebNovelPage {
  final String url;
  final String title; // 작품(사이트) 제목
  final String chapterTitle; // 화 제목
  final List<String> paragraphs;
  final String? prevUrl;
  final String? nextUrl;

  /// 소설 본문처럼 보이는지 (글이 충분히 길고 링크가 적음)
  final bool looksLikeNovel;

  const WebNovelPage({
    required this.url,
    required this.title,
    required this.chapterTitle,
    required this.paragraphs,
    this.prevUrl,
    this.nextUrl,
    this.looksLikeNovel = false,
  });

  int get length => paragraphs.fold(0, (n, s) => n + s.length);

  /// evaluateJavascript 결과(JSON 문자열 또는 Map) → 페이지. 못 읽으면 null.
  static WebNovelPage? parse(Object? raw, {required String pageUrl}) {
    Object? data = raw;
    if (raw is String) {
      try {
        data = jsonDecode(raw);
      } catch (_) {
        return null;
      }
    }
    if (data is! Map) return null;
    final paras = [
      for (final p in (data['paragraphs'] as List? ?? const []))
        if (p is String && p.trim().isNotEmpty) p.trim()
    ];
    String? link(Object? v) {
      if (v is! String || v.isEmpty) return null;
      final u = Uri.tryParse(v);
      if (u == null || !(u.scheme == 'http' || u.scheme == 'https')) {
        return null;
      }
      return v == pageUrl ? null : v;
    }

    final title = (data['title'] as String? ?? '').trim();
    var chapter = (data['chapterTitle'] as String? ?? '').trim();
    if (chapter.isEmpty) chapter = title;
    // 본문 첫 줄이 화 제목과 같으면 빼기 (리더가 제목을 따로 보여 줌)
    if (paras.isNotEmpty && paras.first == chapter) paras.removeAt(0);
    return WebNovelPage(
      url: (data['url'] as String?) ?? pageUrl,
      title: title.isEmpty ? chapter : title,
      chapterTitle: chapter.isEmpty ? '본문' : chapter,
      paragraphs: paras,
      prevUrl: link(data['prev']),
      nextUrl: link(data['next']),
      looksLikeNovel: data['novel'] == true,
    );
  }

  /// 리더에 넘길 책 (한 화짜리). 위치 저장 키 = 페이지 주소
  NovelBook toBook() => NovelBook(
        path: url,
        title: title,
        chapters: [NovelChapter(chapterTitle, paragraphs)],
      );
}

/// 웹소설 리더의 이전/다음 화: 페이지에서 찾은 링크를 웹 뷰어로 열어 다시 뽑아요
class WebNovelSource implements NovelChapterSource {
  WebNovelPage page;
  final Future<WebNovelPage?> Function(String url) open;
  WebNovelSource(this.page, this.open);

  String? urlFor(int dir) => dir < 0 ? page.prevUrl : page.nextUrl;

  /// 북마크 이름: '작품 제목 - 화 제목' (같으면 하나만)
  String get bookmarkTitle =>
      page.title == page.chapterTitle || page.title.contains(page.chapterTitle)
          ? page.title
          : '${page.title} - ${page.chapterTitle}';

  @override
  bool canLoad(int dir) => urlFor(dir) != null;

  @override
  Future<NovelBook?> load(int dir) async {
    final url = urlFor(dir);
    if (url == null) return null;
    final next = await open(url);
    if (next == null || next.paragraphs.isEmpty) return null;
    page = next;
    return next.toBook();
  }
}

/// 지금 페이지에서 소설 본문 · 제목 · 이전/다음 화 링크를 찾는 스크립트.
/// 결과는 JSON 문자열: {url,title,chapterTitle,paragraphs[],prev,next,novel,chars}
///
/// - 본문: 문단(p · br로 나뉜 줄)의 글자 수가 가장 많고 링크가 적은 블록을 골라,
///   화면에 보이는 글만 블록 · 줄바꿈 단위로 문단으로 나눠요.
///   댓글 · 메뉴 · 광고 · 공유 버튼 · 숨김 요소는 뺍니다.
/// - 이전/다음 화: <link rel=prev/next>, rel 링크, '이전화/다음화/다음편/Next' 같은
///   글자 · title · aria-label 순서로 찾아요. 자바스크립트 버튼(주소 없음)은 못 써요.
const String webNovelExtractJs = r'''
(function () {
  var NEG = /(comment|reply|footer|header|nav|menu|sidebar|side-bar|aside|banner|advert|\bad\b|ads|sponsor|share|social|recommend|related|popular|ranking|login|gnb|lnb|breadcrumb|pagination|paging|toolbar|btn|button|cmt|댓글)/i;
  var POS = /(content|article|novel|viewer|view|text|body|chapter|episode|story|entry|post|read|detail|txt)/i;
  var SKIP = {SCRIPT:1,STYLE:1,NOSCRIPT:1,IFRAME:1,BUTTON:1,NAV:1,FORM:1,SELECT:1,INPUT:1,TEXTAREA:1,SVG:1,INS:1,ASIDE:1,FOOTER:1,HEADER:1,VIDEO:1,AUDIO:1,CANVAS:1,OBJECT:1,EMBED:1,TEMPLATE:1};
  function sig(el) { return ((el.id || '') + ' ' + (typeof el.className === 'string' ? el.className : '')); }
  function hidden(el) {
    var cs = window.getComputedStyle(el);
    return cs.display === 'none' || cs.visibility === 'hidden' || cs.opacity === '0';
  }
  function textLen(el) { return (el.textContent || '').replace(/\s+/g, '').length; }
  function linkLen(el) {
    var n = 0, a = el.querySelectorAll('a');
    for (var i = 0; i < a.length; i++) n += textLen(a[i]);
    return n;
  }

  // ---------- 본문 블록 고르기 ----------
  var best = null, bestScore = 0;
  var cands = document.querySelectorAll('article,main,section,div,td,#content,[class*=content],[id*=content]');
  for (var i = 0; i < cands.length; i++) {
    var el = cands[i];
    var total = textLen(el);
    if (total < 200) continue;
    // 문단 신호: 직접 자식 p 와 br 개수, 직접 자식 글 조각 길이
    var direct = 0, paras = 0, brs = 0;
    for (var c = el.firstChild; c; c = c.nextSibling) {
      if (c.nodeType === 3) direct += c.textContent.replace(/\s+/g, '').length;
      else if (c.nodeType === 1) {
        if (c.tagName === 'P') { paras++; direct += textLen(c); }
        else if (c.tagName === 'BR') brs++;
        else if (c.tagName === 'DIV' && c.children.length === 0) { paras++; direct += textLen(c); }
      }
    }
    if (direct < 150) continue;
    var ld = linkLen(el) / Math.max(1, total);
    var score = direct * (1 - ld) + paras * 20 + brs * 8;
    var s = sig(el);
    if (NEG.test(s) && !POS.test(s)) score *= 0.2;
    else if (POS.test(s)) score *= 1.3;
    if (score > bestScore) { bestScore = score; best = el; }
  }

  // ---------- 문단 모으기 ----------
  var out = [], buf = '';
  function flush() {
    var t = buf.replace(/[ \t 　]+/g, ' ').trim();
    if (t) out.push(t);
    buf = '';
  }
  function walk(el, depth) {
    for (var c = el.firstChild; c; c = c.nextSibling) {
      if (c.nodeType === 3) { buf += c.textContent.replace(/\s*\n\s*/g, ' '); continue; }
      if (c.nodeType !== 1) continue;
      if (SKIP[c.tagName.toUpperCase()]) continue;
      if (c.tagName === 'BR') { flush(); continue; }
      if (hidden(c)) continue;
      var s = sig(c);
      if (NEG.test(s) && !POS.test(s)) continue;
      // 링크만 잔뜩인 줄(목록 · 메뉴)은 빼기
      var tl = textLen(c);
      if (tl > 0 && c.tagName !== 'A' && linkLen(c) / tl > 0.7 && tl < 400) continue;
      var block = window.getComputedStyle(c).display.indexOf('inline') !== 0;
      if (block) flush();
      walk(c, depth + 1);
      if (block) flush();
    }
  }
  var chars = 0;
  if (best) { walk(best, 0); flush(); }
  for (var k = 0; k < out.length; k++) chars += out[k].length;

  // ---------- 제목 ----------
  function clean(t) { return (t || '').replace(/\s+/g, ' ').trim(); }
  var og = document.querySelector('meta[property="og:title"]');
  var docTitle = clean(og && og.content) || clean(document.title);
  var chapterTitle = '';
  var heads = (best && best.querySelectorAll('h1,h2,h3,h4')) || [];
  if (heads.length) chapterTitle = clean(heads[0].textContent);
  if (!chapterTitle) {
    var hs = document.querySelectorAll('h1,h2,h3,[class*=title],[class*=subject],[id*=title]');
    for (var h = 0; h < hs.length; h++) {
      var t = clean(hs[h].textContent);
      if (t && t.length <= 80 && !hidden(hs[h]) && (!best || !best.contains(hs[h]) || hs[h] === best)) {
        if (/(\d+\s*(화|편|회|장))|chapter|ep\.?\s*\d/i.test(t)) { chapterTitle = t; break; }
        if (!chapterTitle) chapterTitle = t;
      }
    }
  }
  if (!chapterTitle) chapterTitle = docTitle;

  // ---------- 이전 / 다음 화 ----------
  var here = location.href.split('#')[0];
  function usable(href) {
    if (!href) return '';
    if (/^(javascript:|mailto:|tel:)/i.test(href)) return '';
    var abs;
    try { abs = new URL(href, location.href).href; } catch (e) { return ''; }
    if (!/^https?:/.test(abs)) return '';
    if (abs.split('#')[0] === here) return '';
    return abs;
  }
  function find(dir) {
    var rel = document.querySelector('link[rel~="' + dir + '"][href],a[rel~="' + dir + '"][href]');
    if (rel && usable(rel.getAttribute('href'))) return usable(rel.getAttribute('href'));
    var strong = dir === 'next'
      ? /^(다음\s*(화|편|회|장|글|에피소드|이야기)|next\s*(chapter|episode|ep)?)\s*[>›»→▶]*$/i
      : /^[<‹«←◀]*\s*(이전\s*(화|편|회|장|글|에피소드|이야기)|prev(ious)?\s*(chapter|episode|ep)?)$/i;
    var weak = dir === 'next' ? /^(다음|next|[>›»→▶])$/i : /^(이전|prev|[<‹«←◀])$/i;
    var as = document.querySelectorAll('a[href]');
    var weakHit = '';
    for (var i = 0; i < as.length; i++) {
      var a = as[i];
      var label = clean(a.textContent) || clean(a.getAttribute('title')) || clean(a.getAttribute('aria-label'));
      if (!label) {
        var img = a.querySelector('img[alt]');
        if (img) label = clean(img.getAttribute('alt'));
      }
      label = label.replace(/\s+/g, ' ');
      var u = usable(a.getAttribute('href'));
      if (!u) continue;
      if (strong.test(label)) return u;
      if (!weakHit && weak.test(label)) weakHit = u;
    }
    return weakHit;
  }

  var novel = chars >= 600 && out.length >= 5;
  return JSON.stringify({
    url: location.href,
    title: docTitle,
    chapterTitle: chapterTitle,
    paragraphs: out,
    prev: find('prev'),
    next: find('next'),
    novel: novel,
    chars: chars
  });
})();
''';
