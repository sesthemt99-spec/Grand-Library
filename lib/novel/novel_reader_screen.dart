import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter/foundation.dart' show listEquals, Uint8List;
import 'package:file_picker/file_picker.dart';

import '../assist/assist_overlay.dart';
import '../features/manga_translation/translation_settings.dart';
import '../features/novel_translation/novel_translation_export.dart';
import '../features/novel_translation/novel_translation_queue.dart';
import '../features/novel_translation/novel_translation_settings.dart';
import '../features/novel_translation/ui/novel_translation_badge.dart';
import '../features/novel_translation/ui/novel_translation_section.dart';
import '../reader/library_store.dart';
import '../reader/page_turn.dart';
import '../reader/reader_settings.dart';
import '../reader/screen_profile.dart';
import '../reader/tap_zones.dart';
import '../reader/volume_keys.dart';
import 'book_spread.dart';
import 'novel_book.dart';
import 'novel_settings.dart';
import 'paginate.dart';

/// 웹소설처럼 바깥에서 이전/다음 화를 불러오는 경우 (웹 뷰어 연동)
abstract class NovelChapterSource {
  bool canLoad(int dir);

  /// 이전(-1)/다음(1) 화를 불러와 새 책(한 화)으로 돌려줘요. 못 찾으면 null.
  Future<NovelBook?> load(int dir);
}

/// 소설 리더 (TXT · EPUB · 웹소설 리더 모드 공통).
/// - 세로 스크롤 / 좌우 페이지 넘김, 글자 크기 · 줄 간격 · 좌우 여백 · 문단 간격
/// - 배경 테마: 기본 · 미색(세피아) · 다크
/// - 목차(화 목록), 이전/다음 화, 읽던 곳 자동 저장 · 이어보기
/// - 터치존(설정 > 터치존을 그대로 사용), 키보드 · 마우스, 북마크, 눈 보호 필터, 화면 켜짐 유지
/// - 키보드: ←/→ 쪽(스크롤 모드는 한 화면), ↑/↓ 조금, Space/PgDn · Shift+Space/PgUp 한 화면,
///   Home/End 화의 처음/끝, [ / ] 또는 P/N 이전/다음 화, +/− 글자 크기,
///   C 목차, B 북마크, V 넘김 방식, E 넘김 효과, W 1장/2장씩 넘기기, T 배경 테마, M 메뉴, Esc 닫기
class NovelReaderScreen extends StatefulWidget {
  final NovelBook book;

  /// 웹소설이면 이전/다음 화 불러오기
  final NovelChapterSource? source;

  /// 닫기 버튼 글자 (웹: '원본 웹페이지')
  final String closeLabel;

  /// 북마크 (로컬: 서재 즐겨찾기, 웹: 북마크)
  final bool Function(NovelBook book)? isBookmarked;
  final void Function(NovelBook book)? onToggleBookmark;

  /// 읽는 화가 바뀌거나 위치가 저장될 때 (진도 기록용)
  final void Function(NovelBook book, NovelPosition pos)? onProgress;

  /// 소설 번역 큐 (테스트에서 바꿔 끼워요, 없으면 리더가 만들어요)
  final NovelTranslationQueue? translationQueue;

  const NovelReaderScreen({
    super.key,
    required this.book,
    this.source,
    this.closeLabel = '닫기',
    this.isBookmarked,
    this.onToggleBookmark,
    this.onProgress,
    this.translationQueue,
  });

  @override
  State<NovelReaderScreen> createState() => NovelReaderScreenState();
}

