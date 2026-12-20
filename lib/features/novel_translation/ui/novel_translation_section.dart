import 'package:material_ui/material_ui.dart';

import '../../manga_translation/translation_settings.dart';
import '../novel_translation_queue.dart';
import '../novel_translation_settings.dart';

/// 뷰어에서만 쓰는 동작 (설정 화면에서는 없음)
class NovelTranslationActions {
  final VoidCallback onTranslateNow;
  final VoidCallback onRetranslateChapter;
  final void Function(bool bilingual) onExport;
  final VoidCallback onClearBook;
  final VoidCallback onClearAll;
  const NovelTranslationActions({
    required this.onTranslateNow,
    required this.onRetranslateChapter,
    required this.onExport,
    required this.onClearBook,
    required this.onClearAll,
  });
}

/// 보기 설정 시트의 '번역' 묶음: 켜기 · 모드 · 표시 · Wi-Fi 전용 · 요청 간격 · 용어집 · 카운터 · 동작
class NovelTranslationSection extends StatelessWidget {
  final NovelTranslationQueue? queue;
  final NovelTranslationActions? actions;
  final NovelTranslationSettings? settings;
  const NovelTranslationSection(
      {super.key, this.queue, this.actions, this.settings});

  @override
  Widget build(BuildContext context) {
    final s = settings ?? NovelTranslationSettings.instance;
    final ts = TranslationSettings.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([s, ts, if (queue != null) queue!]),
      builder: (context, _) {
        final hasKey = ts.geminiApiKey.isNotEmpty;
        final q = queue;
        return Column(
          key: const Key('nt-section'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Divider(height: 24),
            SwitchListTile(
              key: const Key('nt-enabled'),
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.translate_rounded),
              title: const Text('소설 번역 (Gemini)'),
              subtitle: Text(hasKey
                  ? '모델 ${ts.geminiModel} · 원본 파일은 바꾸지 않고 화면에서만 바꿔 보여요'
                  : 'Gemini API 키가 없어요 — 설정 > 만화 번역에서 키를 넣어 주세요'),
              value: s.enabled,
              onChanged: (v) => s.update((x) => x.enabled = v),
            ),
            if (s.enabled) ...[
              const SizedBox(height: 4),
              SegmentedButton<NovelTranslateMode>(
                key: const Key('nt-mode'),
                segments: [
                  for (final m in NovelTranslateMode.values)
                    ButtonSegment(
                        value: m,
                        label: Text(
                            m == NovelTranslateMode.realtime
                                ? '실시간 (현재 쪽 우선)'
                                : '백그라운드 완료 후',
                            key: Key('nt-mode-${m.name}'))),
                ],
                selected: {s.mode},
                onSelectionChanged: (v) => s.update((x) => x.mode = v.first),
              ),
              const SizedBox(height: 8),
              SegmentedButton<NovelTranslateDisplay>(
                key: const Key('nt-display'),
                segments: [
                  for (final d in NovelTranslateDisplay.values)
                    ButtonSegment(
                        value: d,
                        label: Text(d.label, key: Key('nt-display-${d.name}'))),
                ],
                selected: {s.display},
                onSelectionChanged: (v) => s.update((x) => x.display = v.first),
              ),
              SwitchListTile(
                key: const Key('nt-wifi-only'),
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.wifi_rounded),
                title: const Text('Wi-Fi에서만 번역'),
                subtitle: const Text('모바일 데이터면 자동으로 일시정지해요'),
                value: s.wifiOnly,
                onChanged: (v) => s.update((x) => x.wifiOnly = v),
              ),
              Row(children: [
                const Expanded(child: Text('요청 간격')),
                Text('${(s.requestDelayMs / 1000).toStringAsFixed(0)}초'),
              ]),
              Slider(
                key: const Key('nt-delay'),
                value: (s.requestDelayMs / 1000).clamp(1, 20).toDouble(),
                min: 1,
                max: 20,
                divisions: 19,
                onChanged: (v) =>
                    s.update((x) => x.requestDelayMs = (v * 1000).round()),
              ),
              ListTile(
                key: const Key('nt-glossary'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.menu_book_outlined),
                title: const Text('고유명사 용어집'),
                subtitle: Text(s.glossary.isEmpty
                    ? '없음 — "원문 = 번역" 한 줄씩'
                    : '${s.glossary.length}개 (바꾸면 새로 번역해요)'),
                onTap: () => _editGlossary(context, s),
              ),
              if (q != null)
                Text(
                  '이번 세션 요청 ${q.sessionRequests}회 · 토큰 약 ${q.sessionTokens} / '
                  '오늘 요청 ${q.dailyRequests}회 · 토큰 약 ${q.dailyTokens}',
                  key: const Key('nt-counters'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              if (actions != null) ...[
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  FilledButton.tonalIcon(
                    key: const Key('nt-now'),
                    onPressed: actions!.onTranslateNow,
                    icon: const Icon(Icons.bolt_rounded),
                    label: const Text('지금 이 쪽만 즉시 번역'),
                  ),
                  OutlinedButton.icon(
                    key: const Key('nt-retranslate-chapter'),
                    onPressed: actions!.onRetranslateChapter,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('이 화 다시 번역'),
                  ),
                  OutlinedButton.icon(
                    key: const Key('nt-export-txt'),
                    onPressed: () => actions!.onExport(false),
                    icon: const Icon(Icons.file_download_outlined),
                    label: const Text('번역본 TXT'),
                  ),
                  OutlinedButton.icon(
                    key: const Key('nt-export-bilingual'),
                    onPressed: () => actions!.onExport(true),
                    icon: const Icon(Icons.subject_rounded),
                    label: const Text('병기 TXT'),
                  ),
                  TextButton.icon(
                    key: const Key('nt-clear-book'),
                    onPressed: actions!.onClearBook,
                    icon: const Icon(Icons.delete_outline_rounded),
                    label: const Text('이 책 번역 비우기'),
                  ),
                  TextButton.icon(
                    key: const Key('nt-clear-all'),
                    onPressed: actions!.onClearAll,
                    icon: const Icon(Icons.delete_sweep_outlined),
                    label: const Text('소설 번역 캐시 전체 비우기'),
                  ),
                ]),
              ],
            ],
          ],
        );
      },
    );
  }

  Future<void> _editGlossary(
      BuildContext context, NovelTranslationSettings s) async {
    final c = TextEditingController(text: s.glossaryText);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('고유명사 용어집'),
        content: TextField(
          key: const Key('nt-glossary-field'),
          controller: c,
          minLines: 5,
          maxLines: 12,
          decoration: const InputDecoration(
              hintText: 'アリス = 앨리스\nKing\'s Landing = 킹스랜딩'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('취소')),
          FilledButton(
              key: const Key('nt-glossary-save'),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('저장')),
        ],
      ),
    );
    if (ok == true) {
      final g = NovelTranslationSettings.parseGlossary(c.text);
      await s.update((x) => x
        ..glossary.clear()
        ..glossary.addAll(g));
    }
    c.dispose();
  }
}
