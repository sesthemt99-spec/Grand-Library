import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../../reader/library_screen.dart' show directoryUriToPath;
import '../drive_remote_adapter.dart';
import '../gemini_translator.dart';
import '../manga_sync_service.dart';
import '../ondemand_translator.dart';
import '../translation_log.dart';
import '../translation_settings.dart';

/// 설정 > 읽기 · 뷰어 > 만화 번역
class TranslationSettingsPage extends StatefulWidget {
  final TranslationSettings? settings;

  /// 테스트용: 넘기지 않으면 지금 설정의 엔진
  final OnDemandTranslator? translator;
  final Future<String> Function()? cacheRoot;
  const TranslationSettingsPage({
    super.key,
    this.settings,
    this.translator,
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
  // Gemini 키는 Drive 키와 따로 (붙여 넣은 공백 · 줄바꿈은 지워서 저장)
  late final _gemKey = TextEditingController(text: t.geminiApiKey);
  late final _gemModel = TextEditingController(text: t.geminiModel);
  bool _hideGemKey = true;

  OnDemandTranslator get _engine => widget.translator ?? t.buildTranslator();

  @override
  void dispose() {
    _folder.dispose();
    _key.dispose();
    _gemKey.dispose();
    _gemModel.dispose();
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
            if (t.source != TranslationSourceKind.none)
              SwitchListTile(
                key: const Key('mt-settings-remote'),
                secondary: const Icon(Icons.cloud_sync_outlined),
                title: const Text('Google Drive 연동'),
                subtitle: const Text('끄면 원격을 부르지 않고 저장된 번역만 써요 (폴더 · 키는 그대로)'),
                value: t.remoteEnabled,
                onChanged: (v) => t.update((s) => s.remoteEnabled = v),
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
            ListTile(
              title: const Text('그림 위 표시 방식'),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SegmentedButton<TranslationOverlayMode>(
                  key: const Key('mt-overlay-mode'),
                  showSelectedIcon: false,
                  segments: [
                    for (final m in TranslationOverlayMode.values)
                      ButtonSegment(value: m, label: Text(m.label)),
                  ],
                  selected: {t.overlayMode},
                  onSelectionChanged: (v) =>
                      t.update((s) => s.overlayMode = v.first),
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('말풍선 위치(box)가 없는 쪽은 자동으로 하단 자막 패널로 보여요. '
                  '말풍선 칩을 누르면 원문 ↔ 번역, 길게 누르면 전체 보기'),
            ),
            SwitchListTile(
              key: const Key('mt-settings-ondemand'),
              secondary: const Icon(Icons.bolt),
              title: const Text('실시간 보조 번역 (1장씩 수동)'),
              subtitle: Text('확정 번역이 없는 쪽만, 버튼을 누를 때 1장 요청해요 · '
                  '결과는 "실시간 · 미확정"으로 표시하고 기기에만 저장 · '
                  '엔진: ${_engine.label}'),
              value: t.onDemand,
              onChanged: (v) => t.update((s) => s.onDemand = v),
            ),
            ListTile(
              title: const Text('실시간 엔진'),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SegmentedButton<OnDemandEngine>(
                  key: const Key('mt-engine'),
                  showSelectedIcon: false,
                  segments: [
                    for (final e in OnDemandEngine.values)
                      ButtonSegment(value: e, label: Text(e.label)),
                  ],
                  selected: {t.engine},
                  onSelectionChanged: (v) => t.update((s) {
                    s.engine = v.first;
                    s.enableOnDemandIfReady();
                  }),
                ),
              ),
            ),
            if (t.engine == OnDemandEngine.gemini) ...[
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: TextField(
                  key: const Key('mt-gemini-key'),
                  controller: _gemKey,
                  obscureText: _hideGemKey,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: 'Gemini API 키 (Google AI Studio)',
                    helperText: 'Drive API 키와 따로, 이 기기에만 저장돼요 (백업 제외)',
                    suffixIcon: IconButton(
                      icon: Icon(_hideGemKey
                          ? Icons.visibility
                          : Icons.visibility_off),
                      onPressed: () =>
                          setState(() => _hideGemKey = !_hideGemKey),
                    ),
                  ),
                  onChanged: (v) => t.update((s) {
                    final wasEmpty = s.geminiApiKey.isEmpty;
                    s.geminiApiKey = cleanApiKey(v);
                    if (wasEmpty) s.enableOnDemandIfReady();
                  }),
                ),
              ),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: TextField(
                  key: const Key('mt-gemini-model'),
                  controller: _gemModel,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: '모델 ID (Flash · Flash-Lite 계열)',
                    errorText: isValidGeminiModel(_gemModel.text.trim())
                        ? null
                        : '글자 · 숫자 · . _ - 만 쓸 수 있어요',
                  ),
                  onChanged: (v) {
                    if (isValidGeminiModel(v.trim())) {
                      t.update((s) => s.geminiModel = v.trim());
                    } else {
                      setState(() {});
                    }
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Wrap(spacing: 6, children: [
                  for (final m in geminiModelSuggestions)
                    ActionChip(
                      label: Text(m),
                      onPressed: () {
                        _gemModel.text = m;
                        t.update((s) => s.geminiModel = m);
                      },
                    ),
                ]),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Text(
                  '누른 쪽의 그림 1장이 Google Gemini API로 전송돼요. '
                  '무료 등급은 분당 · 하루 요청 수가 적어서 1장씩만 보내고, '
                  '제한(429)에 걸리면 알려 준 시간만큼 쉬어요.',
                ),
              ),
            ],
            ListenableBuilder(
              listenable: TranslationLog.instance,
              builder: (context, _) {
                final log = TranslationLog.instance.entries.reversed.toList();
                return ExpansionTile(
                  key: const Key('mt-log'),
                  leading: const Icon(Icons.receipt_long_outlined),
                  title: const Text('최근 번역 기록 (진단)'),
                  subtitle: Text(
                      log.isEmpty
                          ? '아직 없어요'
                          : '${log.length}개 · 마지막: ${log.first.message}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  children: [
                    for (final e in log.take(30))
                      ListTile(
                        dense: true,
                        leading: Icon(
                            e.isError ? Icons.error_outline : Icons.check,
                            size: 18,
                            color: e.isError
                                ? Theme.of(context).colorScheme.error
                                : null),
                        title: Text(e.message),
                        subtitle: Text('${e.timeLabel} · ${e.tag}'),
                      ),
                    if (log.isNotEmpty)
                      TextButton(
                        onPressed: TranslationLog.instance.clear,
                        child: const Text('기록 지우기'),
                      ),
                  ],
                );
              },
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