class NovelReaderScreenState extends State<NovelReaderScreen>
    with WidgetsBindingObserver {
  final ns = NovelSettings.instance;
  final rs = ReaderSettings.instance;
  final nts = NovelTranslationSettings.instance;

  /// 소설 번역 큐 (원본은 그대로, 화면에서만 번역으로 바꿔 보여요)
  late final NovelTranslationQueue nt =
      widget.translationQueue ?? NovelTranslationQueue();

  late NovelBook book = widget.book;
  int chapter = 0;
  bool _ui = false;
  bool _loading = false;

  // 스크롤 모드
  ScrollController _scroll = ScrollController();

  // 페이지 모드
  PageController? _pager;
  PageTurner? _turner;
  List<List<PageSegment>> _pages = const [];
  String _pagesKey = '';

  /// [_pages]를 나눌 때 쓴 문단의 원문 번호 (번역 · 병기 표시용)
  List<int> _pagesSrc = const [];
  int _pagesSrcOf(int para) =>
      para >= 0 && para < _pagesSrc.length ? _pagesSrc[para] : -1;
  String _pagesLayoutKey = '';
  int page = 0;

  /// 화를 바꾼 뒤 이동할 위치 (0~1, 1 = 끝)
  double? _pendingOffset;

  /// 화면 크기가 바뀌었는데(접기 · 펼치기 · 회전 · 창 크기) 아직 쪽을 다시 나누기 전
  bool _relayoutPending = false;

  /// 그사이 들어온 넘김 (+ 다음, − 이전). 다시 나눈 뒤 넘김 효과와 함께 이어서 넘겨요
  /// (예전엔 새 크기로 쪽을 나누며 효과 없이 바로 바뀌었어요)
  int _queuedTurn = 0;

  @override
  void didChangeMetrics() {
    if (_paged) {
      _relayoutPending = true;
    } else {
      // 스크롤 보기: 접고 펴거나 돌리면 줄 위치가 바뀌니, 자리 잡은 뒤 다시 맞춰요
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_scrollClip != null) setState(() => _scrollClip = null);
        WidgetsBinding.instance.addPostFrameCallback((_) => _settleScroll());
      });
    }
  }

  /// 크기가 바뀌는 중이면 넘김을 모아 두기. 모았으면 true.
  bool _queueIfRelayout(int dir) {
    if (!_paged || !_relayoutPending) return false;
    _queuedTurn = (_queuedTurn + dir).clamp(-6, 6);
    return true;
  }

  /// 쪽을 다시 나눈 뒤(새 PageView가 자리 잡은 다음 프레임) 모아 둔 넘김을 효과와 함께
  void _flushQueuedTurns() {
    _relayoutPending = false;
    if (_queuedTurn == 0) return;
    final q = _queuedTurn;
    _queuedTurn = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (var i = 0; i < q.abs(); i++) {
        q > 0 ? next() : prev();
      }
    });
  }

  Timer? _saveTimer;

  bool get _paged => ns.flow == NovelFlow.paged;
  NovelChapter get _ch => book.chapters[chapter];
  int get chapterCount => book.chapters.length;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final pos = ns.position(book.path);
    chapter = pos.chapter.clamp(0, chapterCount - 1);
    _pendingOffset = pos.offset;
    ns.addListener(_onSettings);
    rs.addListener(_onSettings);
    nts.addListener(_onTranslationSettings);
    nt.addListener(_onTranslation);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _report();
      _pruneTranslationCache();
    });
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _savePosition();
    ns.removeListener(_onSettings);
    rs.removeListener(_onSettings);
    nts.removeListener(_onTranslationSettings);
    nt.removeListener(_onTranslation);
    if (widget.translationQueue == null) nt.dispose();
    _visTimer?.cancel();
    _scroll.dispose();
    _pager?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  late NovelFlow _shownFlow = ns.flow;
  late String _layoutSig = _sig();
  String _sig() =>
      '${ns.flow}|${ns.fontSize}|${ns.lineHeight}|${ns.sidePadding}|${ns.paragraphGap}|'
      '${ns.verticalPadding}|${ns.fitToScreen}';

  void _onSettings() {
    if (!mounted) return;
    _syncLayout();
    setState(() {});
  }

  /// 글자 크기 · 여백 · 넘김 방식이 바뀌면(설정, 또는 폴더블을 접고 펴서 화면별 설정이
  /// 바뀌면) 지금 위치(비율)를 기억했다가 다시 맞춰요. 배경 · 필터만 바뀌면 위치는 그대로.
  void _syncLayout() {
    final sig = _sig();
    if (sig != _layoutSig) {
      _layoutSig = sig;
      _pendingOffset ??= _offsetIn(_shownFlow);
      if (ns.flow != _shownFlow) _pagesKey = '';
      _shownFlow = ns.flow;
    }
  }

  // ---------- 위치 ----------
  /// 이 화 안에서 읽은 비율 (0~1)
  double get offset => _offsetIn(ns.flow);

  double _offsetIn(NovelFlow flow) {
    if (flow == NovelFlow.paged) {
      return _pages.length <= 1 ? 0 : page / (_pages.length - 1);
    }
    if (!_scroll.hasClients) return _pendingOffset ?? 0;
    final max = _scroll.position.maxScrollExtent;
    return max <= 0 ? 0 : (_scroll.offset / max).clamp(0.0, 1.0);
  }

  NovelPosition get position => NovelPosition(chapter, offset);

  void _savePosition() {
    ns.savePosition(book.path, position);
    widget.onProgress?.call(book, position);
  }

  void _report() {
    _scheduleVisible();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), () {
      if (mounted) _savePosition();
    });
  }

  // ---------- 번역 ----------
  String _ntOpened = '';

  void _onTranslation() {
    if (mounted) setState(() {});
  }

  void _onTranslationSettings() {
    if (!mounted) return;
    nt.settingsChanged();
    setState(() {});
  }

  /// 지금 화를 번역 큐에 열기 (켜져 있을 때, 화 · 청크 크기가 바뀌면 다시)
  void _ensureTranslationOpen() {
    if (!nts.enabled) return;
    final key = '${book.path}|$chapter|${nts.maxChunkChars}';
    if (key == _ntOpened) return;
    _ntOpened = key;
    final path = book.path, ch = chapter, c = _ch;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await nt.open(path, ch, c.title, c.paragraphs,
          visible: visibleParagraphs());
      if (mounted) _scheduleVisible();
    });
  }

  /// 오래된 번역 캐시 자동 정리 (지금 책 · 북마크 · 즐겨찾기 책은 보호)
  Future<void> _pruneTranslationCache() async {
    try {
      final keep = <String>{book.path};
      for (final b in LibraryStore.instance.query(favoritesOnly: true)) {
        keep.add(b.path);
      }
      await nt.cache.prune(
          maxAge: Duration(days: nts.cacheMaxDays),
          maxBytes: nts.cacheMaxMb * 1024 * 1024,
          protectedBooks: keep);
    } catch (_) {}
  }

  /// 화면에 그릴 문단 (번역 · 원문 · 병기)과 그 원문 문단 번호
  List<String> _dispParas = const [];
  List<int> _dispSrc = const [];
  int _dispSig = 0;
  String _dispKey = '';

  bool get _translationShown =>
      nts.enabled &&
      nts.display != NovelTranslateDisplay.original &&
      nt.bookPath == book.path &&
      nt.chapter == chapter;

  void _computeDisplay() {
    final on = _translationShown;
    final key =
        '${book.path}|$chapter|$on|${nts.display.name}|${on ? nt.revision : 0}';
    if (key == _dispKey) return;
    _dispKey = key;
    final src = _ch.paragraphs;
    final paras = <String>[], map = <int>[];
    final tr = on ? nt.shownTranslations : const <int, String>{};
    for (final (i, para) in src.indexed) {
      final t = tr[i];
      if (on && nts.display == NovelTranslateDisplay.bilingual) {
        paras.add(para);
        map.add(i);
        if (t != null) {
          paras.add(t);
          map.add(i);
        }
      } else {
        paras.add(t ?? para);
        map.add(i);
      }
    }
    if (!listEquals(paras, _dispParas) || !listEquals(map, _dispSrc)) {
      _dispParas = paras;
      _dispSrc = map;
      _dispSig++;
    }
  }

  int _srcOf(int dispIndex) =>
      dispIndex >= 0 && dispIndex < _dispSrc.length ? _dispSrc[dispIndex] : -1;

  /// 지금 보이는 원문 문단 (펼침이면 좌우 두 쪽)
  Set<int> visibleParagraphs() {
    final out = <int>{};
    if (_paged) {
      if (_pages.isEmpty) return out;
      final idx = <int>[];
      if (_spread) {
        final sp = spreadPages(_unitOf(page), _pages.length, rtl: _rtl);
        for (final i in [sp.left, sp.right]) {
          if (i != null) idx.add(i);
        }
      } else {
        idx.add(page.clamp(0, _pages.length - 1));
      }
      for (final i in idx) {
        for (final seg in _pages[i]) {
          final s = _pagesSrcOf(seg.para);
          if (s >= 0) out.add(s);
        }
      }
    } else {
      final n = _dispSrc.length;
      if (n == 0) return out;
      final c = (offset * (n - 1)).round();
      for (var i = math.max(0, c - 3); i <= math.min(n - 1, c + 3); i++) {
        out.add(_dispSrc[i]);
      }
    }
    return out;
  }

  Timer? _visTimer;
  void _scheduleVisible() {
    _visTimer?.cancel();
    _visTimer = Timer(const Duration(milliseconds: 250), () {
      if (mounted && nts.enabled) nt.visible(visibleParagraphs());
    });
  }

  Future<void> _paragraphMenu(int src) async {
    if (src < 0 || src >= _ch.paragraphs.length) return;
    final tr = nt.shownTranslations[src];
    final pick = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            key: const Key('nt-para-view'),
            leading: const Icon(Icons.compare_arrows_rounded),
            title: const Text('원문 / 번역 보기'),
            onTap: () => Navigator.pop(ctx, 'view'),
          ),
          ListTile(
            key: const Key('nt-para-retranslate'),
            leading: const Icon(Icons.refresh_rounded),
            title: const Text('이 문단 다시 번역'),
            onTap: () => Navigator.pop(ctx, 'para'),
          ),
          ListTile(
            key: const Key('nt-page-retranslate'),
            leading: const Icon(Icons.auto_stories_outlined),
            title: Text(_spread ? '이 펼침(두 쪽) 다시 번역' : '이 쪽 다시 번역'),
            onTap: () => Navigator.pop(ctx, 'page'),
          ),
        ]),
      ),
    );
    if (!mounted || pick == null) return;
    switch (pick) {
      case 'view':
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            key: const Key('nt-para-dialog'),
            content: SingleChildScrollView(
              child: SelectableText(
                  '${_ch.paragraphs[src]}\n\n— 번역 —\n${tr ?? '(아직 번역이 없어요)'}'),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx), child: const Text('닫기')),
            ],
          ),
        );
      case 'para':
        await nt.retranslate(paras: {src});
      case 'page':
        await nt.retranslate(paras: visibleParagraphs());
    }
  }

  /// 번역이 켜져 있으면 문단을 길게 눌러 원문 보기 · 재번역
  Widget _paraGesture(int src, Widget child) => !nts.enabled || src < 0
      ? child
      : GestureDetector(
          key: Key('nt-para-$src'),
          behavior: HitTestBehavior.translucent,
          onLongPress: () => _paragraphMenu(src),
          child: child,
        );

  NovelTranslationActions get _translationActions => NovelTranslationActions(
        onTranslateNow: () {
          _ntOpened = '';
          _ensureTranslationOpen();
          nt.translateNow(visibleParagraphs());
        },
        onRetranslateChapter: () => nt.retranslate(),
        onExport: _exportTranslation,
        onClearBook: () async {
          final n = await nt.cache.clearBook(book.path);
          _reopenTranslation();
          _toast('이 책의 번역 $n개를 지웠어요.');
        },
        onClearAll: () async {
          final n = await nt.cache.clearAll();
          _reopenTranslation();
          _toast('소설 번역 캐시 $n개를 지웠어요.');
        },
      );

  void _reopenTranslation() {
    if (!mounted) return;
    nt.cancel();
    _ntOpened = '';
    _ensureTranslationOpen();
  }

  Future<void> _exportTranslation(bool bilingual) async {
    final r = await buildNovelExport(book,
        bilingual: bilingual,
        model: TranslationSettings.instance.geminiModel,
        cache: nt.cache);
    if (r.translated == 0) {
      _toast('아직 저장된 번역이 없어요.');
      return;
    }
    final safe = book.title.replaceAll(RegExp(r'[^\w가-힣 .-]+'), ' ').trim();
    try {
      final uri = await FilePicker.saveFile(
        fileName:
            '${safe.isEmpty ? 'novel' : safe}-${bilingual ? 'bilingual' : 'ko'}.txt',
        bytes: Uint8List.fromList(utf8.encode(r.text)),
        mimeType: 'text/plain',
      );
      if (uri != null) {
        _toast('번역 ${r.translated}/${r.total}문단을 내보냈어요.');
      }
    } catch (e) {
      _toast('내보내지 못했어요: $e');
    }
  }

  // ---------- 이동 ----------
  Future<void> goChapter(int i, {double offset = 0}) async {
    if (i < 0 || i >= chapterCount) {
      final dir = i < 0 ? -1 : 1;
      if (widget.source?.canLoad(dir) ?? false) {
        await _loadAdjacent(dir);
      } else {
        _toast(i < 0 ? '첫 화예요.' : '마지막 화예요.');
      }
      return;
    }
    _savePosition();
    setState(() {
      chapter = i;
      _pendingOffset = offset;
      _pagesKey = '';
    });
    _report();
  }

  Future<void> _loadAdjacent(int dir) async {
    if (_loading) return;
    _savePosition();
    setState(() => _loading = true);
    NovelBook? next;
    try {
      next = await widget.source!.load(dir);
    } catch (_) {
      next = null;
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (next != null) {
        book = next;
        chapter = 0;
        final saved = ns.position(next.path);
        _pendingOffset =
            saved.chapter == 0 && saved.offset > 0 ? saved.offset : 0;
        _pagesKey = '';
      }
    });
    if (next == null) {
      _toast(dir < 0 ? '이전 화를 찾지 못했어요.' : '다음 화를 찾지 못했어요.');
    } else {
      _report();
    }
  }

  /// 좌우 페이지: 넘김 효과(설정)로 [to]쪽까지. [page]는 바로 목표로 바꿔 두므로
  /// 애니메이션 중에 또 눌러도 한 칸씩 정확히 더 가요.
  void _turnTo(int to, {double? velocity}) {
    final t = _turner;
    if (t == null || _pages.isEmpty) return;
    // 펼침이면 그 쪽이 든 펼침의 첫 쪽으로 (PageView는 펼침 단위)
    final unit = _unitOf(to.clamp(0, _pages.length - 1));
    to = _firstOf(unit);
    if (to == page && !t.busy) return;
    setState(() => page = to);
    t.go(unit, effectFor(context, ns.pageEffect),
        count: _unitCount, velocity: velocity);
    _report();
  }

  // ---------- 펼침 (양쪽 두 면) ----------
  /// 지금 양쪽 펼침으로 보이는지 (2장씩 + 넓은 가로 화면, 마지막 화면 크기 기준)
  bool _spread = false;
  bool get spread => _paged && _spread;
  bool get _rtl => ns.rtl;

  /// PageView 한 칸 = 펼침이면 2쪽, 아니면 1쪽
  int get _unitCount => _spread ? (_pages.length + 1) ~/ 2 : _pages.length;
  int _unitOf(int p) => _spread ? p ~/ 2 : p;
  int _firstOf(int unit) => _spread ? unit * 2 : unit;

  /// 한 번에 넘길 쪽 수 (설정: 1장 / 2장)
  int get _step => ns.twoPageTurn ? 2 : 1;

  /// 손가락으로 밀어 넘긴 경우: PageView는 한 쪽만 움직이므로, 2장씩 넘기기면
  /// 손을 뗀 그 순간 목표를 한 쪽 더 뒤로 바꿔서, 멈췄다 다시 가지 않고
  /// 손가락 속도 그대로 두 쪽을 한 번에 이어 넘어가요.
  int? _dragFrom;
  void _twoPageDrag(ScrollNotification n) {
    if (n is ScrollStartNotification && n.dragDetails != null) {
      _dragFrom = page;
    }
  }

  /// PageTurner가 알려 주는 '손 뗀 순간' (쪽 위치 · 속도 px/s)
  void _onRelease(double pos, double velocity) {
    final from = _dragFrom;
    _dragFrom = null;
    final pager = _pager;
    if (from == null || _spread || !ns.twoPageTurn || !mounted) return;
    if (pager == null || !pager.hasClients) return;
    final tol = pager.position.physics.toleranceFor(pager.position).velocity;
    final landed = predictLanding(pos, velocity, tolerance: tol);
    final dir = landed - from;
    if (dir.abs() != 1) return; // 제자리로 돌아가는 경우
    _turnTo(landed + dir, velocity: velocity);
  }

  void next() {
    if (_queueIfRelayout(1)) return;
    if (_paged && _spread) {
      // 펼침: 한 번에 한 펼침(2쪽). 마지막 펼침(1장만 남은 경우 포함)에서 한 번 더 = 다음 화
      final unit = _unitOf(page);
      if (unit < _unitCount - 1) {
        _turnTo(_firstOf(unit + 1));
      } else {
        goChapter(chapter + 1);
      }
      return;
    }
    if (_paged) {
      // 2장씩: 남은 쪽이 1장뿐이면 마지막 쪽에서 멈추고, 그다음 넘김에 다음 화로
      if (page < _pages.length - 1) {
        _turnTo(page + _step);
      } else {
        goChapter(chapter + 1);
      }
    } else {
      _screen(1);
    }
  }

  void prev() {
    if (_queueIfRelayout(-1)) return;
    if (_paged && _spread) {
      final unit = _unitOf(page);
      if (unit > 0) {
        _turnTo(_firstOf(unit - 1));
      } else if (chapter > 0) {
        goChapter(chapter - 1, offset: 1); // 앞 화의 마지막 펼침
      } else {
        goChapter(-1);
      }
      return;
    }
    if (_paged) {
      if (page > 0) {
        _turnTo(page - _step); // 첫 쪽보다 앞으로는 안 가요 (_turnTo가 범위 안으로)
      } else if (chapter > 0) {
        goChapter(chapter - 1, offset: 1);
      } else {
        goChapter(-1);
      }
    } else {
      _screen(-1);
    }
  }

  /// 한 화면 아래/위 (스크롤 모드). 끝에서 한 번 더 내리면 다음 화.
  void _screen(int dir) {
    if (_paged) return dir > 0 ? next() : prev();
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    if (dir > 0 && pos.pixels >= pos.maxScrollExtent - 1) {
      goChapter(chapter + 1);
      return;
    }
    if (dir < 0 && pos.pixels <= 0) {
      if (chapter > 0) {
        goChapter(chapter - 1, offset: 1);
      } else {
        goChapter(-1);
      }
      return;
    }
    // 다음: 아래쪽에 반쯤 걸린 줄이 새 화면 첫 줄로 (줄을 건너뛰거나 반 줄 걸치지 않게).
    // 이전: 한 화면 위로 간 뒤 멈추면 가까운 줄 경계로 맞춰요.
    final lineStep = dir > 0 ? _lineStepTarget() : null;
    final lh = ns.fontSize * ns.lineHeight;
    final to = lineStep ??
        pos.pixels +
            (pos.viewportDimension - lh).clamp(lh, double.infinity) * dir;
    _scroll.animateTo(to.clamp(0.0, pos.maxScrollExtent),
        duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
  }

  void _nudge(int dir) {
    if (_paged) return dir > 0 ? next() : prev();
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    _scroll.jumpTo((pos.pixels + 60.0 * dir).clamp(0.0, pos.maxScrollExtent));
  }

  void _edge(bool end) {
    if (_paged) {
      _turnTo(end ? _pages.length - 1 : 0);
    } else if (_scroll.hasClients) {
      _scroll.jumpTo(end ? _scroll.position.maxScrollExtent : 0);
    }
  }

  void _toggleMenu() => setState(() => _ui = !_ui);

  void _toast(String msg) {
    final m = ScaffoldMessenger.maybeOf(context);
    m?.hideCurrentSnackBar();
    m?.showSnackBar(
        SnackBar(content: Text(msg), duration: const Duration(seconds: 2)));
  }

  void _bumpFont(double d) => ns.update((s) => s.fontSize += d);

  void _cycleTheme() => ns.update((s) => s.theme =
      NovelTheme.values[(s.theme.index + 1) % NovelTheme.values.length]);

  /// E: 넘김 효과 차례로 바꾸기 (좌우 페이지 모드에서 보여요)
  void _cycleEffect() {
    final next = PageTurnEffect
        .values[(ns.pageEffect.index + 1) % PageTurnEffect.values.length];
    ns.update((s) => s.pageEffect = next);
    _toast('넘김 효과: ${next.label}');
  }

  /// W: 1장 ↔ 2장씩 넘기기
  void _togglePagesPerTurn() {
    ns.update((s) => s.pagesPerTurn = s.twoPageTurn ? 1 : 2);
    _toast(ns.twoPageTurn ? '2장씩 넘겨요.' : '1장씩 넘겨요.');
  }

  void _toggleFlow() => ns.update((s) =>
      s.flow = s.flow == NovelFlow.paged ? NovelFlow.scroll : NovelFlow.paged);

  void _toggleBookmark() {
    final f = widget.onToggleBookmark;
    if (f == null) return;
    f(book);
    setState(() {});
    _toast(
        widget.isBookmarked?.call(book) ?? false ? '북마크에 넣었어요.' : '북마크에서 뺐어요.');
  }

  // ---------- 터치 · 마우스 ----------
  void _onTapUp(TapUpDetails d, Size size) {
    if (!rs.tapZones) return _toggleMenu();
    final zone = tapZoneAt(
        d.localPosition.dx / size.width, d.localPosition.dy / size.height);
    // 오→왼 책은 왼쪽 칸이 다음 (설정 > 터치존 '오→왼에서 좌우 바꾸기'를 따름)
    switch (tapActionFor(rs.tapZoneActions, zone,
        rtl: _rtl && _paged, swapForRtl: rs.swapZonesForRtl)) {
      case TapAction.none:
        return;
      case TapAction.nextPage:
        next();
      case TapAction.prevPage:
        prev();
      case TapAction.screenDown:
        _screen(1);
      case TapAction.screenUp:
        _screen(-1);
      case TapAction.toggleMenu:
        _toggleMenu();
    }
  }

  /// 마지막으로 쪽을 넘긴 휠 이벤트 시각 (이벤트 자체 시각이라 기기 · 테스트 모두 정확)
  Duration? _lastWheel;

  void _onPointerSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent || e.scrollDelta.dy == 0) return;
    final dy = e.scrollDelta.dy;
    if (HardwareKeyboard.instance.isControlPressed) {
      _bumpFont(dy < 0 ? 1 : -1);
      return;
    }
    if (_paged && rs.wheelTurnsPages) {
      final now = e.timeStamp;
      final last = _lastWheel;
      if (last != null &&
          now >= last &&
          now - last < const Duration(milliseconds: 140)) {
        return;
      }
      _lastWheel = now;
      dy > 0 ? next() : prev();
    }
  }

  void _onPointerDown(PointerDownEvent e) {
    if (e.kind != PointerDeviceKind.mouse) return;
    if (e.buttons & kBackMouseButton != 0) {
      prev();
    } else if (e.buttons & kForwardMouseButton != 0) {
      next();
    } else if (e.buttons & kSecondaryMouseButton != 0) {
      _toggleMenu();
    }
  }

  // ---------- 화면 ----------
  TextStyle get _titleStyle => ns.textStyle().copyWith(
      fontSize: ns.fontSize * 1.3, fontWeight: FontWeight.bold, height: 1.4);

  /// 본문 · 제목 한 덩어리. 쪽을 나눌 때(paginate)와 똑같이 고정 줄 높이 · 언어 · 배율로 그려
  /// 줄 바꿈 위치와 줄 높이가 어긋나지 않게 해요 (어긋나면 아래 줄이 반쯤 잘려요).
  Widget _text(String text, {bool title = false}) {
    final style = title ? _titleStyle : ns.textStyle();
    return Text(
      text,
      style: style,
      strutStyle: NovelSettings.strutFor(style),
      locale: Localizations.maybeLocaleOf(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
  }

  /// 스크롤 보기 영역 (상태바와 내비게이션 바 사이)
  final _scrollViewport = GlobalKey();

  /// 멈춰 있을 때 아래쪽 반쯤 걸린 줄을 가리는 높이 (스크롤 중엔 null)
  double? _scrollClip;

  /// 스크롤 보기에서 그려진 본문 · 제목 줄들의 [위, 아래] (내용 좌표).
  /// 줄 높이는 고정(strut)이라 문단 위치 + k × 줄 높이로 정확히 나와요.
  List<(double, double)> scrollLines() {
    final box =
        _scrollViewport.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !_scroll.hasClients) return const [];
    final off = _scroll.offset;
    final body = ns.fontSize, title = ns.fontSize * 1.3;
    final out = <(double, double)>[];
    void visit(RenderObject o) {
      if (o is RenderParagraph) {
        final st = o.text is TextSpan ? (o.text as TextSpan).style : null;
        final fs = st?.fontSize, hh = st?.height;
        if (o.hasSize &&
            fs != null &&
            hh != null &&
            (fs == body || fs == title)) {
          // 줄 높이는 고정이니 (대략 줄 수로 나눠) 실제 그려진 높이에서 정확히 구해요
          final n = math.max(
              1, (o.size.height / (o.textScaler.scale(fs) * hh)).round());
          final lh = o.size.height / n;
          final top = o.localToGlobal(Offset.zero, ancestor: box).dy + off;
          for (var k = 0; k < n; k++) {
            out.add((top + k * lh, top + (k + 1) * lh));
          }
        }
        return;
      }
      o.visitChildren(visit);
    }

    box.visitChildren(visit);
    out.sort((a, b) => a.$1.compareTo(b.$1));
    return out;
  }

  /// 스크롤이 멈추면: 위쪽에 반쯤 걸린 줄이 있으면 가까운 줄 경계로 살짝 맞추고,
  /// 아래쪽에 반쯤 걸린 줄은 가려서 온전한 줄만 보이게 해요.
  void _settleScroll() {
    if (!mounted || !_scroll.hasClients) return;
    final pos = _scroll.position;
    final lines = scrollLines();
    final off = pos.pixels;
    for (final (a, b) in lines) {
      if (a < off - 0.5 && b > off + 0.5) {
        final to = (off - a <= b - off ? a : b)
            .clamp(pos.minScrollExtent, pos.maxScrollExtent);
        if ((to - off).abs() > 0.5) {
          _scroll.animateTo(to,
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOutCubic);
          return; // 맞춘 뒤 다시 멈추면 아래쪽을 가려요
        }
        break;
      }
    }
    final bottom = off + pos.viewportDimension;
    double? clip;
    for (final (a, b) in lines) {
      if (a < bottom - 0.5 && b > bottom + 0.5) {
        clip = a - off;
        break;
      }
    }
    if (clip != _scrollClip) setState(() => _scrollClip = clip);
  }

  /// 한 화면 넘길 목표: 아래쪽에 반쯤 걸린(또는 바로 다음) 줄이 새 화면 첫 줄이 되게
  double? _lineStepTarget() {
    if (!_scroll.hasClients) return null;
    final off = _scroll.offset;
    final bottom = off + _scroll.position.viewportDimension;
    for (final (a, b) in scrollLines()) {
      if (b > bottom + 0.5 && a > off + 1) return a;
    }
    return null;
  }

  Widget _scrollView() {
    final style = ns.textStyle();
    final gap = ns.fontSize * ns.paragraphGap;
    final paras = _dispParas;
    final hasNext =
        chapter < chapterCount - 1 || (widget.source?.canLoad(1) ?? false);
    if (_pendingOffset != null) {
      final target = _pendingOffset!;
      _pendingOffset = null;
      // 새 화는 새 스크롤로 (예전 위치가 남지 않게)
      final old = _scroll;
      _scroll = ScrollController();
      _scrollClip = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        old.dispose();
        _jumpScrollTo(target, 0);
      });
    }
    final safe = _safe;
    final list = NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n is ScrollStartNotification && _scrollClip != null) {
          setState(() => _scrollClip = null); // 움직이는 동안은 가리지 않음
        }
        if (n is ScrollEndNotification) {
          _report();
          WidgetsBinding.instance.addPostFrameCallback((_) => _settleScroll());
        }
        return false;
      },
      child: ListView.builder(
        key: ValueKey('scroll-${book.path}-$chapter'),
        controller: _scroll,
        // 보기 영역이 이미 상태바 · 내비게이션 바 사이라 여기선 위아래 여백만
        padding: EdgeInsets.fromLTRB(ns.sidePadding + safe.left,
            ns.verticalPadding, ns.sidePadding + safe.right, 48),
        itemCount: paras.length + 2,
        itemBuilder: (_, i) {
          if (i == 0) {
            return Padding(
              padding: EdgeInsets.only(bottom: ns.fontSize * 1.2),
              child: _text(_ch.title, title: true),
            );
          }
          if (i == paras.length + 1) {
            return Padding(
              padding: const EdgeInsets.only(top: 32),
              child: Center(
                child: hasNext
                    ? FilledButton.tonalIcon(
                        key: const Key('novel-next-chapter'),
                        onPressed: () => goChapter(chapter + 1),
                        icon: const Icon(Icons.skip_next_rounded),
                        label: const Text('다음 화'),
                      )
                    : Text('— 끝 —',
                        style: style.copyWith(
                            fontSize: ns.fontSize * 0.9,
                            color: ns.theme.text.withValues(alpha: 0.5))),
              ),
            );
          }
          return Padding(
            padding: EdgeInsets.only(top: i == 1 ? 0 : gap),
            child: _paraGesture(_srcOf(i - 1), _text(paras[i - 1])),
          );
        },
      ),
    );
    // 본문은 상태바와 내비게이션 바(독) 사이에서만 보여요 (바 밑으로 반쯤 걸린 줄이 비치지 않게)
    return Padding(
      padding: EdgeInsets.only(top: safe.top, bottom: safe.bottom),
      child: ClipRect(
        key: const Key('novel-scroll-viewport'),
        clipper: _scrollClip == null ? null : _TopClipper(_scrollClip!),
        child: SizedBox.expand(key: _scrollViewport, child: list),
      ),
    );
  }

  /// 긴 화는 목록이 천천히 만들어지므로, 끝 쪽이면 몇 번 나눠 맞춰요
  void _jumpScrollTo(double frac, int tries) {
    if (!mounted || !_scroll.hasClients) return;
    final max = _scroll.position.maxScrollExtent;
    _scroll.jumpTo((max * frac).clamp(0.0, max));
    // 처음 연 화면도 줄 경계에 맞추고 아래 반쪽 줄을 가려요
    WidgetsBinding.instance.addPostFrameCallback((_) => _settleScroll());
    if (frac > 0 && tries < 4) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        if (_scroll.position.maxScrollExtent != max) {
          _jumpScrollTo(frac, tries + 1);
        }
      });
    }
  }

  /// 시스템이 가린 곳 (상태바 · 내비게이션 바 · 독 · 노치). 메뉴를 띄워도 그대로라
  /// 쪽 나눔이 흔들리지 않아요. 자동 맞춤을 끄면 0.
  EdgeInsets get _safe {
    if (!ns.fitToScreen) return EdgeInsets.zero;
    final v = MediaQuery.viewPaddingOf(context);
    final p = MediaQuery.paddingOf(context);
    return EdgeInsets.fromLTRB(math.max(v.left, p.left), math.max(v.top, p.top),
        math.max(v.right, p.right), math.max(v.bottom, p.bottom));
  }

  /// 지금 쪽 글 상자의 여백 (_pagedView에서 화면 크기에 맞춰 계산)
  ({
    double top,
    double bottom,
    double left,
    double right,
    double numberBottom
  }) _ins = (top: 24, bottom: 46, left: 20, right: 20, numberBottom: 8);

  /// 한 쪽(쪽 번호 [i])의 글. [padding] 안에 그려요.
  Widget _pageText(int i, EdgeInsets padding) {
    final gap = ns.fontSize * ns.paragraphGap;
    return Padding(
      padding: padding,
      // 글 상자 안만 잘라요 (여백 · 쪽 번호 자리에 글이 비치지 않게)
      child: ClipRect(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (k, seg) in _pages[i].indexed)
              if (seg.isTitle)
                Padding(
                  padding: EdgeInsets.only(bottom: ns.fontSize * 1.2),
                  child: _text(seg.text, title: true),
                )
              else
                Padding(
                  padding:
                      EdgeInsets.only(top: k == 0 || seg.continued ? 0 : gap),
                  child: _paraGesture(_pagesSrcOf(seg.para), _text(seg.text)),
                ),
          ],
        ),
      ),
    );
  }

  /// 폴더블 가운데 세로 접힘선 · 힌지 너비 (없으면 null)
  double? _hinge;

  /// 펼침의 안쪽(제본선 쪽) 여백. 힌지에 물리적 틈이 있으면 그만큼 더 벌려
  /// 글자가 접힘선에 걸리지 않게 해요.
  double get _gutter => math.max(28.0, ns.sidePadding) + (_hinge ?? 0);

  /// 펼침 [unit]의 화면 왼쪽/오른쪽 면 (종이 · 제본선 그림자 · 글)
  Widget _spreadHalf(int unit, bool left) {
    final pages = spreadPages(unit, _pages.length, rtl: _rtl);
    final i = left ? pages.left : pages.right;
    // 두 면의 글 폭이 같게 바깥 여백은 큰 쪽(노치 등)에 맞춰요
    final outer = math.max(_ins.left, _ins.right);
    final pad = EdgeInsets.fromLTRB(left ? outer : _gutter / 2, _ins.top,
        left ? _gutter / 2 : outer, _ins.bottom);
    return SpreadPaper(
      key: ValueKey('spread-$unit-${left ? 'L' : 'R'}'),
      left: left,
      paper: ns.theme.background,
      child: i == null ? null : _pageText(i, pad),
    );
  }

  Widget _spreadView(int unit) => Row(children: [
        Expanded(child: _spreadHalf(unit, true)),
        Expanded(child: _spreadHalf(unit, false)),
      ]);

  /// 쪽 번호 표시: 한 쪽 '3 / 20', 펼침 '3-4 / 20'
  String get pageLabel {
    final n = _pages.length;
    if (!_spread) return '${page + 1} / $n';
    final a = _firstOf(_unitOf(page));
    return a + 1 < n ? '${a + 1}-${a + 2} / $n' : '${a + 1} / $n';
  }

  Widget _pagedView(BoxConstraints c) {
    _ins = novelPageInsets(
        safe: _safe,
        fit: ns.fitToScreen,
        vertical: ns.verticalPadding,
        side: ns.sidePadding);
    _hinge = verticalHingeWidth(
        MediaQuery.displayFeaturesOf(context), MediaQuery.sizeOf(context));
    _spread = useNovelSpread(
        flow: ns.flow,
        twoPage: ns.twoPageTurn,
        width: c.maxWidth,
        height: c.maxHeight,
        verticalHinge: _hinge != null);
    // 펼침이면 한 면의 글 폭 = 화면 반 − 바깥 여백 − 제본선 쪽 여백 반
    final w = _spread
        ? c.maxWidth / 2 - math.max(_ins.left, _ins.right) - _gutter / 2
        : c.maxWidth - _ins.left - _ins.right;
    final scaler = MediaQuery.textScalerOf(context);
    // 실제로 글이 들어갈 높이 = 화면 − (상태바 + 위 여백) − (내비게이션 바 + 아래 여백 + 쪽 번호)
    //                          − 반올림 · 글꼴 여유
    final reserve = novelFitReserve(
        fit: ns.fitToScreen,
        lineHeightPx: scaler.scale(ns.fontSize) * ns.lineHeight);
    final h = c.maxHeight - _ins.top - _ins.bottom - reserve;
    // 글자 · 줄 간격 · 여백 · 화면 크기(회전) · 시스템 바가 바뀌면 키가 바뀌어 다시 나눠요
    final layoutKey =
        '${book.path}|$chapter|${w.toStringAsFixed(1)}|${_hinge ?? '-'}|'
        '${h.toStringAsFixed(1)}|$_spread|${ns.fontSize}|${ns.lineHeight}|'
        '${ns.paragraphGap}|${scaler.scale(10)}';
    final key = '$layoutKey|t$_dispSig';
    if (key != _pagesKey) {
      // 번역이 새로 들어와 글만 바뀌었으면: 지금 쪽 첫 문단(원문 번호)이 든 쪽으로
      int? anchor;
      if (_pendingOffset == null &&
          _pagesKey.isNotEmpty &&
          layoutKey == _pagesLayoutKey &&
          _pages.isNotEmpty) {
        for (final seg in _pages[page.clamp(0, _pages.length - 1)]) {
          final s = _pagesSrcOf(seg.para);
          if (s >= 0) {
            anchor = s;
            break;
          }
        }
      }
      final keep = _pendingOffset ?? (_pages.isEmpty ? 0.0 : offset);
      _pendingOffset = null;
      _pagesKey = key;
      _pagesLayoutKey = layoutKey;
      _pagesSrc = _dispSrc;
      _pages = paginate(
        _dispParas,
        style: ns.textStyle(),
        width: w,
        height: h,
        paragraphGap: ns.paragraphGap,
        title: _ch.title,
        titleStyle: _titleStyle,
        titleGap: ns.fontSize * 1.2, // 화면의 제목 아래 여백과 똑같이
        textScaler: scaler,
        strutStyle: NovelSettings.strutFor(ns.textStyle()),
        titleStrut: NovelSettings.strutFor(_titleStyle),
        locale: Localizations.maybeLocaleOf(context),
      );
      var p = _pages.length <= 1 ? 0 : (keep * (_pages.length - 1)).round();
      if (anchor != null) {
        final a = anchor;
        final at = _pages
            .indexWhere((pg) => pg.any((seg) => _pagesSrcOf(seg.para) >= a));
        if (at >= 0) p = at;
      }
      page = _firstOf(_unitOf(p)); // 펼침이면 그 쪽이 든 펼침의 첫 쪽
      _pager?.dispose();
      _pager = PageController(initialPage: _unitOf(page));
      _turner = PageTurner(_pager!)..onRelease = _onRelease;
    }
    // 크기가 바뀌는 사이 들어온 넘김은 새 쪽 나눔이 자리 잡은 뒤 효과와 함께
    if (_relayoutPending) _flushQueuedTurns();
    final effect = ns.pageEffect;
    // 펼침 + 책장 넘기기: 가운데 제본선을 축으로 한 장만 넘어가는 장면을 깔고,
    // PageView는 투명하게 두어 손가락 · 애니메이션 위치만 줘요.
    final bookScene = _spread && effect == PageTurnEffect.flip;
    return Stack(children: [
      if (bookScene)
        Positioned.fill(
          child: BookFlipScene(
            key: ValueKey('book-$_pagesKey'),
            pager: _pager!,
            unitCount: _unitCount,
            rtl: _rtl,
            half: (u, left) => _spreadHalf(u, left),
          ),
        ),
      NotificationListener<ScrollNotification>(
        onNotification: (n) {
          _turner?.handleScroll(n);
          _twoPageDrag(n);
          return false;
        },
        child: PageView.builder(
          key: ValueKey(_pagesKey),
          controller: _pager,
          // 오→왼 책: 다음 쪽이 왼쪽에서 와요 (밀기 방향도 책과 같게)
          reverse: _rtl,
          // 손을 떼면 손가락 속도를 이어 받아 효과에 맞춘 스프링으로 안착
          physics: PageTurnPhysics(effect),
          // 쪽 맞춤은 PageTurnPhysics가 직접 (PageView 기본 물리로 덮어쓰지 않게)
          pageSnapping: false,
          itemCount: _unitCount,
          onPageChanged: (i) {
            // 버튼 · 키 · 탭으로 넘기는 중이면 중간 쪽은 무시 (page는 이미 목표)
            if (_turner?.busy ?? false) return;
            setState(() => page = _firstOf(i));
            _report();
          },
          itemBuilder: (_, i) {
            if (bookScene) return const SizedBox.expand();
            return PageTurnTransition(
              pager: _pager!,
              index: i,
              effect: effect,
              reverse: _rtl,
              paper: ns.theme.background,
              child: _spread
                  ? _spreadView(i)
                  : _pageText(
                      i,
                      EdgeInsets.fromLTRB(
                          _ins.left, _ins.top, _ins.right, _ins.bottom)),
            );
          },
        ),
      ),
      Positioned(
        left: 0,
        right: 0,
        bottom: _ins.numberBottom, // 내비게이션 바 위
        child: IgnorePointer(
          child: Text(
            pageLabel,
            key: const Key('novel-page-number'),
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 12, color: ns.theme.text.withValues(alpha: 0.5)),
          ),
        ),
      ),
    ]);
  }

  PreferredSizeWidget _appBar() {
    final marked = widget.isBookmarked?.call(book) ?? false;
    return AppBar(
      backgroundColor: ns.theme.background.withValues(alpha: 0.96),
      foregroundColor: ns.theme.text,
      // 소설 번역: 1줄 상태 배지 (모드 · 대기 / 진행 / 429 대기 / 일시정지 + 제어)
      bottom: nts.enabled
          ? PreferredSize(
              preferredSize: const Size.fromHeight(30),
              child: NovelTranslationBadge(queue: nt, color: ns.theme.text),
            )
          : null,
      leading: IconButton(
        key: const Key('novel-close'),
        tooltip: widget.closeLabel,
        icon: const Icon(Icons.arrow_circle_left_outlined),
        onPressed: () => Navigator.of(context).maybePop(),
      ),
      titleSpacing: 0,
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(book.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16)),
          Text(_ch.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontSize: 12, color: ns.theme.text.withValues(alpha: 0.7))),
        ],
      ),
      actions: [
        if (chapterCount > 1)
          IconButton(
            key: const Key('novel-toc'),
            tooltip: '목차',
            icon: const Icon(Icons.format_list_bulleted_rounded),
            onPressed: showToc,
          ),
        if (widget.onToggleBookmark != null)
          IconButton(
            key: const Key('novel-bookmark'),
            tooltip: marked ? '북마크 빼기' : '북마크',
            icon: Icon(marked
                ? Icons.bookmark_rounded
                : Icons.bookmark_border_rounded),
            onPressed: _toggleBookmark,
          ),
        IconButton(
          key: const Key('novel-settings'),
          tooltip: '보기 설정',
          icon: const Icon(Icons.text_fields_rounded),
          onPressed: showSettings,
        ),
      ],
    );
  }

  Widget _bottomBar() {
    final canPrev = chapter > 0 || (widget.source?.canLoad(-1) ?? false);
    final canNext =
        chapter < chapterCount - 1 || (widget.source?.canLoad(1) ?? false);
    final fg = ns.theme.text;
    return Material(
      color: ns.theme.background.withValues(alpha: 0.96),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(children: [
            IconButton(
              key: const Key('novel-prev-chapter'),
              tooltip: '이전 화',
              color: fg,
              onPressed: canPrev ? () => goChapter(chapter - 1) : null,
              icon: const Icon(Icons.skip_previous_rounded),
            ),
            Expanded(
              child: Text(
                chapterCount > 1
                    ? '${chapter + 1} / $chapterCount 화'
                    : (widget.source != null ? '웹소설 리더' : ''),
                key: const Key('novel-chapter-position'),
                textAlign: TextAlign.center,
                style: TextStyle(color: fg),
              ),
            ),
            if (widget.source != null)
              TextButton.icon(
                key: const Key('novel-back-to-web'),
                onPressed: () => Navigator.of(context).maybePop(),
                icon: Icon(Icons.public_rounded, color: fg, size: 18),
                label: Text(widget.closeLabel, style: TextStyle(color: fg)),
              ),
            IconButton(
              key: const Key('novel-next-chapter-bar'),
              tooltip: '다음 화',
              color: fg,
              onPressed: canNext ? () => goChapter(chapter + 1) : null,
              icon: const Icon(Icons.skip_next_rounded),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> showToc() async {
    final picked = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SizedBox(
        height: MediaQuery.sizeOf(ctx).height * 0.7,
        child: ListView.builder(
          itemCount: chapterCount,
          // 지금 읽는 화가 보이게 조금 내려서 시작
          controller: ScrollController(
              initialScrollOffset: (chapter - 3).clamp(0, chapterCount) * 48.0),
          itemExtent: 48,
          itemBuilder: (_, i) => ListTile(
            dense: true,
            selected: i == chapter,
            title: Text(book.chapters[i].title,
                maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: i == chapter ? const Icon(Icons.chevron_left) : null,
            onTap: () => Navigator.pop(ctx, i),
          ),
        ),
      ),
    );
    if (picked != null && picked != chapter) goChapter(picked);
  }

  Future<void> showSettings() => showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (ctx) => NovelSettingsSheet(
            footer: NovelTranslationSection(
                queue: nt, actions: _translationActions)),
      );

  @override
  Widget build(BuildContext context) {
    // 폴더블: 지금 화면(전면 · 펼친)의 보기 설정으로. 접고 펴서 넘김 방식 · 2장 넘기기 ·
    // 효과가 바뀌면 읽던 위치를 지키며 다시 나눠요 (화면 높이 자동 맞춤은 새 크기로 그대로)
    ScreenProfiles.instance.observe(
        MediaQuery.sizeOf(context), MediaQuery.displayFeaturesOf(context));
    _syncLayout();
    _ensureTranslationOpen();
    _computeDisplay();
    return VolumeKeyHandler(
      // 볼륨 키 (설정 > 조작 · 입력): 쪽 · 화 넘기기, '기기 음량'이면 그대로 음량
      actions: {
        VolumeKeyAction.nextPage: next,
        VolumeKeyAction.prevPage: prev,
        VolumeKeyAction.nextChapter: () => goChapter(chapter + 1),
        VolumeKeyAction.prevChapter: () => goChapter(chapter - 1),
      },
      child: KeepScreenOn(
        child: CallbackShortcuts(
          bindings: {
            // ←/→: 화면에서 그쪽 방향 (오→왼 책이면 ←가 다음)
            const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                _rtl && _paged ? prev() : next(),
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                _rtl && _paged ? next() : prev(),
            const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                _nudge(1),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () => _nudge(-1),
            const SingleActivator(LogicalKeyboardKey.pageDown): () =>
                _screen(1),
            const SingleActivator(LogicalKeyboardKey.space): () => _screen(1),
            const SingleActivator(LogicalKeyboardKey.pageUp): () => _screen(-1),
            const SingleActivator(LogicalKeyboardKey.space, shift: true): () =>
                _screen(-1),
            const SingleActivator(LogicalKeyboardKey.home): () => _edge(false),
            const SingleActivator(LogicalKeyboardKey.end): () => _edge(true),
            const SingleActivator(LogicalKeyboardKey.bracketLeft): () =>
                goChapter(chapter - 1),
            const SingleActivator(LogicalKeyboardKey.bracketRight): () =>
                goChapter(chapter + 1),
            const SingleActivator(LogicalKeyboardKey.keyP): () =>
                goChapter(chapter - 1),
            const SingleActivator(LogicalKeyboardKey.keyN): () =>
                goChapter(chapter + 1),
            const SingleActivator(LogicalKeyboardKey.equal): () => _bumpFont(1),
            const SingleActivator(LogicalKeyboardKey.add): () => _bumpFont(1),
            const SingleActivator(LogicalKeyboardKey.minus): () =>
                _bumpFont(-1),
            const SingleActivator(LogicalKeyboardKey.keyC): showToc,
            const SingleActivator(LogicalKeyboardKey.keyB): _toggleBookmark,
            const SingleActivator(LogicalKeyboardKey.keyV): _toggleFlow,
            const SingleActivator(LogicalKeyboardKey.keyT): _cycleTheme,
            const SingleActivator(LogicalKeyboardKey.keyE): _cycleEffect,
            const SingleActivator(LogicalKeyboardKey.keyW): _togglePagesPerTurn,
            const SingleActivator(LogicalKeyboardKey.keyM): _toggleMenu,
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.of(context).maybePop(),
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
              backgroundColor: ns.theme.background,
              extendBodyBehindAppBar: true,
              // 아래 메뉴가 떠도 본문 높이는 그대로 (쪽 나눔이 다시 계산돼 흔들리지 않게)
              extendBody: true,
              appBar: _ui ? _appBar() : null,
              bottomNavigationBar: _ui ? _bottomBar() : null,
              body: LayoutBuilder(builder: (_, c) {
                final content = _paged ? _pagedView(c) : _scrollView();
                return Stack(children: [
                  Positioned.fill(
                    child: Listener(
                      onPointerSignal: _onPointerSignal,
                      onPointerDown: _onPointerDown,
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTapUp: (d) => _onTapUp(d, c.biggest),
                        child: SelectionContainer.disabled(child: content),
                      ),
                    ),
                  ),
                  const Positioned.fill(child: NightFilterOverlay()),
                  if (_loading)
                    const Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: LinearProgressIndicator(),
                    ),
                ]);
              }),
            ),
          ),
        ),
      ),
    );
  }
}

