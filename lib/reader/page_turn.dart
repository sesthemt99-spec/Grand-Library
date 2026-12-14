import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 쪽 넘기기 전환 효과 (소설 리더의 좌우 페이지 · 이미지 뷰어의 페이지/2쪽 모드)
enum PageTurnEffect {
  none('없음', '즉시 전환', Icons.flash_on_outlined),
  slide('슬라이드', '좌우로 미끄러짐', Icons.swap_horiz_rounded),
  fade('페이드', '부드럽게 겹쳐 바뀜', Icons.gradient_rounded),
  flip('책장 넘기기', '책장처럼 3D로 돌아감', Icons.auto_stories_outlined);

  final String label;
  final String description;
  final IconData icon;
  const PageTurnEffect(this.label, this.description, this.icon);

  /// 버튼 · 키보드 · 탭으로 넘길 때 애니메이션 길이 (없음 = 0)
  Duration get duration => switch (this) {
        none => Duration.zero,
        slide => const Duration(milliseconds: 240),
        fade => const Duration(milliseconds: 220),
        flip => const Duration(milliseconds: 380),
      };

  Curve get curve => this == flip ? Curves.easeInOutCubic : Curves.easeOutCubic;

  static PageTurnEffect parse(String? name,
          {PageTurnEffect fallback = slide}) =>
      values.where((e) => e.name == name).firstOrNull ?? fallback;
}

/// 기기의 '애니메이션 줄이기'가 켜져 있으면 효과 없이 바로 넘겨요
PageTurnEffect effectFor(BuildContext context, PageTurnEffect e) =>
    MediaQuery.maybeDisableAnimationsOf(context) ?? false
        ? PageTurnEffect.none
        : e;

/// 버튼 · 키보드 · 탭 · 휠로 쪽을 넘길 때 쓰는 도우미.
///
/// 빠르게 연달아 넘겨도 입력이 씹히거나 애니메이션이 겹쳐 멈추지 않게:
/// - 목표 쪽([target])을 따로 들고 있어서, 애니메이션 중에 또 누르면 목표에서 한 칸 더 가요.
/// - 새 넘김은 지금 움직이는 위치에서 새 목표로 바로 이어 가요(앞 애니메이션은 자연스럽게 대체).
/// - 목표가 한 칸보다 멀면 바로 앞 쪽까지 즉시 옮긴 뒤 마지막 한 칸만 움직여 곧장 수렴해요.
/// - 넘기는 도중 화면을 눌러(탭) 애니메이션이 멈춰도, 손을 떼면 목표 쪽으로 마저 가요.
///   손가락으로 '끌면' 그때부터는 손가락을 따라가요.
/// PageView를 [handleScroll]을 부르는 NotificationListener로 감싸 주세요.
class PageTurner {
  final PageController pager;
  PageTurner(this.pager);

  int? _target;
  bool _animating = false;
  int _gen = 0;
  PageTurnEffect _effect = PageTurnEffect.slide;
  int _count = 0;

  /// 버튼 등으로 시작한 넘김이 아직 목표에 닿지 않았는지
  /// (이때 PageView의 onPageChanged는 중간 쪽이라 무시해요)
  bool get busy => _target != null;

  double get _pos => pager.hasClients && pager.position.haveDimensions
      ? (pager.page ?? pager.initialPage.toDouble())
      : pager.initialPage.toDouble();

  bool _at(int page) => (_pos - page).abs() < 0.01;

  /// 가야 할 쪽 (넘기는 중이면 그 목표, 아니면 지금 쪽)
  int get target => _target ?? _pos.round();

  /// [page]로 넘기기. [count] = 전체 쪽(단위) 수.
  void go(int page, PageTurnEffect effect, {required int count}) {
    if (count <= 0) return;
    page = page.clamp(0, count - 1);
    if (!pager.hasClients || !pager.position.haveDimensions) return;
    _effect = effect;
    _count = count;
    final gen = ++_gen;
    final now = _pos;
    if (effect == PageTurnEffect.none || _at(page)) {
      _target = null;
      _animating = false;
      if (!_at(page)) pager.jumpToPage(page);
      return;
    }
    // 목표를 먼저 정해야 아래 즉시 이동 때 나오는 onPageChanged(중간 쪽)를 무시할 수 있어요
    _target = page;
    // 멀리 가면(연타 · Home/End · 목차) 바로 앞까지 즉시 → 마지막 한 칸만 효과
    if ((page - now).abs() > 1) {
      pager.jumpToPage(page > now ? page - 1 : page + 1);
    }
    _animating = true;
    pager
        .animateToPage(page, duration: effect.duration, curve: effect.curve)
        .whenComplete(() {
      if (gen != _gen) return; // 더 새 넘김이 이어받음
      _animating = false;
      // 끝까지 갔으면 끝. 탭으로 멈췄으면 목표는 남겨 두고 손을 뗀 뒤 마저 가요.
      if (_at(page)) _target = null;
    });
  }

  void step(int dir, PageTurnEffect effect, {required int count}) =>
      go(target + dir, effect, count: count);

  /// 애니메이션을 버리고 곧장 [page]로 (화 바꿈 · 다시 쪽 나눔 등)
  void jump(int page) {
    _gen++;
    _target = null;
    _animating = false;
    if (pager.hasClients) pager.jumpToPage(page);
  }

