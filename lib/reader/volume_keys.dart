import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'reader_settings.dart';

/// 볼륨 키 동작 (이미지 뷰어 · 소설 리더)
///
/// [system]이면 키를 앱이 받지 않고 그대로 넘겨 기기 음량이 바뀌어요 (기본).
/// 다른 동작이면 앱이 키를 '처리함'으로 돌려줘서 음량은 바뀌지 않아요 —
/// 그래서 넘기기와 음량 조절이 서로 부딪히지 않아요.
enum VolumeKeyAction {
  system('기기 음량 (그대로)'),
  prevPage('이전 쪽'),
  nextPage('다음 쪽'),
  prevChapter('이전 화 · 이전 권'),
  nextChapter('다음 화 · 다음 권');

  final String label;
  const VolumeKeyAction(this.label);

  static VolumeKeyAction parse(String? s, VolumeKeyAction fallback) =>
      VolumeKeyAction.values.where((e) => e.name == s).firstOrNull ?? fallback;
}

/// 볼륨 키 매핑 프리셋
enum VolumeKeyPreset {
  off('끔 (기기 음량)', VolumeKeyAction.system, VolumeKeyAction.system),
  pages('위 = 이전 쪽 · 아래 = 다음 쪽', VolumeKeyAction.prevPage,
      VolumeKeyAction.nextPage),
  pagesReversed('위 = 다음 쪽 · 아래 = 이전 쪽', VolumeKeyAction.nextPage,
      VolumeKeyAction.prevPage),
  chapters('위 = 이전 화/권 · 아래 = 다음 화/권', VolumeKeyAction.prevChapter,
      VolumeKeyAction.nextChapter);

  final String label;
  final VolumeKeyAction up;
  final VolumeKeyAction down;
  const VolumeKeyPreset(this.label, this.up, this.down);

  /// 지금 매핑이 어느 프리셋과 같은지 (직접 고른 조합이면 null)
  static VolumeKeyPreset? of(VolumeKeyAction up, VolumeKeyAction down) =>
      VolumeKeyPreset.values
          .where((p) => p.up == up && p.down == down)
          .firstOrNull;
}

/// 이 키 이벤트가 볼륨 키면 설정된 동작 (볼륨 키가 아니면 null)
VolumeKeyAction? volumeKeyAction(KeyEvent e, ReaderSettings s) {
  if (e.logicalKey == LogicalKeyboardKey.audioVolumeUp) return s.volumeUp;
  if (e.logicalKey == LogicalKeyboardKey.audioVolumeDown) return s.volumeDown;
  return null;
}

/// 리더 화면을 감싸 볼륨 키를 받아요. 포커스는 가져가지 않고 아래 위젯의 키 이벤트만 봐요.
class VolumeKeyHandler extends StatelessWidget {
  final Widget child;

  /// 동작별 실행 (없는 동작은 '처리 안 함' → 기기 음량)
  final Map<VolumeKeyAction, VoidCallback> actions;
  const VolumeKeyHandler(
      {super.key, required this.child, required this.actions});

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (node, e) {
          final a = volumeKeyAction(e, ReaderSettings.instance);
          if (a == null || a == VolumeKeyAction.system) {
            return KeyEventResult.ignored;
          }
          final run = actions[a];
          if (run == null) return KeyEventResult.ignored;
          // 누를 때 · 길게 누르는 동안 실행, 뗄 때는 삼키기만 (음량 UI가 뜨지 않게)
          if (e is KeyDownEvent || e is KeyRepeatEvent) run();
          return KeyEventResult.handled;
        },
        child: child,
      );
}
