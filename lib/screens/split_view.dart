import 'dart:ui' show DisplayFeature;

import 'package:material_ui/material_ui.dart';

import '../reader/display_presets.dart';

/// 넓은 화면 2단 보기 (태블릿 가로 · 폴더블 펼친 화면):
/// 왼쪽에 서재 · 북마크 목록을 고정하고, 오른쪽 칸 안에서 뷰어 · 리더를 열어요.

/// 2단으로 나눌 만큼 넓은 화면인지 (펼친 화면 · 태블릿 가로, 가로 720dp 이상)
bool splitViewAvailable(Size size, [List<DisplayFeature> features = const []]) {
  if (size.width < 720) return false;
  final p = classifyDisplay(size, features);
  return p == DisplayProfile.unfolded || p == DisplayProfile.tabletLandscape;
}

/// 왼쪽 목록 폭 (화면의 약 36%, 300 ~ 420)
double splitListWidth(double width) => (width * 0.36).clamp(300.0, 420.0);

/// 목록에서 연 화면을 오른쪽 칸으로 보내는 통로
class SplitDetailScope extends InheritedWidget {
  final GlobalKey<NavigatorState> navigatorKey;
  const SplitDetailScope(
      {super.key, required this.navigatorKey, required super.child});

  static SplitDetailScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SplitDetailScope>();

  /// 2단 보기 중이면 오른쪽 칸에(앞 화면은 닫고), 아니면 평소처럼 새 화면으로
  static Future<T?> push<T extends Object?>(
      BuildContext context, Route<T> route) {
    final nav = maybeOf(context)?.navigatorKey.currentState;
    if (nav != null) return nav.pushAndRemoveUntil(route, (r) => r.isFirst);
    return Navigator.of(context).push(route);
  }

  @override
  bool updateShouldNotify(SplitDetailScope old) =>
      old.navigatorKey != navigatorKey;
}

/// 오른쪽 칸: 칸 크기를 화면 크기로 알려 주는 작은 네비게이터 (리더가 칸 폭에 맞춰 그려요)
class SplitDetailPane extends StatefulWidget {
  final GlobalKey<NavigatorState> navigatorKey;
  const SplitDetailPane({super.key, required this.navigatorKey});

  @override
  State<SplitDetailPane> createState() => _SplitDetailPaneState();
}

class _SplitDetailPaneState extends State<SplitDetailPane> {
  late final _observer = _DepthObserver(() {
    if (mounted) setState(() {});
  });

  bool get _canPop => _observer.depth > 1;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return LayoutBuilder(builder: (context, c) {
      return NavigatorPopHandler(
        // 오른쪽 칸에 연 화면이 있으면 뒤로가기는 그 화면부터
        enabled: _canPop,
        onPopWithResult: (_) => widget.navigatorKey.currentState?.maybePop(),
        child: MediaQuery(
          data: mq.copyWith(
            size: c.biggest,
            // 접힘선 · 왼쪽 여백은 목록 쪽이라 이 칸에서는 없는 것으로
            displayFeatures: const [],
            padding: mq.padding.copyWith(left: 0),
            viewPadding: mq.viewPadding.copyWith(left: 0),
          ),
          child: ClipRect(
            child: Navigator(
              key: widget.navigatorKey,
              observers: [_observer],
              onGenerateRoute: (_) => PageRouteBuilder<void>(
                pageBuilder: (context, _, __) => const _SplitPlaceholder(),
              ),
            ),
          ),
        ),
      );
    });
  }
}

class _DepthObserver extends NavigatorObserver {
  final VoidCallback onChange;
  _DepthObserver(this.onChange);
  int depth = 0;

  void _changed() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => onChange());

  @override
  void didPush(Route route, Route? previousRoute) {
    depth++;
    _changed();
  }

  @override
  void didPop(Route route, Route? previousRoute) {
    depth--;
    _changed();
  }

  @override
  void didRemove(Route route, Route? previousRoute) {
    depth--;
    _changed();
  }

  @override
  void didReplace({Route? newRoute, Route? oldRoute}) => _changed();
}

class _SplitPlaceholder extends StatelessWidget {
  const _SplitPlaceholder();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ColoredBox(
      key: const Key('split-placeholder'),
      color: cs.surfaceContainerLowest,
      child: Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.vertical_split_outlined, size: 48, color: cs.outline),
          const SizedBox(height: 8),
          Text('왼쪽 목록에서 작품을 고르면 여기에서 열려요',
              style: TextStyle(color: cs.onSurfaceVariant)),
        ]),
      ),
    );
  }
}
