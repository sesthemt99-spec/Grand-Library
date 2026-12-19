import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../../reader/library_screen.dart' show directoryUriToPath;
import '../drive_remote_adapter.dart';
import '../manga_sync_service.dart';
import '../ondemand_translator.dart';
import '../translation_settings.dart';

/// 설정 > 읽기 · 뷰어 > 만화 번역
class TranslationSettingsPage extends StatefulWidget {
  final TranslationSettings? settings;
  final OnDemandTranslator translator;
  final Future<String> Function()? cacheRoot;
  const TranslationSettingsPage({
    super.key,
    this.settings,
    this.translator = const UnconfiguredTranslator(),
    this.cacheRoot,
  });

  @override
  State<TranslationSettingsPage> createState() =>
      _TranslationSettingsPageState();
}

class _TranslationSettingsPageState extends State<TranslationSettingsPage> {
  late final TranslationSettings t =
      widget.settings ?? TranslationSettings.instance;
  late final _folder = TextEditingController(text: t.driveFolderId);
  late final _key = TextEditingController(text: t.driveApiKey);
  bool _hideKey = true;

  @override
  void dispose() {
    _folder.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _pickFolder() async {
    final uri = await FilePicker.pickDirectory();
    if (uri == null || !mounted) return;
    final path = directoryUriToPath(uri);
    if (path == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('이 위치는 열 수 없어요. 기기 저장공간에 동기화된 폴더를 골라 주세요.')));
      return;
    }
    await t.update((s) => s.localPath = path);
  }

  Future<void> _clearCache() async {
    final root = await (widget.cacheRoot ?? translationCacheRoot)();
    await MangaSyncService(source: const UnconfiguredSource(), cacheRoot: root)
        .clearCache();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('기기에 저장된 번역을 지웠어요. 원본 폴더는 그대로예요.')));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('만화 번역')),
        body: ListenableBuilder(
          listenable: t,
          builder: (context, _) => ListView(children: [
            const ListTile(
              leading: Icon(Icons.info_outline),
              title: Text('MangaTranslate 폴더의 확정 번역(out) · 용어집(meta)을 읽어 와요'),
              subtitle: Text('원본(raw)과 Drive 파일은 읽기만 해요. '
                  '번역은 이 기기의 앱 저장공간에만 저장돼요'),
            ),
            ListTile(
              title: const Text('번역 가져올 곳'),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SegmentedButton<TranslationSourceKind>(
                  key: const Key('mt-source'),
                  showSelectedIcon: false,
                  segments: [
                    for (final k in TranslationSourceKind.values)
                      ButtonSegment(value: k, label: Text(k.label)),
                  ],
                  selected: {t.source},
                  onSelectionChanged: (v) =>
                      t.update((s) => s.source = v.first),
                ),
              ),
            ),
            if (t.source == TranslationSourceKind.localFolder)
              ListTile(
                key: const Key('mt-local-folder'),
                leading: const Icon(Icons.folder_outlined),
                title: const Text('동기화 폴더'),
                subtitle: Text(t.localPath.isEmpty
                    ? 'Drive 데스크톱 · 동기화 앱이 내려 둔 MangaTranslate 폴더를 골라 주세요'
                    : t.localPath),
                trailing: const Icon(Icons.chevron_right),
                onTap: _pickFolder,
              ),
            if (t.source == TranslationSourceKind.driveApiKey) ...[
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: TextField(
                  key: const Key('mt-drive-folder'),
                  controller: _folder,
                  decoration: const InputDecoration(
                    labelText: 'MangaTranslate 폴더 주소 또는 ID',
                    helperText: '폴더가 "링크가 있는 모든 사용자"에게 공유돼 있어야 해요',
                  ),
                  onChanged: (v) => t.update(
                      (s) => s.driveFolderId = parseDriveFolderId(v) ?? ''),
                ),
              ),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: TextField(
                  key: const Key('mt-drive-key'),
                  controller: _key,
                  obscureText: _hideKey,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: 'Google API 키 (Drive API, 읽기 전용)',
                    helperText: '이 기기에만 저장되고 백업에는 들어가지 않아요',
                    suffixIcon: IconButton(
                      icon: Icon(
                          _hideKey ? Icons.visibility : Icons.visibility_off),
                      onPressed: () => setState(() => _hideKey = !_hideKey),
                    ),
                  ),
                  onChanged: (v) => t.update((s) => s.driveApiKey = v.trim()),
                ),
              ),
            ],
            const Divider(),
            SwitchListTile(
              key: const Key('mt-settings-overlay'),
              secondary: const Icon(Icons.subtitles_outlined),
              title: const Text('그림 위에 번역 보기'),
              subtitle: const Text('뷰어의 번역 버튼에서도 바로 켜고 끌 수 있어요'),
              value: t.overlay,
              onChanged: (v) => t.update((s) => s.overlay = v),
            ),
            SwitchListTile(
              key: const Key('mt-settings-ondemand'),
              secondary: const Icon(Icons.bolt),
              title: const Text('실시간 보조 번역 (1장씩 수동)'),
              subtitle: Text('확정 번역이 없는 쪽만, 버튼을 누를 때 1장 요청해요 · '
                  '결과는 "실시간 · 미확정"으로 표시하고 기기에만 저장 · '
                  '엔진: ${widget.translator.label}'),
              value: t.onDemand,
              onChanged: (v) => t.update((s) => s.onDemand = v),
            ),
            ListTile(
              key: const Key('mt-clear-cache'),
              leading: const Icon(Icons.delete_sweep_outlined),
              title: const Text('기기에 저장된 번역 지우기'),
              subtitle: const Text('앱 저장공간의 사본만 지워요 (원본 · Drive는 그대로)'),
              onTap: _clearCache,
            ),
            if (t.links.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.link_off),
                title: Text('수동 연결 ${t.links.length}개 지우기'),
                onTap: () => t.update((s) => s.links.clear()),
              ),
            const SizedBox(height: 24),
          ]),
        ),
      );
}
