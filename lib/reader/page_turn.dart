import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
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

  /// 버튼 · 키보드 · 탭으로 넘길 때 거의 멈출 때까지 걸리는 시간 (없음 = 0).
  /// 실제 움직임은 이 시간에 맞춘 스프링이라 시작은 부드럽게 붙고 끝은 천천히 안착해요.
  Duration get duration => switch (this) {
        none => Duration.zero,
        slide => const Duration(milliseconds: 340),
        fade => const Duration(milliseconds: 320),
        flip => const Duration(milliseconds: 460), // 3D는 무게감 있게 조금 길게
      };

  /// 넘김에 쓰는 스프링: 임계 감쇠(튀지 않음). ω = 7 / 안착 시간이면
  /// 안착 시간에 남은 거리가 1% 아래로 줄어요. 지금 위치 · 속도에서 바로 이어 가므로
  /// 연타 · 휠 연속 입력에도 속도가 끊기거나 튀지 않아요.
  SpringDescription get spring => springForSettle(
      this == none ? const Duration(milliseconds: 200) : duration);

  /// 손가락을 뗀 뒤 남은 구간이 가장 빠를 때의 안착 시간 (빠른 튕김의 상한).
  /// 느린 손놀림은 손가락 속도에 맞춰 더 부드럽게 (PageTurnPhysics)
  Duration get dragSettle => Duration(
      milliseconds:
          (this == none ? 200 : duration.inMilliseconds * 0.85).round());

  /// [dragSettle]에 맞춘 가장 센 손 뗀 뒤 스프링
  SpringDescription get dragSpring => springForSettle(dragSettle);

  static PageTurnEffect parse(String? name,
          {PageTurnEffect fallback = slide}) =>
      values.where((e) => e.name == name).firstOrNull ?? fallback;
}

/// 기기의 '애니메이션 줄이기'가 켜져 있으면 효과 없이 바로 넘겨요
PageTurnEffect effectFor(BuildContext context, PageTurnEffect e) =>
    MediaQuery.maybeDisableAnimationsOf(context) ?? false
        ? PageTurnEffect.none
        : e;

/// 안착 시간 [settle]에 맞춘 임계 감쇠 스프링 (질량 1)
SpringDescription springForSettle(Duration settle) {
  final t = math.max(settle.inMicroseconds, 1000) / 1e6;
  final w = 7.0 / t;
  return SpringDescription(mass: 1, stiffness: w * w, damping: 2 * w);
}

/// PageView 물리: 손가락을 떼면 손가락 속도 그대로 효과에 맞춘 스프링으로 안착.
/// (기본 PageScrollPhysics의 쪽 고르기 규칙은 그대로)
class PageTurnPhysics extends PageScrollPhysics {
  final PageTurnEffect effect;
  const PageTurnPhysics(this.effect, {super.parent});

  @override
  PageTurnPhysics applyTo(ScrollPhysics? ancestor) =>
      PageTurnPhysics(effect, parent: buildParent(ancestor));

  @override
  SpringDescription get spring => effect.dragSpring;

  /// 손을 뗀 뒤 남은 구간.
  /// - 착지 쪽은 PageView와 같은 규칙(손가락 속도 방향으로 반 쪽 기준)
  /// - 스프링 세기는 '손가락 속도를 거의 그대로 이어 받아 점점 감속'하도록 남은 거리와
  ///   속도로 정해요 (임계 감쇠에서 처음 가속도 ≈ 0이 되는 ω = 2v/거리).
  ///   너무 느리거나(0.5초 넘게 걸림) 너무 세지 않게(효과의 안착 시간) 범위를 둬요.
  /// - 첫 프레임에 제자리에 서지 않게 한 프레임 앞에서 시작
  @override
  Simulation? createBallisticSimulation(
      ScrollMetrics position, double velocity) {
    final vp = position.viewportDimension;
    if (vp <= 0 ||
        position.pixels < position.minScrollExtent ||
        position.pixels > position.maxScrollExtent) {
      return super.createBallisticSimulation(position, velocity);
    }
    final tol = toleranceFor(position);
    final landing =
        predictLanding(position.pixels / vp, velocity, tolerance: tol.velocity);
    final target = (landing * vp)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    if ((target - position.pixels).abs() < turnTolerance.distance) return null;
    final dist = (target - position.pixels).abs();
    final toward = velocity * (target > position.pixels ? 1 : -1);
    final wMax = 7.0 / (effect.dragSettle.inMicroseconds / 1e6);
    const wMin = 7.0 / 0.5;
    final w = (toward > 0 ? 2 * toward / dist : 0.0).clamp(wMin, wMax);
    return LeadSimulation(
        ScrollSpringSimulation(
            SpringDescription(mass: 1, stiffness: w * w, damping: 2 * w),
            position.pixels,
            target,
            velocity,
            tolerance: turnTolerance),
        lead: _frameLead);
  }
}

