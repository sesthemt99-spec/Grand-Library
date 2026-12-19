import 'package:material_ui/material_ui.dart';

import '../translation_settings.dart';

/// 보기 설정 시트 맨 아래의 "번역 · API" 묶음.
/// 설정 화면 · 만화 번역 시트와 같은 [TranslationSettings]를 바꿔서 어디서 바꿔도 서로 맞춰져요.
/// API를 꺼도 저장된 폴더 · 키는 지우지 않고 호출만 멈춰요.
class TranslationQuickSection extends StatelessWidget {
  final TranslationSettings? settings;
  const TranslationQuickSection({super.key, this.settings});

  @override
  Widget build(BuildContext context) {
    final t = settings ?? TranslationSettings.instance;
    return ListenableBuilder(
      listenable: t,
      builder: (context, _) {
        final theme = Theme.of(context);
        final hasRemote = t.source != TranslationSourceKind.none;
        final hasKey = t.geminiApiKey.isNotEmpty;
        return Column(
          key: const Key('mt-quick-section'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Divider(),
            Text('번역 · API', style: theme.textTheme.titleSmall),
            SwitchListTile(
              key: const Key('mt-quick-overlay'),
              contentPadding: EdgeInsets.zero,
              title: const Text('그림 위에 번역 보기'),
              value: t.overlay,
              onChanged: (v) => t.update((s) => s.overlay = v),
            ),
            const Text('표시 방식'),
            const SizedBox(height: 6),
            SegmentedButton<TranslationOverlayMode>(
              key: const Key('mt-quick-mode'),
              showSelectedIcon: false,
              style: const ButtonStyle(visualDensity: VisualDensity.compact),
              segments: [
                for (final m in TranslationOverlayMode.values)
                  ButtonSegment(value: m, label: Text(m.label)),
              ],
              selected: {t.overlayMode},
              onSelectionChanged: (v) =>
                  t.update((s) => s.overlayMode = v.first),
            ),
            SwitchListTile(
              key: const Key('mt-quick-ondemand'),
              contentPadding: EdgeInsets.zero,
              title: const Text('실시간 보조 번역'),
              subtitle: const Text('확정 번역이 없는 쪽을 1장씩'),
              value: t.onDemand,
              onChanged: (v) => t.update((s) => s.onDemand = v),
            ),
            SwitchListTile(
              key: const Key('mt-quick-drive'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Google Drive 연동'),
              subtitle: Text(hasRemote
                  ? '${t.source.label} · 끄면 저장된 번역만 (설정은 그대로)'
                  : '설정 > 만화 번역에서 폴더를 정해 주세요'),
              value: hasRemote && t.remoteEnabled,
              onChanged: hasRemote
                  ? (v) => t.update((s) => s.remoteEnabled = v)
                  : null,
            ),
            SwitchListTile(
              key: const Key('mt-quick-gemini'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Gemini 실시간 API'),
              subtitle: Text(hasKey
                  ? '${t.geminiModel} · 끄면 호출만 멈춰요 (키는 그대로)'
                  : '설정 > 만화 번역에서 API 키를 넣어 주세요'),
              value: hasKey && t.geminiEnabled,
              onChanged: hasKey
                  ? (v) => t.update((s) => s.engine =
                      v ? OnDemandEngine.gemini : OnDemandEngine.none)
                  : null,
            ),
          ],
        );
      },
    );
  }
}
