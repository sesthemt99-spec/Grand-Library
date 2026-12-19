import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../assist/assist_overlay.dart';
import '../features/manga_translation/manga_translation.dart';
import '../assist/display_filter.dart';
import '../novel/book_spread.dart';
import 'local_book.dart';
import '../novel/novel_settings.dart' show verticalHingeWidth;
import 'page_turn.dart';
import 'screen_profile.dart';
import 'reader_settings.dart';
import 'gap_compress.dart';
import 'library_screen.dart';
import 'library_store.dart';
import 'series.dart';
import 'spread.dart';
import 'tap_zones.dart';
import 'volume_keys.dart';

/// 내 파일(폴더/ZIP/CBZ)을 보는 이미지 뷰어.
/// - 페이지 모드(좌→우 / 우→좌) · 세로 스크롤(웹툰) 모드
/// - 핀치 줌, 더블탭 줌, 좌/우 탭 영역으로 넘기기
/// - 페이지 슬라이더, 이어보기, 자동 스크롤, 어둡게/블루라이트 필터, 화면 꺼짐 방지
/// - 상태 표시: 쪽 · 확대 배율 · 자동 스크롤 · 화면 켜짐 유지를 칩으로 보여 줌
/// - 자동 넘기기: 앞장(다음 쪽)/뒷장(이전 쪽), 간격(초), 끝에서 멈춤/반복
/// - 가로 2쪽 펼침(표지 단독 옵션), 작품별 읽기 방향 저장
/// - 터치존: 왼쪽/오른쪽/위/아래/가운데 칸마다 동작 설정 (설정 화면)
/// - 키보드: ←/→ 쪽, ↑/↓ 조금 스크롤(세로) 또는 쪽, Space/PageDown 한 화면·다음,
///   Shift+Space/PageUp 한 화면 위·이전, Home/End, +/−/0(확대), M(메뉴),
///   A(자동 스크롤), T(자동 넘기기), R(자동 넘기기 방향), D(이 작품 읽기 방향), E(넘김 효과), Esc(닫기)
/// - 쪽 넘김 효과: 없음 · 슬라이드 · 페이드 · 책장 넘기기 (page_turn.dart, 연타에도 목표로 수렴)
/// - 마우스: 휠로 쪽 넘기기(페이지 모드), Ctrl+휠 확대, 뒤로/앞으로 버튼, 오른쪽 클릭 메뉴
class ReaderScreen extends StatefulWidget {
  final LocalBook book;
  const ReaderScreen({super.key, required this.book});

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  final s = ReaderSettings.instance;
  late final PageController _pager;
  late final PageTurner _turner;
  final _scroll = ScrollController();
  final _zoom = TransformationController();
  TapDownDetails? _doubleTap;
  Size _viewport = Size.zero;

  int _page = 0;
  bool _ui = true;
  Timer? _autoTimer;

  // 자동 넘기기
  Timer? _turnTimer;
  int _turnElapsedMs = 0; // 지금 쪽에서 흐른 시간 (타이머 틱으로 셈)
  static const _turnTickMs = 100;
  double _turnProgress = 0; // 다음 넘김까지 0 → 1

  int get _count => widget.book.pages.length;

  // ---------- 만화 번역 (lib/features/manga_translation) ----------
  TranslationSession? _tr;

  /// 설정에서 번역 폴더 · 실시간 보조 번역을 켜면, 열려 있는 뷰어에도 바로 세션을 붙여요
  void _onTranslationSettings() {
    if (!mounted || _count == 0) return;
    if (_tr == null && TranslationSettings.instance.wantsSession) {
      mtLog('reader', '설정이 바뀌어 번역 세션을 시작해요');
      setState(_startTranslation);
    }
  }

  /// 그림 위 패널의 "실시간 번역" 버튼 (시트를 열지 않고 바로 1장)
  Future<void> _requestOnDemandFromOverlay(VisiblePage v) async {
    final tr = _tr;
    if (tr == null) return;
    mtLog('reader', '${v.index + 1}쪽 실시간 번역 (그림 위 버튼)');
    final messenger = ScaffoldMessenger.of(context);
    final reason = tr.onDemandEnabled && tr.engineConfigured
        ? null
        : tr.settings.onDemandBlockReason();
    if (reason != null) {
      mtLog('reader', '막힘: $reason', error: true);
      messenger.showSnackBar(SnackBar(content: Text(reason)));
      return;
    }
    try {
      final pt = await tr.requestOnDemand(v.index,
          loadImage: () => _pageBytes(v.index), fileName: v.fileName ?? '');
      messenger.showSnackBar(SnackBar(
          content: Text(pt.lines.isEmpty
              ? '${v.index + 1}쪽: 글자를 찾지 못했어요'
              : '${v.index + 1}쪽: ${pt.lines.length}줄 받았어요 (실시간 · 미확정)')));
    } on OnDemandFailure catch (e) {
      messenger
          .showSnackBar(SnackBar(content: Text(e.userMessage(DateTime.now()))));
    } catch (e) {
      mtLog('reader', '예상 못 한 오류: $e', error: true);
      messenger.showSnackBar(SnackBar(content: Text('번역하지 못했어요: $e')));
    }
  }

  void _startTranslation() {
    _tr?.dispose();
    _tr = TranslationSession.maybeFor(widget.book.path, widget.book.title);
    final tr = _tr;
    if (tr != null) unawaited(tr.start());
  }

