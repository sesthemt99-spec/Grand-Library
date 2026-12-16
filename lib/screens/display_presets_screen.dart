import 'package:material_ui/material_ui.dart';

import '../reader/display_presets.dart';

IconData displayProfileIcon(DisplayProfile p) => switch (p) {
      DisplayProfile.cover => Icons.smartphone,
      DisplayProfile.phoneLandscape => Icons.stay_current_landscape,
      DisplayProfile.unfolded => Icons.menu_book_outlined,
      DisplayProfile.tabletPortrait => Icons.tablet_android,
      DisplayProfile.tabletLandscape => Icons.tablet,
    };

String presetSummary(TypographyPreset p) =>
    '${p.fontSize.round()}pt · 줄 간격 ${p.lineHeight.toStringAsFixed(2)} · '
    '좌우 ${p.horizontalMargin.round()} · 위아래 ${p.verticalMargin.round()}'
    '${p.filters ? ' · 어둡게 ${(p.dimming * 100).round()}% · 색온도 ${(p.warmth * 100).round()}%' : ''}'
    '${p.autoApply ? '' : ' · 자동 적용 끔'}';

/// 설정 > 소설 리더 > 화면별 글자 · 여백 (요약 한 줄, 누르면 자세히)
class DisplayPresetsTile extends StatelessWidget {
  const DisplayPresetsTile({super.key});

  @override
  Widget build(BuildContext context) {
    final dp = DisplayPresets.instance;
    return ListenableBuilder(
      listenable: dp,
      builder: (context, _) {
        final here = dp.active ??
            classifyDisplay(MediaQuery.sizeOf(context),
                MediaQuery.displayFeaturesOf(context));
        return ListTile(
          key: const Key('settings-display-presets'),
          leading: Icon(displayProfileIcon(here)),
          title: const Text('화면별 글자 · 여백 프리셋'),
          subtitle: Text(
              '지금 화면: ${here.label}\n${presetSummary(dp.presetFor(here))}'),
          isThreeLine: true,
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const DisplayPresetsScreen())),
        );
      },
    );
  }
}