  /// PageView의 스크롤 알림. 손가락으로 끌면 넘김을 내려놓고,
  /// 탭으로 멈춘 넘김은 다음 프레임에 목표로 이어 가요.
  void handleScroll(ScrollNotification n) {
    final dragging = (n is ScrollStartNotification && n.dragDetails != null) ||
        (n is ScrollUpdateNotification && n.dragDetails != null) ||
        n is OverscrollNotification && n.dragDetails != null;
    if (dragging) {
      if (_target != null) {
        _gen++;
        _target = null;
        _animating = false;
      }
      return;
    }
    if (n is ScrollEndNotification && _target != null) {
      final gen = _gen;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final t = _target;
        if (t == null || gen != _gen || _animating) return;
        if (_at(t)) {
          _target = null;
        } else {
          go(t, _effect, count: _count);
        }
      });
    }
  }
}

/// PageView 한 쪽에 효과를 입힙니다. PageView는 그대로(손가락 밀기 · 접근성 유지) 두고
/// 쪽 위치(controller.page)에 따라 변환만 바꿔서, 그림을 다시 그리지 않아 프레임이 가벼워요.
/// - 없음 · 슬라이드: PageView 기본 그대로
/// - 페이드: 두 쪽을 제자리에 겹쳐 두고 투명도만 바꿈
/// - 책장 넘기기: 책등(왼→오 읽기면 왼쪽, 오→왼이면 오른쪽)을 축으로 원근 3D 회전 +
///   그림자. 앞쪽 절반은 넘어가는 쪽, 뒤쪽 절반은 새 쪽이 펴지며 나와요.
class PageTurnTransition extends StatelessWidget {
  final PageController pager;
  final int index;
  final PageTurnEffect effect;

  /// PageView(reverse: true)일 때 (오→왼 읽기)
  final bool reverse;

  /// 책장 넘기기에서 쪽 뒤에 깔 바탕색 (글자만 있는 소설 쪽이 비쳐 보이지 않게)
  final Color? paper;
  final Widget child;

  const PageTurnTransition({
    super.key,
    required this.pager,
    required this.index,
    required this.effect,
    required this.child,
    this.reverse = false,
    this.paper,
  });

  @override
  Widget build(BuildContext context) {
    if (effect == PageTurnEffect.none || effect == PageTurnEffect.slide) {
      return child;
    }
    final page =
        paper == null ? child : ColoredBox(color: paper!, child: child);
    return AnimatedBuilder(
      animation: pager,
      child: RepaintBoundary(child: page),
      builder: (context, child) {
        final pos = pager.hasClients && pager.position.haveDimensions
            ? (pager.page ?? index.toDouble())
            : pager.initialPage.toDouble();
        final d = index - pos; // 0 = 화면 가운데, ±1 = 옆 쪽
        if (d.abs() < 0.0005) return child!;
        if (d.abs() >= 1) return Opacity(opacity: 0, child: child);
        final width = pager.position.viewportDimension;
        // PageView가 옆으로 민 만큼 되돌려 제자리에 두기
        final back = Offset((reverse ? d : -d) * width, 0);
        return pageTurnFrame(
          effect: effect,
          delta: d,
          reverse: reverse,
          width: width,
          child: Transform.translate(offset: back, child: child),
        );
      },
    );
  }
}

/// 한 프레임의 효과 (테스트에서 값 확인용으로 따로 둠).
/// [delta] = 쪽 번호 − 현재 위치 (−1 < delta < 1)
Widget pageTurnFrame({
  required PageTurnEffect effect,
  required double delta,
  required bool reverse,
  required Widget child,
  double width = 0,
}) {
  final a = delta.abs().clamp(0.0, 1.0);
  switch (effect) {
    case PageTurnEffect.none:
    case PageTurnEffect.slide:
      return child;
    case PageTurnEffect.fade:
      return Opacity(opacity: 1 - a, child: child);
    case PageTurnEffect.flip:
      // 넘어가는 진행도 0 → 1. 절반(90°)을 넘으면 앞 쪽은 숨고 새 쪽이 나타나요.
      if (a >= 0.5) return Opacity(opacity: 0, child: child);
      final angle = flipAngle(delta, reverse: reverse);
      final shade = (a * 2) * 0.45; // 세울수록 어둡게
      return Transform(
        alignment: reverse ? Alignment.centerRight : Alignment.centerLeft,
        transform: Matrix4.identity()
          // 원근: 쪽 너비에 맞춰 (넓은 화면에서 일어선 쪽이 화면 밖으로 커지지 않게)
          ..setEntry(3, 2, width > 0 ? 0.3 / width : 0.0005)
          ..rotateY(angle),
        child: Stack(fit: StackFit.passthrough, children: [
          child,
          Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(color: Colors.black.withValues(alpha: shade)),
            ),
          ),
        ]),
      );
  }
}

/// 책장 회전 각도(라디안). 가운데 쪽(0)에서 0, 옆 쪽으로 갈수록 ±90°.
/// 나가는 쪽과 들어오는 쪽이 같은 방향으로 이어서 돌도록 부호를 맞춰요.
double flipAngle(double delta, {bool reverse = false}) {
  final a = delta.clamp(-1.0, 1.0) * math.pi;
  return reverse ? -a : a;
}

/// 넘김 효과 고르기 (설정 화면 · 뷰어 보기 설정 시트 공통)
class PageEffectPicker extends StatelessWidget {
  final PageTurnEffect value;
  final ValueChanged<PageTurnEffect> onChanged;

  /// 지금 모드에선 효과가 안 보일 때 안내 (예: 세로 스크롤)
  final String? hint;
  const PageEffectPicker(
      {super.key, required this.value, required this.onChanged, this.hint});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(hint == null ? '쪽 넘김 효과' : '쪽 넘김 효과 · $hint'),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final e in PageTurnEffect.values)
              ChoiceChip(
                key: Key('page-effect-${e.name}'),
                avatar: Icon(e.icon, size: 18),
                label: Text(e.label),
                tooltip: e.description,
                selected: value == e,
                onSelected: (_) => onChanged(e),
              ),
          ],
        ),
      ],
    );
  }
}
