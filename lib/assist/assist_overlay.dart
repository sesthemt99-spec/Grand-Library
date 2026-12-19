import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../reader/page_turn.dart';
import '../reader/reader_settings.dart';
import 'display_filter.dart';

/// 웹 뷰어와 이미지 뷰어 위에 공통으로 덮는 '눈 보호' 필터.
/// 터치는 통과시키므로 아래 화면 조작에 영향이 없어요.
class NightFilterOverlay extends StatelessWidget {
  const NightFilterOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    final s = ReaderSettings.instance;
    return ListenableBuilder(
      listenable: s,
      builder: (_, __) {
        if (s.nightFilter <= 0 && !s.warmFilter) return const SizedBox();
        return IgnorePointer(
          child: Stack(children: [
            if (s.warmth > 0) Container(color: warmthOverlay(s.warmth)),
            if (s.nightFilter > 0)
              Container(color: Colors.black.withValues(alpha: s.nightFilter)),
          ]),
        );
      },
    );
  }
}

/// 화면 꺼짐 방지: 이 위젯이 화면에 있는 동안만 켜 둡니다.
class KeepScreenOn extends StatefulWidget {
  final Widget child;
  const KeepScreenOn({super.key, required this.child});

  @override
  State<KeepScreenOn> createState() => _KeepScreenOnState();
}

class _KeepScreenOnState extends State<KeepScreenOn> {
  final s = ReaderSettings.instance;

  void _apply() => WakelockPlus.toggle(enable: s.keepScreenOn);

  @override
  void initState() {
    super.initState();
    _apply();
    s.addListener(_apply);
  }

  @override
  void dispose() {
    s.removeListener(_apply);
    WakelockPlus.disable();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 빠른 설정 시트: 뷰어 메뉴에서 열어 밝기 필터·자동 스크롤 속도를 바로 조절
/// 보기 설정 시트의 아래 여백(시트 기본 24 빼고):
/// 시스템 하단 영역(제스처 · 내비게이션 바) + 뷰어 하단 컨트롤 바가 보일 때 그 높이.
/// 바가 숨겨져 있으면 시스템 하단 영역만 남겨 빈 공간이 생기지 않게 해요.
double sheetBottomInset({
  required double viewPaddingBottom,
  required double bottomBarHeight,
  required bool bottomBarVisible,
}) =>
    viewPaddingBottom +
    (bottomBarVisible && bottomBarHeight > 0 ? bottomBarHeight : 0);

/// [bottomBarHeight]: 시트를 연 화면의 하단 컨트롤 바 높이 (시스템 하단 영역은 빼고).
/// 바가 숨겨져 있으면 0 또는 [bottomBarVisible] false.
Future<void> showQuickAssistSheet(BuildContext context,
    {bool showReaderOptions = false,
    bool showAutoTurn = false,
    double bottomBarHeight = 0,
    bool bottomBarVisible = true}) {
  final s = ReaderSettings.instance;
  return showModalBottomSheet(
    context: context,
    showDragHandle: true,
    // 낮은 화면(가로 폰 · 접힌 폴더블)에서도 시트 안이 스크롤돼 맨 아래까지 닿게,
    // 높이는 화면의 85%까지 (내용이 적으면 그만큼만)
    isScrollControlled: true,
    constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85, maxWidth: 640),
    builder: (_) => ListenableBuilder(
      listenable: s,
      builder: (context, __) => ListView(
        key: const Key('quick-assist-list'),
        shrinkWrap: true,
        padding: EdgeInsets.fromLTRB(
            16,
            0,
            16,
            24 +
                sheetBottomInset(
                  viewPaddingBottom: MediaQuery.viewPaddingOf(context).bottom,
                  bottomBarHeight: bottomBarHeight,
                  bottomBarVisible: bottomBarVisible,
                )),
        children: [
          Text('어둡게 ${(s.nightFilter * 100).round()}%'),
          Slider(
            value: s.nightFilter,
            max: 0.6,
            onChanged: (v) => s.update((s) => s.nightFilter = v),
          ),
          Text(
              '야간 색온도 (블루라이트 줄이기) ${s.warmth == 0 ? '끔' : '${(s.warmth * 100).round()}%'}'),
          Slider(
            value: s.warmth,
            onChanged: (v) => s.update((s) => s.warmth = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('화면 반전 (흰 바탕 ↔ 검은 바탕)'),
            value: s.invert,
            onChanged: (v) => s.update((s) => s.invert = v),
          ),
          Text('대비 ${(s.contrast * 100).round()}%'),
          Slider(
            value: s.contrast,
            min: 0.5,
            max: 1.5,
            divisions: 20,
            onChanged: (v) => s.update((s) => s.contrast = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('화면 꺼짐 방지'),
            value: s.keepScreenOn,
            onChanged: (v) => s.update((s) => s.keepScreenOn = v),
          ),
          Text('자동 스크롤 속도 ${s.autoScrollSpeed.round()} px/초'),
          Slider(
            value: s.autoScrollSpeed,
            min: 10,
            max: 400,
            onChanged: (v) => s.update((s) => s.autoScrollSpeed = v),
          ),
          if (showReaderOptions) ...[
            const Divider(),
            SegmentedButton<ReadMode>(
              segments: const [
                ButtonSegment(value: ReadMode.paged, label: Text('페이지')),
                ButtonSegment(value: ReadMode.vertical, label: Text('세로 스크롤')),
              ],
              selected: {s.mode},
              onSelectionChanged: (v) => s.update((s) => s.mode = v.first),
            ),
            const SizedBox(height: 8),
            SegmentedButton<ReadDirection>(
              segments: const [
                ButtonSegment(
                    value: ReadDirection.ltr, label: Text('왼→오 (웹툰·한국)')),
                ButtonSegment(
                    value: ReadDirection.rtl, label: Text('오→왼 (일본 만화)')),
              ],
              selected: {s.direction},
              onSelectionChanged: (v) => s.update((s) => s.direction = v.first),
            ),
            const SizedBox(height: 12),
            PageEffectPicker(
              value: s.pageEffect,
              onChanged: (e) => s.update((s) => s.pageEffect = e),
              hint: s.mode == ReadMode.paged ? null : '페이지 모드에서 쓰여요',
            ),
          ],
          if (showReaderOptions || showAutoTurn) ...[
            const Divider(),
            Text(showReaderOptions ? '자동 넘기기' : '자동 넘기기 (화면 높이만큼 아래/위로)'),
            const SizedBox(height: 6),
            SegmentedButton<AutoTurnDirection>(
              segments: const [
                ButtonSegment(
                    value: AutoTurnDirection.forward,
                    icon: Icon(Icons.skip_next),
                    label: Text('앞장 (다음 쪽)')),
                ButtonSegment(
                    value: AutoTurnDirection.backward,
                    icon: Icon(Icons.skip_previous),
                    label: Text('뒷장 (이전 쪽)')),
              ],
              selected: {s.autoTurnDirection},
              onSelectionChanged: (v) =>
                  s.update((s) => s.autoTurnDirection = v.first),
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final p in autoTurnPresets)
                ChoiceChip(
                  label: Text('$p초'),
                  selected: s.autoTurnSeconds == p,
                  onSelected: (_) => s.update((s) => s.autoTurnSeconds = p),
                ),
            ]),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('끝에 닿으면 반복'),
              value: s.autoTurnLoop,
              onChanged: (v) => s.update((s) => s.autoTurnLoop = v),
            ),
          ],
        ],
      ),
    ),
  );
}