/// 넘김 스프링의 허용 오차: 0.25px · 4px/s 안이면 도착 (거의 보이지 않는 마지막 맞춤)
const Tolerance turnTolerance = Tolerance(distance: 0.25, velocity: 4);

/// 새 애니메이션은 첫 틱이 '0초'라 한 프레임 제자리에 서요. 연타 · 휠로 목표를 바꿀 때
/// 그 한 프레임이 멈칫으로 보이지 않게 한 프레임(1/60초) 앞에서 시작해요.
const double _frameLead = 1 / 60;

/// 시뮬레이션을 [lead]초 앞당겨 쓰기
class LeadSimulation extends Simulation {
  final Simulation inner;
  final double lead;
  LeadSimulation(this.inner, {required this.lead})
      : super(tolerance: inner.tolerance);

  @override
  double x(double time) => inner.x(time + lead);
  @override
  double dx(double time) => inner.dx(time + lead);
  @override
  bool isDone(double time) => inner.isDone(time + lead);
}

/// 손을 뗀 순간의 위치 · 속도로, PageView가 어느 쪽에 멈출지 (PageScrollPhysics와 같은 규칙)
int predictLanding(double page, double velocity, {double tolerance = 1}) {
  var p = page;
  if (velocity < -tolerance) {
    p -= 0.5;
  } else if (velocity > tolerance) {
    p += 0.5;
  }
  return p.round();
}

/// 버튼 · 키보드 · 탭 · 휠로 쪽을 넘길 때 쓰는 도우미.
///
/// 부드럽고 끊김 없게:
/// - 넘김은 '지금 위치 + 지금 속도'에서 시작하는 임계 감쇠 스프링이에요. 애니메이션 중에
///   또 누르면 목표만 바뀌고 속도는 그대로 이어져서 덜컥거리거나 속도가 튀지 않아요.
/// - 목표 쪽([target])을 따로 들고 있어서 연타가 씹히지 않아요 (누른 만큼 정확히).
/// - 아주 멀리 가면(End · 목차 등) 목표 바로 앞까지 즉시 옮긴 뒤 마지막 한 칸만 움직여요.
/// - 넘기는 도중 화면을 눌러(탭) 멈춰도 다음 프레임에 목표로 마저 가고,
///   손가락으로 '끌면' 그때부터는 손가락을 따라가요.
/// PageView를 [handleScroll]을 부르는 NotificationListener로 감싸 주세요.
class PageTurner {
  final PageController pager;
  PageTurner(this.pager);

  int? _target;
  bool _animating = false;
  bool _retrying = false;
  int _gen = 0;
  PageTurnEffect _effect = PageTurnEffect.slide;
  int _count = 0;

  /// 손가락으로 끌다 놓은 순간 (위치 · 속도 px/s). 2장씩 넘기기에서 이어 넘길 때 씀.
  void Function(double page, double velocity)? onRelease;
  bool _dragging = false;

  // ---------- 속도 추적 (스크롤 알림으로) ----------
  double _velocity = 0; // px/s, 스크롤 방향(쪽 번호가 커지는 쪽이 +)
  Duration? _lastT;
  double? _lastPx;

  /// 지금 움직이는 속도 (px/s). 멈춰 있으면 0.
  double get velocity => _velocity;

  /// 마지막 프레임 시각 (테스트의 가짜 시계에서도 맞게 흘러요)
  static Duration _frameTime() =>
      SchedulerBinding.instance.currentFrameTimeStamp;

