import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../assist/assist_overlay.dart';
import 'local_book.dart';
import 'reader_settings.dart';

/// 내 파일(폴더/ZIP/CBZ)을 보는 이미지 뷰어.
/// - 페이지 모드(좌→우 / 우→좌) · 세로 스크롤(웹툰) 모드
/// - 핀치 줌, 더블탭 줌, 좌/우 탭 영역으로 넘기기
/// - 페이지 슬라이더, 이어보기, 자동 스크롤, 어둡게/블루라이트 필터, 화면 꺼짐 방지
/// - PC 키보드: ←/→, PageUp/PageDown, Space, Home/End
class ReaderScreen extends StatefulWidget {
  final LocalBook book;
  const ReaderScreen({super.key, required this.book});

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  final s = ReaderSettings.instance;
  late final PageController _pager;
  final _scroll = ScrollController();
  final _zoom = TransformationController();
  TapDownDetails? _doubleTap;

  int _page = 0;
  bool _ui = true;
  Timer? _autoTimer;

  int get _count => widget.book.pages.length;
  bool get _rtl => s.direction == ReadDirection.rtl;

  @override
  void initState() {
    super.initState();
    _page = s.lastPage(widget.book.path).clamp(0, _count - 1);
    _pager = PageController(initialPage: _page);
    s.addListener(_onSettings);
    _scroll.addListener(_onVerticalScroll);
    if (s.mode == ReadMode.vertical) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _jumpVertical(_page));
    }
  }

  @override
  void dispose() {
    s.saveLastPage(widget.book.path, _page);
    s.removeListener(_onSettings);
    _autoTimer?.cancel();
    _pager.dispose();
    _scroll.dispose();
    _zoom.dispose();
    super.dispose();
  }

  void _onSettings() => setState(() {});

  // ---------- 이동 ----------
  void _go(int page) {
    page = page.clamp(0, _count - 1);
    if (s.mode == ReadMode.paged) {
      _zoom.value = Matrix4.identity();
      _pager.jumpToPage(page);
    } else {
      _jumpVertical(page);
    }
    setState(() => _page = page);
    s.saveLastPage(widget.book.path, page);
  }

  void _next() => _go(_page + 1);
  void _prev() => _go(_page - 1);

  // 세로 모드: 각 페이지 높이가 달라서 대략 위치(비율)로 이동
  void _jumpVertical(int page) {
    if (!_scroll.hasClients || _count == 0) return;
    final max = _scroll.position.maxScrollExtent;
    _scroll.jumpTo(max * (page / (_count - 1).clamp(1, 1 << 30)));
  }

  void _onVerticalScroll() {
    if (!_scroll.hasClients || _count < 2) return;
    final max = _scroll.position.maxScrollExtent;
    if (max <= 0) return;
    final p = ((_scroll.offset / max) * (_count - 1)).round();
    if (p != _page) setState(() => _page = p);
  }

  // ---------- 자동 스크롤 (세로 모드) ----------
  void _toggleAuto() {
    if (_autoTimer != null) {
      _autoTimer!.cancel();
      setState(() => _autoTimer = null);
      return;
    }
    const tick = Duration(milliseconds: 16);
    _autoTimer = Timer.periodic(tick, (_) {
      if (!_scroll.hasClients) return;
      final next = _scroll.offset + s.autoScrollSpeed * 0.016;
      if (next >= _scroll.position.maxScrollExtent) {
        _toggleAuto();
      } else {
        _scroll.jumpTo(next);
      }
    });
    setState(() => _ui = false);
  }

  // ---------- 탭 영역 ----------
  void _onTapUp(TapUpDetails d, BoxConstraints c) {
    if (s.mode == ReadMode.paged && s.tapZones) {
      final x = d.localPosition.dx / c.maxWidth;
      if (x < 0.3) return _rtl ? _next() : _prev();
      if (x > 0.7) return _rtl ? _prev() : _next();
    }
    setState(() => _ui = !_ui);
  }

  void _onDoubleTap() {
    final pos = _doubleTap?.localPosition;
    if (pos == null) return;
    if (_zoom.value != Matrix4.identity()) {
      _zoom.value = Matrix4.identity();
    } else {
      const z = 2.5;
      _zoom.value = Matrix4.identity()
        ..translateByDouble(-pos.dx * (z - 1), -pos.dy * (z - 1), 0, 1)
        ..scaleByDouble(z, z, 1, 1);
    }
  }

  Widget _image(BookPage pg, {BoxFit fit = BoxFit.contain}) {
    final err = (BuildContext _, Object __, StackTrace? ___) =>
        const Center(child: Icon(Icons.broken_image_outlined, size: 48));
    return pg.file != null
        ? Image.file(pg.file!, fit: fit, errorBuilder: err, gaplessPlayback: true)
        : Image.memory(pg.bytes!, fit: fit, errorBuilder: err, gaplessPlayback: true);
  }

  Widget _pagedView(BoxConstraints c) => GestureDetector(
        onTapUp: (d) => _onTapUp(d, c),
        onDoubleTapDown: (d) => _doubleTap = d,
        onDoubleTap: _onDoubleTap,
        child: InteractiveViewer(
          transformationController: _zoom,
          maxScale: s.maxZoom,
          child: PageView.builder(
            controller: _pager,
            reverse: _rtl,
            itemCount: _count,
            onPageChanged: (i) {
              _zoom.value = Matrix4.identity();
              setState(() => _page = i);
              s.saveLastPage(widget.book.path, i);
            },
            itemBuilder: (_, i) => _image(widget.book.pages[i]),
          ),
        ),
      );

  Widget _verticalView(BoxConstraints c) => GestureDetector(
        onTapUp: (d) => _onTapUp(d, c),
        child: InteractiveViewer(
          maxScale: s.maxZoom,
          panEnabled: false, // 세로 스크롤은 ListView가 담당
          child: ListView.builder(
            controller: _scroll,
            itemCount: _count,
            scrollCacheExtent: const ScrollCacheExtent.viewport(3),
            itemBuilder: (_, i) =>
                _image(widget.book.pages[i], fit: BoxFit.fitWidth),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (_count == 0) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.book.title)),
        body: const Center(child: Text('이미지가 없어요.')),
      );
    }
    return KeepScreenOn(
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              _rtl ? _prev() : _next(),
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
              _rtl ? _next() : _prev(),
          const SingleActivator(LogicalKeyboardKey.pageDown): _next,
          const SingleActivator(LogicalKeyboardKey.space): _next,
          const SingleActivator(LogicalKeyboardKey.pageUp): _prev,
          const SingleActivator(LogicalKeyboardKey.home): () => _go(0),
          const SingleActivator(LogicalKeyboardKey.end): () => _go(_count - 1),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            backgroundColor: Colors.black,
            extendBodyBehindAppBar: true,
            appBar: _ui
                ? AppBar(
                    backgroundColor: Colors.black54,
                    foregroundColor: Colors.white,
                    title: Text(widget.book.title,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    actions: [
                      if (s.mode == ReadMode.vertical)
                        IconButton(
                          tooltip: '자동 스크롤',
                          icon: Icon(_autoTimer == null
                              ? Icons.play_arrow
                              : Icons.pause),
                          onPressed: _toggleAuto,
                        ),
                      IconButton(
                        tooltip: '보기 설정',
                        icon: const Icon(Icons.tune),
                        onPressed: () => showQuickAssistSheet(context,
                            showReaderOptions: true),
                      ),
                    ],
                  )
                : null,
            body: LayoutBuilder(
              builder: (_, c) => Stack(children: [
                Positioned.fill(
                  child: s.mode == ReadMode.paged
                      ? _pagedView(c)
                      : _verticalView(c),
                ),
                const Positioned.fill(child: NightFilterOverlay()),
                if (!_ui && s.showPageNumber)
                  Positioned(
                    bottom: 8,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: Center(
                        child: Text('${_page + 1} / $_count',
                            style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                                shadows: [Shadow(blurRadius: 4)])),
                      ),
                    ),
                  ),
                if (_ui) _bottomBar(),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _bottomBar() => Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        child: Container(
          color: Colors.black54,
          child: SafeArea(
            top: false,
            child: Row(children: [
              const SizedBox(width: 16),
              Text('${_page + 1} / $_count',
                  style: const TextStyle(color: Colors.white)),
              Expanded(
                child: Directionality(
                  textDirection: _rtl && s.mode == ReadMode.paged
                      ? TextDirection.rtl
                      : TextDirection.ltr,
                  child: Slider(
                    value: _page.toDouble(),
                    max: (_count - 1).toDouble().clamp(1, double.infinity),
                    divisions: _count > 1 ? _count - 1 : null,
                    onChanged: (v) => _go(v.round()),
                  ),
                ),
              ),
            ]),
          ),
        ),
      );
}
