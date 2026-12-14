import 'package:material_ui/material_ui.dart';

import '../app_info.dart';

/// 앱 정보: 아이콘 · 이름 · 버전 · 제작자, 그 아래 패치노트 (최신 버전은 펼쳐서)
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('앱 정보')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            children: [
              Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: Image.asset('branding/icon-512.png',
                      key: const Key('about-icon'),
                      width: 96,
                      height: 96,
                      errorBuilder: (_, __, ___) => Icon(
                          Icons.local_library_outlined,
                          size: 96,
                          color: cs.primary)),
                ),
              ),
              const SizedBox(height: 12),
              Text(appFullName,
                  textAlign: TextAlign.center, style: tt.titleLarge),
              const SizedBox(height: 4),
              Text('버전 $appVersionLabel',
                  key: const Key('about-version'),
                  textAlign: TextAlign.center,
                  style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
              const SizedBox(height: 2),
              Text(appCredit,
                  key: const Key('about-author'),
                  textAlign: TextAlign.center,
                  style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
              const SizedBox(height: 20),
              Text('패치노트', style: tt.titleMedium),
              const SizedBox(height: 6),
              for (final (i, n) in patchNotes.indexed)
                PatchNoteCard(note: n, initiallyExpanded: i == 0),
              const SizedBox(height: 12),
              Center(
                child: TextButton.icon(
                  icon: const Icon(Icons.description_outlined),
                  label: const Text('오픈소스 라이선스'),
                  onPressed: () => showLicensePage(
                    context: context,
                    applicationName: appName,
                    applicationVersion: appVersionLabel,
                    applicationLegalese: appCredit,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 패치노트 한 버전 (접고 펼치기)
class PatchNoteCard extends StatelessWidget {
  final PatchNote note;
  final bool initiallyExpanded;
  const PatchNoteCard(
      {super.key, required this.note, this.initiallyExpanded = false});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final current = note.version == appVersion;
    return Card(
      key: Key('patch-${note.version}'),
      elevation: 0,
      color: cs.surfaceContainerLow,
      margin: const EdgeInsets.symmetric(vertical: 4),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        initiallyExpanded: initiallyExpanded,
        shape: const Border(),
        title: Text('v${note.version} · ${note.title}'),
        subtitle: current ? const Text('지금 버전') : null,
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final item in note.items)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('•  '),
                Expanded(child: Text(item)),
              ]),
            ),
        ],
      ),
    );
  }
}