  void _track(ScrollNotification n) {
    if (n is ScrollStartNotification) {
      _lastT = null;
      _lastPx = n.metrics.pixels;
    } else if (n is ScrollUpdateNotification) {
      Duration t;
      try {
        t = _frameTime();
      } catch (_) {
        return;
      }
      final px = n.metrics.pixels;
      final lt = _lastT, lp = _lastPx;
      if (lt != null && lp != null && t > lt) {
        final dt = (t - lt).inMicroseconds / 1e6;
        // 한 프레임 값이 튀지 않게 살짝 섞기
        _velocity = 0.6 * ((px - lp) / dt) + 0.4 * _velocity;
      }
      if (lt == null || t > lt) {
        _lastT = t;
        _lastPx = px;
      }
    } else if (n is ScrollEndNotification) {
      _velocity = 0;
      _lastT = null;
      _lastPx = null;
    }
  }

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
  /// [velocity]를 주면 그 속도(px/s)에서 시작해요 (없으면 지금 움직이는 속도).
  void go(int page, PageTurnEffect effect,
      {required int count, double? velocity}) {
    if (count <= 0) return;
    page = page.clamp(0, count - 1);
    if (!pager.hasClients || !pager.position.haveDimensions) {
      // 아직 자리 잡기 전(화면 크기가 막 바뀜 등): 버리지 말고 다음 프레임에 한 번 더
      if (!_retrying) {
        _retrying = true;
        final p = page;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _retrying = false;
          if (pager.hasClients && pager.position.haveDimensions) {
            go(p, effect, count: count, velocity: velocity);
          }
        });
      }
      return;
    }
    _effect = effect;
    _count = count;
    ++_gen;
    final pos = pager.position;
    if (effect == PageTurnEffect.none || _at(page)) {
      _target = null;
      _animating = false;
      if (!_at(page)) pager.jumpToPage(page);
      return;
    }
    // 목표를 먼저 정해야 아래 즉시 이동 때 나오는 onPageChanged(중간 쪽)를 무시할 수 있어요
    _target = page;
    var v = velocity ?? _velocity;
    // 아주 멀면(3쪽 넘게) 목표 바로 앞까지 즉시 → 마지막 한 칸만 움직여요
    if ((page - _pos).abs() > 3) {
      pager.jumpToPage(page > _pos ? page - 1 : page + 1);
      v = 0;
    }
    if (pos is! ScrollPositionWithSingleContext) {
      pager.animateToPage(page,
          duration: effect.duration, curve: Curves.easeOutCubic);
      _animating = true;
      return;
    }
    final to = page * pos.viewportDimension;
    // 허용 오차를 좁혀 끝에서 1px씩 '툭' 맞춰지는 일 없이 끝까지 감속해 안착
    final sim = LeadSimulation(
        ScrollSpringSimulation(effect.spring, pos.pixels, to, v,
            tolerance: turnTolerance),
        lead: _frameLead);
    _animating = true;
    pos.beginActivity(
        BallisticScrollActivity(pos, sim, pos.context.vsync, false));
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

  /// PageView의 스크롤 알림. 속도를 재고, 손가락으로 끌면 넘김을 내려놓고,
  /// 탭으로 멈춘 넘김은 다음 프레임에 목표로 이어 가요.
  void handleScroll(ScrollNotification n) {
    _track(n);
    final dragging = (n is ScrollStartNotification && n.dragDetails != null) ||
        (n is ScrollUpdateNotification && n.dragDetails != null) ||
        n is OverscrollNotification && n.dragDetails != null;
    if (dragging) {
      _dragging = true;
      if (_target != null) {
        _gen++;
        _target = null;
        _animating = false;
      }
      return;
    }
    // 손을 뗐음: 남은 구간이 손가락 속도로 이어지는 첫 프레임 (또는 그대로 멈춤)
    if (_dragging &&
        (n is ScrollUpdateNotification || n is ScrollEndNotification)) {
      _dragging = false;
      final v = n is ScrollEndNotification ? 0.0 : _velocity;
      final page = _pos;
      final cb = onRelease;
      if (cb != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => cb(page, v));
      }
    }
    if (n is ScrollEndNotification) {
      _animating = false;
      if (_target == null) return;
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
      // smoothstep: 겹치기 시작 · 끝이 부드럽게
      return Opacity(opacity: 1 - a * a * (3 - 2 * a), child: child);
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
