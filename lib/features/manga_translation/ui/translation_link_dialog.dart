import 'package:material_ui/material_ui.dart';

import '../models.dart';
import '../translation_settings.dart';

/// 경로 · 이름으로 시리즈/화를 알아보지 못한 책을 직접 연결해요
Future<ChapterRef?> showChapterLinkDialog(
  BuildContext context, {
  required String bookPath,
  required String title,
  TranslationSettings? settings,
}) async {
  final t = settings ?? TranslationSettings.instance;
  final current = t.refFor(bookPath, title);
  final series = TextEditingController(text: current?.series ?? '');
  final chapter =
      TextEditingController(text: current?.chapter.toString() ?? '');
  final ref = await showDialog<ChapterRef>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('번역 연결'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('MangaTranslate/<시리즈>/<N화> 폴더와 이 책을 이어요',
            style: Theme.of(ctx).textTheme.bodySmall),
        TextField(
          key: const Key('mt-link-series'),
          controller: series,
          decoration: const InputDecoration(labelText: '시리즈 (폴더 이름)'),
        ),
        TextField(
          key: const Key('mt-link-chapter'),
          controller: chapter,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: '화 번호', suffixText: '화'),
        ),
      ]),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
        FilledButton(
          key: const Key('mt-link-save'),
          onPressed: () {
            final s = series.text.trim();
            final c = int.tryParse(chapter.text.trim());
            if (s.isEmpty || s.contains('/') || c == null || c < 0) return;
            Navigator.pop(ctx, ChapterRef(s, c));
          },
          child: const Text('연결'),
        ),
      ],
    ),
  );
  // 컨트롤러는 닫히는 애니메이션이 끝날 때까지 쓰여서 여기서 dispose하지 않아요
  if (ref != null) await t.update((s) => s.links[bookPath] = ref);
  return ref;
}