/// 화면 형태별 프리셋 확인 · 조절 · 초기화
class DisplayPresetsScreen extends StatelessWidget {
  const DisplayPresetsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final dp = DisplayPresets.instance;
    return Scaffold(
      appBar: AppBar(
        title: const Text('화면별 글자 · 여백'),
        actions: [
          TextButton(
            key: const Key('display-presets-reset-all'),
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (c) => AlertDialog(
                  title: const Text('모두 기본값으로'),
                  content: const Text('모든 화면의 글자 크기 · 여백을 기본 프리셋으로 되돌려요.'),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(c, false),
                        child: const Text('취소')),
                    FilledButton(
                        onPressed: () => Navigator.pop(c, true),
                        child: const Text('되돌리기')),
                  ],
                ),
              );
              if (ok == true) dp.resetAll();
            },
            child: const Text('모두 초기화'),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: dp,
        builder: (context, _) {
          final here = dp.active ??
              classifyDisplay(MediaQuery.sizeOf(context),
                  MediaQuery.displayFeaturesOf(context));
          final order = [
            here,
            ...DisplayProfile.values.where((p) => p != here),
          ];
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
                    child: Text(
                      '화면을 돌리거나 폴더블을 접고 펴면 그 화면의 프리셋이 소설 리더에 자동으로 '
                      '적용돼요. 리더에서 글자 크기나 여백을 바꾸면 지금 화면 프리셋에 저장돼요.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  for (final p in order)
                    _PresetCard(profile: p, current: p == here),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PresetCard extends StatelessWidget {
  final DisplayProfile profile;
  final bool current;
  const _PresetCard({required this.profile, required this.current});

  @override
  Widget build(BuildContext context) {
    final dp = DisplayPresets.instance;
    final pr = dp.presetFor(profile);
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    void set(TypographyPreset Function(TypographyPreset) f) =>
        dp.update(profile, f);

    Widget slider(String label, String value, double v, double min, double max,
            int divisions, ValueChanged<double> onChanged, String key) =>
        Row(children: [
          SizedBox(width: 72, child: Text(label)),
          Expanded(
            child: Slider(
              key: Key('display-$key-${profile.name}'),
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

    return Card(
      key: Key('display-preset-${profile.name}'),
      color: current ? cs.primaryContainer.withValues(alpha: 0.35) : null,
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(displayProfileIcon(profile), color: cs.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Flexible(
                            child: Text(profile.label, style: tt.titleMedium)),
                        if (current) ...[
                          const SizedBox(width: 8),
                          Container(
                            key: Key('display-current-${profile.name}'),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                                color: cs.primary,
                                borderRadius: BorderRadius.circular(10)),
                            child: Text('지금 화면',
                                style: tt.labelSmall
                                    ?.copyWith(color: cs.onPrimary)),
                          ),
                        ],
                      ]),
                      Text(profile.description,
                          style: tt.bodySmall
                              ?.copyWith(color: cs.onSurfaceVariant)),
                    ]),
              ),
              TextButton(
                key: Key('display-reset-${profile.name}'),
                onPressed:
                    dp.isCustomized(profile) ? () => dp.reset(profile) : null,
                child: const Text('초기화'),
              ),
            ]),
            SwitchListTile(
              key: Key('display-auto-${profile.name}'),
              contentPadding: const EdgeInsets.only(left: 4, right: 4),
              dense: true,
              title: const Text('이 화면이 되면 자동 적용'),
              subtitle: const Text('끄면 화면이 바뀌어도 공통 글자 · 여백 그대로'),
              value: pr.autoApply,
              onChanged: (v) => set((p) => p.copyWith(autoApply: v)),
            ),
            slider('글자 크기', '${pr.fontSize.round()}', pr.fontSize, 14, 32, 18,
                (v) => set((p) => p.copyWith(fontSize: v)), 'font'),
            slider('줄 간격', pr.lineHeight.toStringAsFixed(2), pr.lineHeight, 1.2,
                2.4, 24, (v) => set((p) => p.copyWith(lineHeight: v)), 'line'),
            slider(
                '좌우 여백',
                '${pr.horizontalMargin.round()}',
                pr.horizontalMargin,
                8,
                64,
                56,
                (v) => set((p) => p.copyWith(horizontalMargin: v)),
                'hmargin'),
            slider(
                '위아래 여백',
                '${pr.verticalMargin.round()}',
                pr.verticalMargin,
                8,
                64,
                56,
                (v) => set((p) => p.copyWith(verticalMargin: v)),
                'vmargin'),
            // 화면별 밝기 · 블루라이트(색온도) 필터
            SwitchListTile(
              key: Key('display-filters-${profile.name}'),
              contentPadding: const EdgeInsets.only(left: 4, right: 4),
              dense: true,
              title: const Text('밝기 · 색온도도 이 화면 값으로'),
              subtitle: const Text('켜면 이 화면이 될 때 어둡게 · 블루라이트 필터를 바꾸고, '
                  '이 화면에서 바꾼 필터도 여기에 저장돼요'),
              value: pr.filters,
              onChanged: (v) => dp.setFilters(profile, v),
            ),
            if (pr.filters) ...[
              slider('어둡게', '${(pr.dimming * 100).round()}%', pr.dimming, 0,
                  0.6, 12, (v) => set((p) => p.copyWith(dimming: v)), 'dim'),
              slider('색온도', '${(pr.warmth * 100).round()}%', pr.warmth, 0, 1,
                  20, (v) => set((p) => p.copyWith(warmth: v)), 'warm'),
            ],
            // 미리보기 (실제 글자 크기 · 줄 간격 · 좌우 여백)
            Container(
              key: Key('display-preview-${profile.name}'),
              width: double.infinity,
              margin: const EdgeInsets.only(top: 4, right: 6),
              padding: EdgeInsets.symmetric(
                  horizontal: pr.horizontalMargin / 2,
                  vertical: pr.verticalMargin / 3),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                '책장을 넘기자 오래된 종이 냄새가 났다. 이 글자 크기와 줄 간격이 이 화면에서 쓰여요.',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: pr.fontSize, height: pr.lineHeight),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