/// 글자 크기 · 줄 간격 · 여백 · 배경 · 넘김 방식
class NovelSettingsSheet extends StatelessWidget {
  /// 설정 화면 안에 바로 넣을 때 (스크롤 없이 세로로 펼쳐 보여요)
  final bool embedded;

  /// 맨 아래에 붙일 묶음 (뷰어: 번역 동작 포함). 없으면 번역 설정만
  final Widget? footer;
  const NovelSettingsSheet({super.key, this.embedded = false, this.footer});

  @override
  Widget build(BuildContext context) {
    final ns = NovelSettings.instance;
    return ListenableBuilder(
      listenable: ns,
      builder: (context, _) {
        final children = <Widget>[
          _slider('글자 크기', '${ns.fontSize.round()}', ns.fontSize, 14, 32, 18,
              (v) => ns.update((s) => s.fontSize = v.roundToDouble()),
              key: 'novel-font-size'),
          _slider('줄 간격', ns.lineHeight.toStringAsFixed(1), ns.lineHeight, 1.2,
              2.4, 12, (v) => ns.update((s) => s.lineHeight = v)),
          _slider('좌우 여백', '${ns.sidePadding.round()}', ns.sidePadding, 8, 64,
              14, (v) => ns.update((s) => s.sidePadding = v.roundToDouble())),
          _slider('문단 간격', ns.paragraphGap.toStringAsFixed(1), ns.paragraphGap,
              0, 1.5, 15, (v) => ns.update((s) => s.paragraphGap = v)),
          _slider(
              '위아래 여백',
              '${ns.verticalPadding.round()}',
              ns.verticalPadding,
              8,
              64,
              14,
              (v) => ns.update((s) => s.verticalPadding = v.roundToDouble()),
              key: 'novel-vertical-padding'),
          SwitchListTile(
            key: const Key('novel-fit-to-screen'),
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.fit_screen_outlined),
            title: const Text('화면 높이 자동 맞춤 (잘림 방지)'),
            subtitle: Text(ns.fitToScreen
                ? '상태바 · 내비게이션 바 · 독을 비켜 쪽을 나누고, 마지막 줄에 여유를 둬요. '
                    '글자 · 여백 · 화면 방향이 바뀌면 다시 맞춰요'
                : '화면 끝까지 글을 채워요 (시스템 바가 글을 가릴 수 있어요)'),
            value: ns.fitToScreen,
            onChanged: (v) => ns.update((s) => s.fitToScreen = v),
          ),
          const SizedBox(height: 8),
          const Text('배경'),
          const SizedBox(height: 6),
          Row(children: [
            for (final t in NovelTheme.values)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: InkWell(
                    key: Key('novel-theme-${t.name}'),
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => ns.update((s) => s.theme = t),
                    child: Container(
                      height: 44,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: t.background,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          width: ns.theme == t ? 2.5 : 1,
                          color: ns.theme == t
                              ? Theme.of(context).colorScheme.primary
                              : Colors.grey,
                        ),
                      ),
                      child: Text(t.label, style: TextStyle(color: t.text)),
                    ),
                  ),
                ),
              ),
          ]),
          const SizedBox(height: 16),
          SegmentedButton<NovelFlow>(
            segments: [
              for (final f in NovelFlow.values)
                ButtonSegment(
                  value: f,
                  label: Text(f.label),
                  icon: Icon(f == NovelFlow.scroll
                      ? Icons.swap_vert_rounded
                      : Icons.swap_horiz_rounded),
                ),
            ],
            selected: {ns.flow},
            onSelectionChanged: (v) => ns.update((s) => s.flow = v.first),
          ),
          const SizedBox(height: 12),
          if (ScreenProfiles.instance.perScreen)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                const Icon(Icons.devices_fold, size: 18),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${ScreenProfiles.instance.active.label}에만 적용돼요 '
                    '(넘김 방식 · 1장/2장 · 넘김 효과)',
                    key: const Key('novel-profile-label'),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ]),
            ),
          const Text('한 번에 넘기기 (좌우 페이지)'),
          const SizedBox(height: 6),
          SegmentedButton<int>(
            key: const Key('novel-pages-per-turn'),
            segments: const [
              ButtonSegment(
                  value: 1,
                  label: Text('1장'),
                  icon: Icon(Icons.looks_one_outlined)),
              ButtonSegment(
                  value: 2,
                  label: Text('2장'),
                  icon: Icon(Icons.looks_two_outlined)),
            ],
            selected: {ns.pagesPerTurn},
            onSelectionChanged: (v) =>
                ns.update((s) => s.pagesPerTurn = v.first),
          ),
          const SizedBox(height: 4),
          Text(
            '2장 + 넓은 가로 화면(태블릿 가로 등)이면 양쪽 두 면이 펼쳐져요',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          const Text('넘기는 방향'),
          const SizedBox(height: 6),
          SegmentedButton<bool>(
            key: const Key('novel-direction'),
            segments: const [
              ButtonSegment(value: false, label: Text('왼→오 (가로쓰기)')),
              ButtonSegment(value: true, label: Text('오→왼 (세로쓰기)')),
            ],
            selected: {ns.rtl},
            onSelectionChanged: (v) => ns.update((s) => s.rtl = v.first),
          ),
          const SizedBox(height: 12),
          PageEffectPicker(
            value: ns.pageEffect,
            onChanged: (e) => ns.update((s) => s.pageEffect = e),
            hint: ns.flow == NovelFlow.paged ? null : '좌우 페이지 넘김에서 쓰여요',
          ),
          const SizedBox(height: 8),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.tune_rounded),
            title: const Text('눈 보호 · 화면 켜짐'),
            subtitle: const Text('어둡게 · 따뜻한 색 · 화면 꺼짐 방지'),
            onTap: () => showQuickAssistSheet(context),
          ),
          footer ?? const NovelTranslationSection(),
        ];
        if (embedded) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children),
          );
        }
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: children,
          ),
        );
      },
    );
  }

  Widget _slider(String label, String value, double v, double min, double max,
          int divisions, ValueChanged<double> onChanged,
          {String? key}) =>
      Row(children: [
        SizedBox(width: 72, child: Text(label)),
        Expanded(
          child: Slider(
            key: key == null ? null : Key(key),
            value: v.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            label: value,
            onChanged: onChanged,
          ),
        ),
        SizedBox(width: 44, child: Text(value, textAlign: TextAlign.end)),
      ]);
}

/// 위에서부터 [height]까지만 보이게 자르기 (스크롤이 멈췄을 때 아래 반쪽 줄 가리기)
class _TopClipper extends CustomClipper<Rect> {
  final double height;
  const _TopClipper(this.height);
  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width, height.clamp(0.0, size.height));
  @override
  bool shouldReclip(_TopClipper old) => old.height != height;
}