  Widget _statusBadge() => TranslationStatusBadge(
        session: _tr!,
        pages: [for (final v in _visiblePages) v.index],
        onOpenSheet: _openTranslation,
        onOpenSettings: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
                builder: (_) => const TranslationSettingsPage())),
      );

  /// 지금 보이는 쪽들 (2쪽 펼침이면 두 쪽)
  List<VisiblePage> get _visiblePages => [
        for (final i in _byUnit ? _spreads[_curUnit] : [_page])
          if (i >= 0 && i < _count)
            VisiblePage(i, widget.book.pages[i].file?.uri.pathSegments.last),
      ];

  // ---------- 말풍선 오버레이: 그림 크기 · 칸 ----------
  final Map<int, Size> _imageSizes = {};
  final Set<int> _sizing = {};

  /// 그림 원래 크기를 한 번만 읽어 둬요 (말풍선 좌표 → 화면 좌표)
  void _ensureImageSize(int i) {
    if (_imageSizes.containsKey(i) || !_sizing.add(i)) return;
    // 그리는 중에 불려요: 이미 캐시된 그림은 바로 알려 와 setState가 겹치지 않게 다음 프레임에
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _resolveImageSize(i);
    });
  }

  void _resolveImageSize(int i) {
    final pg = widget.book.pages[i];
    final ImageProvider provider =
        pg.file != null ? FileImage(pg.file!) : MemoryImage(pg.bytes!);
    final stream = provider.resolve(ImageConfiguration.empty);
    late final ImageStreamListener l;
    l = ImageStreamListener((info, _) {
      stream.removeListener(l);
      if (!mounted) return;
      setState(() => _imageSizes[i] =
          Size(info.image.width.toDouble(), info.image.height.toDouble()));
    }, onError: (_, __) => stream.removeListener(l));
    stream.addListener(l);
  }

  /// 페이지 모드에서 지금 보이는 쪽들이 놓인 칸 (세로 스크롤은 패널로)
  List<PageSlot> _bubbleSlots(Size viewport) {
    if (!_paged || _tr == null) return const [];
    if (_tr!.settings.overlayMode == TranslationOverlayMode.panel) {
      return const [];
    }
    final spread = _byUnit ? _spreads[_curUnit] : [_page];
    final slots = slotsFor(
      viewport: viewport,
      spread: spread,
      rtl: _rtl,
      isSpreadMode: _byUnit,
      bookScene: _bookScene,
      unit: _curUnit,
    );
    for (final sl in slots) {
      _ensureImageSize(sl.index);
    }
    return [for (final sl in slots) sl.withImageSize(_imageSizes[sl.index])];
  }

  /// 쪽을 넘기는 중이 아니면 true (넘기는 동안 말풍선은 잠시 숨겨요)
  bool get _pageSettled {
    if (!_paged || !_pager.hasClients) return true;
    final p = _pager.page;
    return p == null || (p - p.round()).abs() < 0.01;
  }

  Future<Uint8List?> _pageBytes(int i) async {
    final pg = widget.book.pages[i];
    return pg.bytes ?? await pg.file?.readAsBytes();
  }

  Future<void> _openTranslation() async {
    if (_tr == null) {
      final ref = await showChapterLinkDialog(context,
          bookPath: widget.book.path, title: widget.book.title);
      if (ref == null || !mounted) return;
      setState(_startTranslation);
    }
    final tr = _tr;
    if (tr == null || !mounted) return;
    // 진단: 보이는 쪽마다 확정본 · 실시간 상태 (확정본이 있는 쪽은 실시간 버튼이 없어요)
    for (final v in _visiblePages) {
      final confirmed = tr.confirmedFor(v.index, fileName: v.fileName) != null;
      mtLog(
          'reader',
          '시트 열기 ${v.index + 1}쪽(${v.fileName ?? '메모리'}) · ${tr.ref}: '
              '${confirmed ? '확정 번역 있음 → 실시간 버튼 없음' : '확정 번역 없음 → 실시간 가능'}'
              ' · ${tr.settings.onDemandBlockReason() ?? '엔진 준비됨'}');
    }
    await showTranslationBottomSheet(context,
        session: tr,
        pages: _visiblePages,
        loadImage: _pageBytes,
        bottomBar: SheetBottomBar(height: _bottomBarHeight(), visible: _ui));
  }

  /// 이 작품의 읽기 방향 (작품별로 저장, 없으면 기본 방향)
  late ReadDirection _dir = s.directionFor(widget.book.path);
  bool get _rtl => _dir == ReadDirection.rtl;

  // ---------- 2쪽 펼침 ----------
  bool _spreadOn = false; // 지금 2쪽으로 보이는지 (화면 방향 · 설정에 따라)
  List<List<int>>? _spreadsCache;
  bool? _spreadsCover;
  List<List<int>> get _spreads {
    // 표지 혼자 = 공통 설정 ⊕ 이 작품의 '한 쪽 밀기'
    final cover = s.coverAloneFor(widget.book.path);
    if (_spreadsCache == null || _spreadsCover != cover) {
      final changed = _spreadsCache != null;
      _spreadsCover = cover;
      _spreadsCache = buildSpreads(_count, coverAlone: cover);
      // 묶음이 바뀌면(표지 혼자 켜고 끄기) 보던 쪽이 든 펼침으로 다시 맞춤
      if (changed) _resyncPager();
    }
    return _spreadsCache!;
  }

  bool get _byUnit => _paged && _spreadOn;

  /// 넘김 단위(쪽 또는 펼침) 개수와 변환
  int get _unitCount => _byUnit ? _spreads.length : _count;
  int _unitOf(int page) => _byUnit ? spreadIndexOf(_spreads, page) : page;
  int _firstOf(int unit) => _byUnit ? _spreads[unit].first : unit;
  int get _curUnit => _unitOf(_page);

  /// 화면에 보이는 쪽 표시: '3' 또는 '2-3'
  String get _pageLabel {
    if (!_byUnit) return '${_page + 1}';
    final sp = _spreads[_curUnit];
    return sp.length == 2 ? '${sp[0] + 1}-${sp[1] + 1}' : '${sp[0] + 1}';
  }

  void _applySpread(bool on) {
    if (on == _spreadOn) return;
    _spreadOn = on;
    _resyncPager();
  }

  void _resyncPager() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pager.hasClients || !_paged) return;
      final unit = _unitOf(_page);
      if (_pager.page?.round() != unit) _turner.jump(unit);
      setState(() => _page = _firstOf(unit));
    });
  }

  /// E: 넘김 효과 차례로 바꾸기 (없음 → 슬라이드 → 페이드 → 책장 넘기기)
  void _cycleEffect() {
    final next = PageTurnEffect
        .values[(s.pageEffect.index + 1) % PageTurnEffect.values.length];
    s.update((s) => s.pageEffect = next);
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
          content: Text('넘김 효과: ${next.label}'),
          duration: const Duration(seconds: 1)));
  }

  /// 2쪽 보기 짝 맞추기: 한 쪽 밀기 (이 작품에 저장 · 보던 쪽은 그대로)
  void _shiftSpread() {
    s.toggleSpreadShift(widget.book.path);
    setState(() {});
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
          content: Text(s.spreadShift(widget.book.path)
              ? '짝을 한 쪽 밀었어요 (이 작품에 저장)'
              : '짝을 원래대로 돌렸어요'),
          duration: const Duration(seconds: 1)));
  }

  /// 같은 시리즈의 앞/뒤 권 열기 (볼륨 키 '이전/다음 화 · 권')
  Future<void> _openSibling(int dir) async {
    final path = seriesNeighbor(LibraryStore.instance, widget.book.path, dir);
    if (path == null) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
            content: Text(dir > 0 ? '이 시리즈의 다음 권이 없어요' : '이 시리즈의 앞 권이 없어요'),
            duration: const Duration(seconds: 1)));
      return;
    }
    await LibraryPage.replacePath(context, path);
  }

  void _toggleBookDirection() {
    final d = _rtl ? ReadDirection.ltr : ReadDirection.rtl;
    setState(() => _dir = d);
    s.setBookDirection(widget.book.path, d); // 이 작품에만 저장
  }

  bool get _paged => s.mode == ReadMode.paged;
  bool get _auto => _autoTimer != null;
  bool get _turning => _turnTimer != null;
  bool get _forward => s.autoTurnDirection == AutoTurnDirection.forward;
  double get _scale => _zoom.value.getMaxScaleOnAxis();
  bool get _zoomed => _scale > 1.01;

  @override
  void initState() {
    super.initState();
    // 쪽이 없을 때 clamp(0, -1)은 ArgumentError → initState가 실패해 회색 화면(릴리스 ErrorWidget)이 됐어요
    _page = _count == 0 ? 0 : s.lastPage(widget.book.path).clamp(0, _count - 1);
    _pager = PageController(initialPage: _page);
    _turner = PageTurner(_pager);
    s.addListener(_onSettings);
    _zoom.addListener(_onZoom);
    _scroll.addListener(_onVerticalScroll);
    if (!_paged) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _jumpVertical(_page));
    }
    if (_count > 0) _startTranslation();
    TranslationSettings.instance.addListener(_onTranslationSettings);
  }

  @override
  void dispose() {
    TranslationSettings.instance.removeListener(_onTranslationSettings);
    _tr?.dispose();
    s.saveLastPage(widget.book.path, _page);
    s.removeListener(_onSettings);
    _autoTimer?.cancel();
    _turnTimer?.cancel();
    _pager.dispose();
    _scroll.dispose();
    _zoom.dispose();
    super.dispose();
  }

  void _onSettings() {
    // 페이지 모드로 바뀌면 자동 스크롤은 멈춥니다 (세로 모드 전용)
    if (_paged && _auto) _stopAuto();
    setState(() {});
  }

  double _lastScale = 1;
  void _onZoom() {
    // 배율 표시가 바뀔 때만 다시 그립니다
    final sc = (_scale * 10).round() / 10;
    if (sc != _lastScale) setState(() => _lastScale = sc);
  }

  // ---------- 이동 ----------
  void _go(int page) {
    page = page.clamp(0, _count - 1);
    if (_paged) {
      _resetZoom();
      final unit = _unitOf(page);
      // 넘김 효과(설정): 연달아 넘겨도 목표 쪽으로 곧장 수렴 (page_turn.dart)
      _turner.go(unit, effectFor(context, s.pageEffect), count: _unitCount);
      page = _firstOf(unit);
    } else {
      _jumpVertical(page);
    }
    setState(() => _page = page);
    s.saveLastPage(widget.book.path, page);
    // 직접 넘겨도 자동 넘기기 카운트다운은 처음부터
    _turnElapsedMs = 0;
  }

  void _next() => _byUnit
      ? _go(_firstOf((_curUnit + 1).clamp(0, _unitCount - 1)))
      : _go(_page + 1);
  void _prev() => _byUnit
      ? _go(_firstOf((_curUnit - 1).clamp(0, _unitCount - 1)))
      : _go(_page - 1);

  /// 세로 모드에서 한 화면(90%)만큼 위/아래로. 페이지 모드면 쪽 넘김.
  void _screen(int dir) {
    if (_paged) return dir > 0 ? _next() : _prev();
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    _scroll.animateTo(
      (p.pixels + dir * p.viewportDimension * 0.9)
          .clamp(p.minScrollExtent, p.maxScrollExtent),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  /// 방향키 ↑/↓: 세로 모드는 조금씩, 페이지 모드는 쪽 넘김
  void _nudge(int dir) {
    if (_paged) return dir > 0 ? _next() : _prev();
    if (!_scroll.hasClients) return;
    final p = _scroll.position;
    _scroll.animateTo(
      (p.pixels + dir * p.viewportDimension * 0.15)
          .clamp(p.minScrollExtent, p.maxScrollExtent),
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOut,
    );
  }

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
    if (p != _page) {
      setState(() => _page = p);
      s.saveLastPage(widget.book.path, p);
    }
  }

  // ---------- 확대 ----------
  void _resetZoom() => _zoom.value = Matrix4.identity();

  /// 화면 가운데를 기준으로 배율 바꾸기 (버튼 · 키보드)
  void _zoomBy(double factor) {
    final target = (_scale * factor).clamp(1.0, s.maxZoom);
    if (target <= 1.01) return _resetZoom();
    final c = _viewport.center(Offset.zero);
    final rel = target / _scale;
    _zoom.value = Matrix4.identity()
      ..translateByDouble(c.dx * (1 - rel), c.dy * (1 - rel), 0, 1)
      ..scaleByDouble(rel, rel, 1, 1)
      ..multiply(_zoom.value);
  }

  void _onDoubleTap() {
    final pos = _doubleTap?.localPosition;
    if (pos == null) return;
    // 페이지 모드에서 넘김 칸(왼/오른쪽 등)을 빠르게 두 번 누르면 확대가 아니라
    // 두 쪽 넘기기 (연타가 씹히지 않게). 가운데 칸 · 확대 중엔 예전처럼 더블탭 확대.
    if (!_zoomed && _paged && s.tapZones && _viewport.width > 0) {
      final a = tapActionFor(s.tapZoneActions,
          tapZoneAt(pos.dx / _viewport.width, pos.dy / _viewport.height),
          rtl: _rtl, swapForRtl: s.swapZonesForRtl);
      if (a == TapAction.nextPage || a == TapAction.prevPage) {
        _runTap(a);
        _runTap(a);
        return;
      }
    }
    if (_zoomed) {
      _resetZoom();
    } else {
      const z = 2.5;
      _zoom.value = Matrix4.identity()
        ..translateByDouble(-pos.dx * (z - 1), -pos.dy * (z - 1), 0, 1)
        ..scaleByDouble(z, z, 1, 1);
    }
  }

  // ---------- 자동 스크롤 (세로 모드) ----------
  void _toggleAuto() => _auto ? _stopAuto() : _startAuto();

  void _startAuto() {
    if (_paged) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('자동 스크롤은 세로 스크롤 모드에서 쓸 수 있어요.'),
      ));
      return;
    }
    if (_turning) _stopTurn(); // 자동 넘기기와 동시에 돌지 않게
    const tick = Duration(milliseconds: 16);
    _autoTimer = Timer.periodic(tick, (_) {
      if (!_scroll.hasClients) return;
      final next = _scroll.offset + s.autoScrollSpeed * 0.016;
      if (next >= _scroll.position.maxScrollExtent) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
        _stopAuto();
      } else {
        _scroll.jumpTo(next);
      }
    });
    setState(() => _ui = false);
  }

  void _stopAuto() {
    _autoTimer?.cancel();
    if (mounted) setState(() => _autoTimer = null);
  }

  // ---------- 자동 넘기기 (앞장 / 뒷장) ----------
  void _toggleTurn() => _turning ? _stopTurn() : _startTurn();

  void _startTurn() {
    if (_count < 2) return;
    // 끝(처음) 쪽에서 반복 없이 시작하면 곧바로 멈추므로, 반대쪽 끝에서 시작
    final next = nextAutoTurnPage(
        current: _curUnit,
        count: _unitCount,
        direction: s.autoTurnDirection,
        loop: s.autoTurnLoop);
    if (next == null) _go(_forward ? 0 : _count - 1);
    if (_auto) _stopAuto(); // 자동 스크롤과 동시에 돌지 않게
    _turnElapsedMs = 0;
    _turnProgress = 0;
    _turnTimer =
        Timer.periodic(const Duration(milliseconds: _turnTickMs), _onTurnTick);
    setState(() => _ui = false);
  }

  void _onTurnTick(Timer _) {
    // 확대해서 보는 동안은 넘기지 않고 기다려요
    if (_zoomed) return; // 카운트다운도 멈춰 둠
    final total = s.autoTurnSeconds * 1000;
    _turnElapsedMs += _turnTickMs;
    if (_turnElapsedMs < total) {
      setState(() => _turnProgress = _turnElapsedMs / total);
      return;
    }
    final next = nextAutoTurnPage(
        current: _curUnit,
        count: _unitCount,
        direction: s.autoTurnDirection,
        loop: s.autoTurnLoop);
    if (next == null) {
      _stopTurn();
      _toast(_forward ? '마지막 쪽이라 자동 넘기기를 멈췄어요.' : '첫 쪽이라 자동 넘기기를 멈췄어요.');
      return;
    }
    _go(_firstOf(next));
    setState(() => _turnProgress = 0);
  }

  void _stopTurn() {
    _turnTimer?.cancel();
    if (mounted) {
      setState(() {
        _turnTimer = null;
        _turnProgress = 0;
      });
    }
  }

  void _flipTurnDirection() {
    s.update((s) => s.autoTurnDirection =
        _forward ? AutoTurnDirection.backward : AutoTurnDirection.forward);
    _turnElapsedMs = 0;
  }

  /// 간격을 프리셋 한 칸씩 (−/+)
  void _stepTurnSeconds(int dir) {
    final cur = s.autoTurnSeconds;
    final next = dir > 0
        ? autoTurnPresets.firstWhere((p) => p > cur,
            orElse: () => autoTurnPresets.last)
        : autoTurnPresets.lastWhere((p) => p < cur,
            orElse: () => autoTurnPresets.first);
    s.update((s) => s.autoTurnSeconds = next);
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  void _changeSpeed(double delta) => s.update((s) =>
      s.autoScrollSpeed = (s.autoScrollSpeed + delta).clamp(10.0, 400.0));

  // ---------- 탭 영역 ----------
  /// 터치존: 누른 칸에 정해 둔 동작 (설정 > 터치존). 확대 중이거나 터치존을
  /// 끈 경우엔 메뉴만 보이기/숨기기.
  void _onTapUp(TapUpDetails d, BoxConstraints c) {
    if (!s.tapZones || _zoomed) return _toggleMenu();
    final zone = tapZoneAt(
        d.localPosition.dx / c.maxWidth, d.localPosition.dy / c.maxHeight);
    _runTap(tapActionFor(s.tapZoneActions, zone,
        rtl: _rtl && _paged, swapForRtl: s.swapZonesForRtl));
  }

  void _runTap(TapAction a) {
    switch (a) {
      case TapAction.none:
        return;
      case TapAction.nextPage:
        _next();
      case TapAction.prevPage:
        _prev();
      case TapAction.screenDown:
        _screen(1);
      case TapAction.screenUp:
        _screen(-1);
      case TapAction.toggleMenu:
        _toggleMenu();
    }
  }

  void _toggleMenu() => setState(() => _ui = !_ui);

  // ---------- 마우스 ----------
  /// 마지막으로 쪽을 넘긴 휠 이벤트 시각 (이벤트 자체 시각이라 기기 · 테스트 모두 정확)
  Duration? _lastWheel;

  void _onPointerSignal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    final dy = e.scrollDelta.dy;
    if (dy == 0) return;
    // Ctrl + 휠 = 확대/축소
    if (HardwareKeyboard.instance.isControlPressed) {
      _zoomBy(dy < 0 ? 1.1 : 1 / 1.1);
      return;
    }
    // 페이지 모드: 휠 한 번에 한 쪽 (너무 빨리 넘어가지 않게 0.14초 간격)
    if (_paged && !_zoomed && s.wheelTurnsPages) {
      final now = e.timeStamp;
      // 트랙패드 관성 스크롤에 수십 쪽 넘어가지 않게 짧은 간격만 두고,
      // 휠을 빠르게 굴려도 넘김 효과가 목표 쪽으로 곧장 이어져요
      final last = _lastWheel;
      if (last != null &&
          now >= last &&
          now - last < const Duration(milliseconds: 140)) {
        return;
      }
      _lastWheel = now;
      dy > 0 ? _next() : _prev();
    }
    // 세로 모드는 목록이 직접 스크롤해요
  }

  void _onPointerDown(PointerDownEvent e) {
    if (e.kind != PointerDeviceKind.mouse) return;
    if (e.buttons & kBackMouseButton != 0) {
      _prev();
    } else if (e.buttons & kForwardMouseButton != 0) {
      _next();
    } else if (e.buttons & kSecondaryMouseButton != 0) {
      _toggleMenu();
    }
  }

  /// 펼침 한 장: 두 쪽을 가운데로 모아 나란히 (오→왼이면 순서를 바꿔요)
  Widget _spreadView(int unit) {
    final sp = _spreads[unit];
    if (sp.length == 1) return _image(widget.book.pages[sp.first]);
    final order = _rtl ? sp.reversed.toList() : sp;
    return Row(children: [
      Expanded(
        child: _image(widget.book.pages[order[0]],
            alignment: Alignment.centerRight),
      ),
      Expanded(
        child: _image(widget.book.pages[order[1]],
            alignment: Alignment.centerLeft),
      ),
    ]);
  }

  /// 2쪽 보기 + 책장 넘기기: 가운데 제본선을 축으로 한 장만 넘어가는 장면 (소설 펼침과 같은 방식)
  bool get _bookScene => _byUnit && s.pageEffect == PageTurnEffect.flip;

  /// 펼침 [unit]의 화면 왼쪽/오른쪽 면. 한 쪽뿐인 펼침(표지 · 마지막 쪽)은 실제 책처럼
  /// 왼→오 책은 표지가 오른쪽 · 마지막 쪽이 왼쪽, 오→왼 책은 그 반대에 놓여요.
  Widget _spreadHalf(int unit, bool left) {
    final sp =
        unit >= 0 && unit < _spreads.length ? _spreads[unit] : const <int>[];
    int? page;
    if (sp.length >= 2) {
      final order = _rtl ? sp.reversed.toList() : sp;
      page = left ? order[0] : order[1];
    } else if (sp.length == 1) {
      final onRight = (unit == 0) != _rtl;
      if (left != onRight) page = sp.first;
    }
    return SpreadPaper(
      key: ValueKey('img-spread-$unit-${left ? 'L' : 'R'}'),
      left: left,
      paper: Colors.black,
      child: page == null
          ? null
          : _image(widget.book.pages[page],
              alignment: left ? Alignment.centerRight : Alignment.centerLeft),
    );
  }

  Widget _image(BookPage pg,
      {BoxFit fit = BoxFit.contain, Alignment alignment = Alignment.center}) {
    Widget err(BuildContext _, Object __, StackTrace? ___) =>
        const Center(child: Icon(Icons.broken_image_outlined, size: 48));
    return pg.file != null
        ? Image.file(pg.file!,
            fit: fit,
            alignment: alignment,
            errorBuilder: err,
            gaplessPlayback: true)
        : Image.memory(pg.bytes!,
            fit: fit,
            alignment: alignment,
            errorBuilder: err,
            gaplessPlayback: true);
  }

  Widget _pagedView(BoxConstraints c) => GestureDetector(
        onTapUp: (d) => _onTapUp(d, c),
        onDoubleTapDown: (d) => _doubleTap = d,
        onDoubleTap: _onDoubleTap,
        child: InteractiveViewer(
          transformationController: _zoom,
          maxScale: s.maxZoom,
          child: Stack(children: [
            // 2쪽 보기 + 책장 넘기기: 펼친 책 장면을 깔고 PageView는 투명하게 (손가락 · 위치만)
            if (_bookScene)
              Positioned.fill(
                child: BookFlipScene(
                  key: ValueKey('img-book-$_unitCount-$_rtl'),
                  pager: _pager,
                  unitCount: _unitCount,
                  rtl: _rtl,
                  half: _spreadHalf,
                ),
              ),
            NotificationListener<ScrollNotification>(
              onNotification: (n) {
                _turner.handleScroll(n);
                return false;
              },
              child: PageView.builder(
                controller: _pager,
                reverse: _rtl,
                itemCount: _unitCount,
                // 확대 중에는 옆으로 밀어도 페이지가 넘어가지 않게.
                // 손을 떼면 손가락 속도를 이어 받아 효과에 맞춘 스프링으로 안착
                physics: _zoomed
                    ? const NeverScrollableScrollPhysics()
                    : PageTurnPhysics(s.pageEffect),
                // 쪽 맞춤은 PageTurnPhysics가 직접 (PageView 기본 물리로 덮어쓰지 않게)
                pageSnapping: false,
                onPageChanged: (i) {
                  // 버튼 · 키 · 탭으로 넘기는 중이면 중간 쪽은 무시 (_page는 이미 목표)
                  if (_turner.busy) return;
                  _resetZoom();
                  final page = _firstOf(i.clamp(0, _unitCount - 1));
                  setState(() => _page = page);
                  s.saveLastPage(widget.book.path, page);
                  _turnElapsedMs = 0;
                },
                itemBuilder: (_, i) => _bookScene
                    ? const SizedBox.expand()
                    : PageTurnTransition(
                        pager: _pager,
                        index: i,
                        effect: s.pageEffect,
                        reverse: _rtl,
                        paper: s.pageEffect == PageTurnEffect.flip
                            ? Colors.black
                            : null,
                        child: _byUnit
                            ? _spreadView(i)
                            : _image(widget.book.pages[i]),
                      ),
              ),
            ),
          ]),
        ),
      );

  Widget _verticalView(BoxConstraints c) => GestureDetector(
        onTapUp: (d) => _onTapUp(d, c),
        onDoubleTapDown: (d) => _doubleTap = d,
        onDoubleTap: _onDoubleTap,
        child: InteractiveViewer(
          transformationController: _zoom,
          maxScale: s.maxZoom,
          panEnabled: _zoomed, // 확대 전에는 세로 스크롤을 ListView가 담당
          child: ListView.builder(
            controller: _scroll,
            itemCount: _count,
            scrollCacheExtent: const ScrollCacheExtent.viewport(3),
            itemBuilder: (_, i) => s.gapCompress == GapCompress.off
                ? _image(widget.book.pages[i], fit: BoxFit.fitWidth)
                // 컷 사이 여백 압축 (분석 전엔 원본 그대로, 끝나면 줄이고 위치 보정)
                : GapTrimmedPage(
                    key: ValueKey('gap-$i'),
                    page: widget.book.pages[i],
                    mode: s.gapCompress,
                    cacheKey: '${widget.book.path}#$i',
                    fallback: (_) =>
                        _image(widget.book.pages[i], fit: BoxFit.fitWidth),
                  ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (_count == 0) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.book.title)),
        body: EmptyBookNotice(isFolder: widget.book.isFolder),
      );
    }
    return VolumeKeyHandler(
      // 볼륨 키 (설정 > 조작 · 입력). '기기 음량'이면 키를 그대로 넘겨 음량이 바뀌어요
      actions: {
        VolumeKeyAction.nextPage: () => _paged ? _next() : _screen(1),
        VolumeKeyAction.prevPage: () => _paged ? _prev() : _screen(-1),
        VolumeKeyAction.nextChapter: () => _openSibling(1),
        VolumeKeyAction.prevChapter: () => _openSibling(-1),
      },
      child: KeepScreenOn(
        child: CallbackShortcuts(
          bindings: {
            // ←/→: 화면에서 그쪽 방향 (오→왼 읽기면 ←가 다음)
            const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                _rtl && _paged ? _prev() : _next(),
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                _rtl && _paged ? _next() : _prev(),
            const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                _nudge(1),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () => _nudge(-1),
            const SingleActivator(LogicalKeyboardKey.pageDown): () =>
                _screen(1),
            const SingleActivator(LogicalKeyboardKey.space): () => _screen(1),
            const SingleActivator(LogicalKeyboardKey.pageUp): () => _screen(-1),
            const SingleActivator(LogicalKeyboardKey.space, shift: true): () =>
                _screen(-1),
            const SingleActivator(LogicalKeyboardKey.keyM): _toggleMenu,
            const SingleActivator(LogicalKeyboardKey.keyD):
                _toggleBookDirection,
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.of(context).maybePop(),
            const SingleActivator(LogicalKeyboardKey.home): () => _go(0),
            const SingleActivator(LogicalKeyboardKey.end): () =>
                _go(_count - 1),
            const SingleActivator(LogicalKeyboardKey.equal): () =>
                _zoomBy(1.25),
            const SingleActivator(LogicalKeyboardKey.add): () => _zoomBy(1.25),
            const SingleActivator(LogicalKeyboardKey.minus): () => _zoomBy(0.8),
            const SingleActivator(LogicalKeyboardKey.digit0): _resetZoom,
            const SingleActivator(LogicalKeyboardKey.keyA): _toggleAuto,
            const SingleActivator(LogicalKeyboardKey.keyT): _toggleTurn,
            const SingleActivator(LogicalKeyboardKey.keyR): _flipTurnDirection,
            const SingleActivator(LogicalKeyboardKey.keyE): _cycleEffect,
            const SingleActivator(LogicalKeyboardKey.keyO): () {
              if (_byUnit) _shiftSpread();
            },
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
              backgroundColor: Colors.black,
              extendBodyBehindAppBar: true,
              appBar: _ui ? _appBar() : null,
              body: LayoutBuilder(builder: (_, c) {
                _viewport = c.biggest;
                // 폴더블: 지금 화면(전면 · 펼친)의 보기 설정을 써요 (접고 펴면 바로 바뀜)
                final features = MediaQuery.displayFeaturesOf(context);
                ScreenProfiles.instance
                    .observe(MediaQuery.sizeOf(context), features);
                _applySpread(useSpread(s.spreadMode,
                    width: c.maxWidth,
                    height: c.maxHeight,
                    verticalHinge: verticalHingeWidth(
                            features, MediaQuery.sizeOf(context)) !=
                        null));
                Widget content = _paged ? _pagedView(c) : _verticalView(c);
                // 화면 반전 · 대비 (그림에만 적용, 메뉴는 그대로)
                if (!isIdentityFilter(invert: s.invert, contrast: s.contrast)) {
                  content = ColorFiltered(
                    colorFilter: ColorFilter.matrix(displayColorMatrix(
                        invert: s.invert, contrast: s.contrast)),
                    child: content,
                  );
                }
                return Stack(children: [
                  Positioned.fill(
                    child: Listener(
                      onPointerSignal: _onPointerSignal,
                      onPointerDown: _onPointerDown,
                      child: content,
                    ),
                  ),
                  const Positioned.fill(child: NightFilterOverlay()),
                  if (_tr != null)
                    Positioned.fill(
                      // 쪽 넘김 · 줌 · 팬이 바뀌면 말풍선 위치도 같이 (화면 전체는 다시 그리지 않아요)
                      child: ListenableBuilder(
                        listenable: Listenable.merge([_pager, _zoom]),
                        builder: (context, _) => TranslationOverlay(
                          session: _tr!,
                          pages: _visiblePages,
                          bottomBar: _overlayBottomBar(),
                          topInset: _ui
                              ? kToolbarHeight +
                                  MediaQuery.paddingOf(context).top
                              : 0,
                          slots: _bubbleSlots(c.biggest),
                          transform: _zoom.value,
                          stable: _pageSettled,
                          onRequestOnDemand: _requestOnDemandFromOverlay,
                        ),
                      ),
                    ),
                  if (_ui) _bottomPanel() else _miniStatus(),
                ]);
              }),
            ),
          ),
        ),
      ),
    );
  }

  PreferredSizeWidget _appBar() => AppBar(
        backgroundColor: Colors.black54,
        foregroundColor: Colors.white,
        // 가운데: 제목 + 1줄 번역 상태 배지 (상단바가 보일 때만, 긴 설명 · 토글은 시트로)
        centerTitle: true,
        title: Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(
            child: Text(widget.book.title,
                maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          if (_tr != null) ...[
            const SizedBox(width: 8),
            _statusBadge(),
          ],
        ]),
        actions: [
          if (_tr != null || TranslationSettings.instance.isConfigured)
            IconButton(
              key: const Key('reader-translation'),
              tooltip: '번역',
              icon: const Icon(Icons.translate),
              onPressed: _openTranslation,
            ),
          IconButton(
            tooltip: _paged ? '세로 스크롤로 보기' : '페이지로 보기',
            icon: Icon(_paged ? Icons.view_day_outlined : Icons.auto_stories),
            onPressed: () => s.update(
                (s) => s.mode = _paged ? ReadMode.vertical : ReadMode.paged),
          ),
          IconButton(
            tooltip: '보기 설정',
            icon: const Icon(Icons.tune),
            onPressed: () => showQuickAssistSheet(context,
                showReaderOptions: true,
                bottomBarVisible: _ui,
                bottomBarHeight: _bottomBarHeight(),
                // 번역 · API 묶음 (설정 · 번역 시트와 같은 설정을 바꿔요)
                footer: const TranslationQuickSection()),
          ),
        ],
      );

  // ---------- 화면을 숨겼을 때: 작은 상태 표시 ----------
  Widget _miniStatus() {
    final icons = <Widget>[
      if (_zoomed) Text('${_scale.toStringAsFixed(1)}×', style: _miniText),
      if (_auto) const Icon(Icons.play_arrow, size: 14, color: Colors.white70),
      if (_turning) _turnRing(16),
      if (s.keepScreenOn)
        const Icon(Icons.light_mode, size: 12, color: Colors.white54),
    ];
    return Positioned(
      bottom: 6,
      left: 0,
      right: 0,
      child: SizeReporter(
        onSize: _reportMini,
        child: IgnorePointer(
          ignoring: !_auto && !_turning,
          child: SafeArea(
            top: false,
            child: Center(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.black45,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (s.showPageNumber)
                    Text('$_pageLabel / $_count', style: _miniText),
                  for (final w in icons) ...[const SizedBox(width: 8), w],
                  // 자동 스크롤·넘기기 중에는 화면을 숨겨도 바로 멈출 수 있게
                  if (_auto || _turning) ...[
                    const SizedBox(width: 4),
                    InkWell(
                      onTap: () {
                        _stopAuto();
                        _stopTurn();
                      },
                      child: const Icon(Icons.pause_circle,
                          size: 20, color: Colors.white),
                    ),
                  ],
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static const _miniText = TextStyle(
      color: Colors.white70, fontSize: 12, shadows: [Shadow(blurRadius: 4)]);

  // ---------- 화면을 보였을 때: 상태 칩 + 이동 막대 ----------
  /// 그려진 하단 패널 · 작은 쪽 표시의 높이 (시스템 영역 포함, 레이아웃 뒤에 알려 와요)
  double _panelHeight = 0, _miniHeight = 0;

  void _reportPanel(Size size) {
    if (mounted && size.height != _panelHeight) {
      setState(() => _panelHeight = size.height);
    }
  }

  void _reportMini(Size size) {
    if (mounted && size.height != _miniHeight) {
      setState(() => _miniHeight = size.height);
    }
  }

  /// 번역 오버레이가 비킬 아래쪽 바: 메뉴가 보이면 하단 컨트롤 바,
  /// 숨기면 작은 쪽 표시(아래 6px 띄움 포함). 높이는 시스템 하단 영역을 뺀 값이고,
  /// 아직 재지 못한 첫 프레임에는 대략값을 써요.
  SheetBottomBar _overlayBottomBar() {
    final vp = MediaQuery.viewPaddingOf(context).bottom;
    final h = _ui
        ? (_panelHeight > 0 ? _panelHeight - vp : 112.0)
        : (_miniHeight > 0 ? _miniHeight - vp + 6 : 30.0);
    return SheetBottomBar(height: h < 0 ? 0 : h, visible: true);
  }

  /// 하단 컨트롤 바 높이 (그 안의 시스템 하단 영역은 빼고). 안 보이면 0
  final _bottomPanelKey = GlobalKey();
  double _bottomBarHeight() {
    if (!_ui) return 0;
    final h = _bottomPanelKey.currentContext?.size?.height ?? 0;
    return (h - MediaQuery.viewPaddingOf(context).bottom)
        .clamp(0, double.infinity)
        .toDouble();
  }

  Widget _bottomPanel() {
    final atStart = _page == 0, atEnd = _page == _count - 1;
    // 오→왼 모드에서는 왼쪽 버튼이 '다음'
    final reversed = _paged && _rtl;
    final leftAction = reversed ? _next : _prev;
    final rightAction = reversed ? _prev : _next;
    final leftDisabled = reversed ? atEnd : atStart;
    final rightDisabled = reversed ? atStart : atEnd;

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: SizeReporter(
        onSize: _reportPanel,
        child: Container(
          key: _bottomPanelKey,
          color: Colors.black.withValues(alpha: 0.65),
          child: SafeArea(
            top: false,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (_turning)
                LinearProgressIndicator(
                  value: _turnProgress,
                  minHeight: 2,
                  backgroundColor: Colors.white12,
                  color: const Color(0xFF8BD5A8),
                ),
              _statusChips(),
              Row(children: [
                IconButton(
                  tooltip: reversed ? '다음 쪽' : '이전 쪽',
                  color: Colors.white,
                  disabledColor: Colors.white24,
                  icon: const Icon(Icons.chevron_left),
                  onPressed: leftDisabled ? null : leftAction,
                ),
                Expanded(
                  child: Directionality(
                    textDirection:
                        reversed ? TextDirection.rtl : TextDirection.ltr,
                    child: Slider(
                      value: _page.toDouble(),
                      max: (_count - 1).toDouble().clamp(1, double.infinity),
                      divisions: _count > 1 ? _count - 1 : null,
                      label: '${_page + 1}쪽',
                      onChanged: (v) => _go(v.round()),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: reversed ? '이전 쪽' : '다음 쪽',
                  color: Colors.white,
                  disabledColor: Colors.white24,
                  icon: const Icon(Icons.chevron_right),
                  onPressed: rightDisabled ? null : rightAction,
                ),
              ]),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _statusChips() {
    const on = Color(0xFF8BD5A8);
    Widget chip({
      required IconData icon,
      required String label,
      bool active = false,
      String? tooltip,
      VoidCallback? onTap,
    }) =>
        Tooltip(
          message: tooltip ?? label,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: active ? on.withValues(alpha: 0.18) : Colors.white10,
                border: Border.all(color: active ? on : Colors.white24),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 16, color: active ? on : Colors.white70),
                const SizedBox(width: 6),
                Text(label,
                    style: TextStyle(
                        fontSize: 12, color: active ? on : Colors.white70)),
              ]),
            ),
          ),
        );

    Widget small(IconData icon, String tip, VoidCallback? onTap) => IconButton(
          tooltip: tip,
          visualDensity: VisualDensity.compact,
          color: Colors.white70,
          disabledColor: Colors.white24,
          iconSize: 18,
          icon: Icon(icon),
          onPressed: onTap,
        );

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Row(children: [
        // 쪽 · 읽는 방향
        chip(
          icon: _paged ? Icons.auto_stories : Icons.view_day_outlined,
          label: '$_pageLabel / $_count쪽'
              '${_paged ? (_rtl ? ' · 오→왼' : ' · 왼→오') : ' · 세로'}',
          tooltip: '누르면 이 작품의 읽기 방향 바꾸기 (D) · 작품마다 저장돼요',
          onTap: _paged ? _toggleBookDirection : null,
        ),
        if (_paged) ...[
          const SizedBox(width: 8),
          // 2쪽 보기: 한 쪽씩 → 가로일 때 2쪽 → 항상 2쪽
          chip(
            icon: _spreadOn ? Icons.menu_book : Icons.crop_portrait,
            label: s.spreadMode.label,
            active: _spreadOn,
            tooltip: '누르면 바뀌어요: 한 쪽씩 → 가로일 때 2쪽 → 항상 2쪽',
            onTap: () => s.update((s) => s.spreadMode = SpreadMode
                .values[(s.spreadMode.index + 1) % SpreadMode.values.length]),
          ),
          if (_spreadOn)
            small(
                s.coverAlone ? Icons.filter_1 : Icons.filter_2,
                s.coverAlone
                    ? '표지(첫 쪽) 혼자 보기 켜짐 (누르면 끔)'
                    : '표지도 2쪽으로 (누르면 표지 혼자)',
                () => s.update((s) => s.coverAlone = !s.coverAlone)),
          if (_spreadOn)
            chip(
              icon: Icons.swap_horiz,
              label: s.spreadShift(widget.book.path) ? '짝 밀림' : '한 쪽 밀기',
              active: s.spreadShift(widget.book.path),
              tooltip: '2쪽 짝이 어긋나면 한 번 눌러 한 쪽 밀기 (O) · 이 작품에 저장',
              onTap: _shiftSpread,
            ),
        ],
        const SizedBox(width: 8),
        // 확대
        small(Icons.zoom_out, '축소 (−)', _zoomed ? () => _zoomBy(0.8) : null),
        chip(
          icon: Icons.zoom_in,
          label: '${_scale.toStringAsFixed(1)}×',
          active: _zoomed,
          tooltip: _zoomed ? '누르면 원래 크기로 (0)' : '확대 배율 (더블탭 · 핀치)',
          onTap: _zoomed ? _resetZoom : null,
        ),
        small(Icons.zoom_in, '확대 (+)',
            _scale < s.maxZoom - 0.01 ? () => _zoomBy(1.25) : null),
        const SizedBox(width: 8),
        // 자동 스크롤
        chip(
          icon: _auto ? Icons.pause : Icons.play_arrow,
          label: _paged
              ? '자동 스크롤 (세로 모드)'
              : _auto
                  ? '자동 스크롤 ${s.autoScrollSpeed.round()}px/초'
                  : '자동 스크롤 꺼짐',
          active: _auto,
          tooltip: '자동 스크롤 켜기/끄기 (A)',
          onTap: _toggleAuto,
        ),
        if (!_paged) ...[
          small(Icons.remove, '느리게', () => _changeSpeed(-10)),
          small(Icons.add, '빠르게', () => _changeSpeed(10)),
        ],
        const SizedBox(width: 8),
        // 자동 넘기기: [▶ 앞장 · 5초] [⇄ 방향] [− 간격 +] [반복]
        chip(
          icon: _turning
              ? Icons.pause
              : (_forward ? Icons.skip_next : Icons.skip_previous),
          label: _turning
              ? '자동 넘김 ${_forward ? '앞장' : '뒷장'} · ${s.autoTurnSeconds}초'
              : '자동 넘김 꺼짐',
          active: _turning,
          tooltip: '자동 넘기기 시작/정지 (T)',
          onTap: _toggleTurn,
        ),
        small(
            _forward ? Icons.fast_forward : Icons.fast_rewind,
            _forward
                ? '지금: 앞장(다음 쪽) → 뒷장으로 바꾸기 (R)'
                : '지금: 뒷장(이전 쪽) → 앞장으로 바꾸기 (R)',
            _flipTurnDirection),
        small(Icons.remove, '간격 짧게', () => _stepTurnSeconds(-1)),
        PopupMenuButton<int>(
          tooltip: '넘기기 간격',
          initialValue: s.autoTurnSeconds,
          onSelected: (v) => s.update((s) => s.autoTurnSeconds = v),
          itemBuilder: (_) => [
            for (final p in autoTurnPresets)
              PopupMenuItem(value: p, child: Text('$p초마다')),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Text('${s.autoTurnSeconds}초',
                style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ),
        ),
        small(Icons.add, '간격 길게', () => _stepTurnSeconds(1)),
        small(
            s.autoTurnLoop ? Icons.repeat_on : Icons.repeat,
            s.autoTurnLoop ? '끝에 닿으면 반복 (누르면: 멈춤)' : '끝에 닿으면 멈춤 (누르면: 반복)',
            () => s.update((s) => s.autoTurnLoop = !s.autoTurnLoop)),
        const SizedBox(width: 8),
        // 화면 꺼짐 방지
        chip(
          icon: s.keepScreenOn ? Icons.light_mode : Icons.light_mode_outlined,
          label: s.keepScreenOn ? '화면 켜짐 유지' : '화면 자동 꺼짐',
          active: s.keepScreenOn,
          tooltip: '누르면 바뀌어요',
          onTap: () => s.update((s) => s.keepScreenOn = !s.keepScreenOn),
        ),
        if (!_paged) ...[
          const SizedBox(width: 8),
          // 웹툰 컷 사이 여백 압축: 끔 → 약하게 → 강하게
          chip(
            icon: Icons.compress,
            label: '여백 압축 ${s.gapCompress.label}',
            active: s.gapCompress != GapCompress.off,
            tooltip: '컷 사이 긴 빈 여백 줄이기 (누를 때마다 끔 → 약하게 → 강하게)',
            onTap: () => s.update((s) => s.gapCompress = GapCompress
                .values[(s.gapCompress.index + 1) % GapCompress.values.length]),
          ),
        ],
        const SizedBox(width: 8),
        // 볼륨 키로 넘기기 (자세한 매핑은 설정 > 조작 · 입력)
        chip(
          icon: s.volumeKeysOn
              ? Icons.volume_off_outlined
              : Icons.volume_up_outlined,
          label: s.volumeKeysOn ? '볼륨 키 넘기기' : '볼륨 키: 음량',
          active: s.volumeKeysOn,
          tooltip: '볼륨 키로 쪽 넘기기 켜기/끄기 (켜면 이 화면에서는 음량이 바뀌지 않아요)',
          onTap: () => s.update((s) {
            final p =
                s.volumeKeysOn ? VolumeKeyPreset.off : VolumeKeyPreset.pages;
            s.volumeUp = p.up;
            s.volumeDown = p.down;
          }),
        ),
      ]),
    );
  }

  /// 자동 넘기기 카운트다운 고리 (방향 화살표 포함)
  Widget _turnRing(double size) => SizedBox(
        width: size,
        height: size,
        child: Stack(alignment: Alignment.center, children: [
          CircularProgressIndicator(
            value: _turnProgress,
            strokeWidth: 2,
            color: const Color(0xFF8BD5A8),
            backgroundColor: Colors.white24,
          ),
          Icon(_forward ? Icons.arrow_forward : Icons.arrow_back,
              size: size * 0.6, color: Colors.white70),
        ]),
      );
}

/// 쪽이 하나도 없을 때 (빈 폴더 · 그림을 읽을 수 없는 폴더)
class EmptyBookNotice extends StatelessWidget {
  final bool isFolder;
  const EmptyBookNotice({super.key, required this.isFolder});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Center(
      key: const Key('reader-empty'),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.image_not_supported_outlined, size: 48),
          const SizedBox(height: 12),
          Text(isFolder ? '이 폴더에서 읽을 수 있는 그림을 찾지 못했어요.' : '이미지가 없어요.',
              style: t.titleMedium, textAlign: TextAlign.center),
          if (isFolder) ...[
            const SizedBox(height: 8),
            Text(
              '다른 앱(Drive · 내 파일 등)이 저장한 그림은 사진 접근 권한이 있어야 읽혀요. '
              '앱 정보 > 권한 > "사진 및 동영상"(Android 12 이하는 "파일 및 미디어")을 허용하거나, '
              '폴더를 ZIP · CBZ로 묶어 "ZIP · CBZ 파일 열기"로 열어 주세요.',
              style: t.bodyMedium,
              textAlign: TextAlign.center,
            ),
          ],
        ]),
      ),
    );
  }
}
