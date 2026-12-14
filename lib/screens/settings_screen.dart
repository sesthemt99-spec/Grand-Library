import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../novel/novel_reader_screen.dart';
import '../novel/novel_settings.dart';
import '../reader/library_store.dart';
import '../reader/page_turn.dart';

import '../reader/reader_settings.dart';
import '../reader/spread.dart';
import '../reader/tap_zones.dart';
import '../security/app_lock.dart';
import '../store.dart';
import '../web/adblock.dart';
import '../web/adblock_store.dart';
import 'adblock_rules_sheet.dart';

/// 모든 설정을 한 곳에 모은 화면
class SettingsScreen extends StatelessWidget {
  final AppStore store;
  const SettingsScreen({super.key, required this.store});

  @override
  Widget build(BuildContext context) {
    final s = ReaderSettings.instance;
    return Scaffold(
      appBar: AppBar(title: const Text('설정')),
      body: ListenableBuilder(
        listenable: Listenable.merge([s, store, LibraryStore.instance]),
        builder: (context, _) => ListView(children: [
          const _Header('화면'),
          ListTile(
            leading: const Icon(Icons.brightness_6_outlined),
            title: const Text('테마'),
            subtitle: Text(switch (store.themeMode) {
              ThemeMode.light => '라이트',
              ThemeMode.dark => '다크',
              ThemeMode.system => '시스템 설정 따르기',
            }),
            onTap: store.cycleTheme,
          ),
          SwitchListTile(
            secondary: const Icon(Icons.light_mode_outlined),
            title: const Text('화면 꺼짐 방지'),
            subtitle: const Text('뷰어를 보는 동안 화면이 꺼지지 않아요'),
            value: s.keepScreenOn,
            onChanged: (v) => s.update((s) => s.keepScreenOn = v),
          ),
          ListTile(
            leading: const Icon(Icons.dark_mode_outlined),
            title: Text('어둡게 필터 ${(s.nightFilter * 100).round()}%'),
            subtitle: Slider(
              value: s.nightFilter,
              max: 0.6,
              onChanged: (v) => s.update((s) => s.nightFilter = v),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.nightlight_outlined),
            title: Text('야간 색온도 (블루라이트 줄이기) '
                '${s.warmth == 0 ? '끔' : '${(s.warmth * 100).round()}%'}'),
            subtitle: Slider(
              value: s.warmth,
              onChanged: (v) => s.update((s) => s.warmth = v),
            ),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.invert_colors),
            title: const Text('화면 반전'),
            subtitle: const Text('흰 바탕을 검게. 웹 페이지의 그림·영상은 원래 색으로 둬요'),
            value: s.invert,
            onChanged: (v) => s.update((s) => s.invert = v),
          ),
          ListTile(
            leading: const Icon(Icons.contrast),
            title: Text('대비 ${(s.contrast * 100).round()}%'),
            subtitle: Slider(
              value: s.contrast,
              min: 0.5,
              max: 1.5,
              divisions: 20,
              onChanged: (v) => s.update((s) => s.contrast = v),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.speed),
            title: Text('자동 스크롤 속도 ${s.autoScrollSpeed.round()} px/초'),
            subtitle: Slider(
              value: s.autoScrollSpeed,
              min: 10,
              max: 400,
              onChanged: (v) => s.update((s) => s.autoScrollSpeed = v),
            ),
          ),
          const _Header('이미지 뷰어 (내 파일)'),
          ListTile(
            leading: const Icon(Icons.chrome_reader_mode_outlined),
            title: const Text('기본 보기 방식'),
            trailing: SegmentedButton<ReadMode>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: ReadMode.paged, label: Text('페이지')),
                ButtonSegment(value: ReadMode.vertical, label: Text('세로')),
              ],
              selected: {s.mode},
              onSelectionChanged: (v) => s.update((s) => s.mode = v.first),
            ),
          ),
          Padding(
            key: const Key('settings-image-page-effect'),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: PageEffectPicker(
              value: s.pageEffect,
              onChanged: (e) => s.update((s) => s.pageEffect = e),
              hint: '페이지 모드 · 2쪽 보기 (키보드 E로 바꾸기)',
            ),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.swap_horiz),
            title: const Text('오른쪽에서 왼쪽으로 넘기기'),
            subtitle: const Text('일본 만화처럼 읽을 때'),
            value: s.direction == ReadDirection.rtl,
            onChanged: (v) => s.update(
                (s) => s.direction = v ? ReadDirection.rtl : ReadDirection.ltr),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.touch_app_outlined),
            title: const Text('터치존 사용'),
            subtitle: const Text('끄면 화면 어디를 눌러도 메뉴만 보이기/숨기기'),
            value: s.tapZones,
            onChanged: (v) => s.update((s) => s.tapZones = v),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.numbers),
            title: const Text('쪽 번호 표시'),
            value: s.showPageNumber,
            onChanged: (v) => s.update((s) => s.showPageNumber = v),
          ),
          ListTile(
            leading: const Icon(Icons.zoom_in),
            title: Text('최대 확대 ${s.maxZoom.toStringAsFixed(1)}배'),
            subtitle: Slider(
              value: s.maxZoom,
              min: 2,
              max: 8,
              divisions: 12,
              onChanged: (v) => s.update((s) => s.maxZoom = v),
            ),
          ),
          const _Header('소설 리더 (TXT · EPUB · 웹소설 리더 모드)'),
          ListenableBuilder(
            listenable: NovelSettings.instance,
            builder: (context, _) {
              final n = NovelSettings.instance;
              return ListTile(
                key: const Key('settings-novel'),
                leading: const Icon(Icons.auto_stories_outlined),
                title: const Text('글자 · 줄 간격 · 여백 · 배경 · 넘김 방식'),
                subtitle: Text('${n.fontSize.round()}pt · 줄 간격 '
                    '${n.lineHeight.toStringAsFixed(1)} · ${n.theme.label} · '
                    '${n.flow.label} · ${n.pagesPerTurn}장씩 · '
                    '${n.pageEffect.label}${n.rtl ? ' · 오→왼' : ''}'),
                onTap: () => showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  showDragHandle: true,
                  builder: (_) => const NovelSettingsSheet(),
                ),
              );
            },
          ),
          ListenableBuilder(
            listenable: NovelSettings.instance,
            builder: (context, _) => SwitchListTile(
              key: const Key('settings-novel-two-page'),
              secondary: const Icon(Icons.looks_two_outlined),
              title: const Text('2장씩 넘기기'),
              subtitle: const Text('좌우 페이지 모드에서 탭 · 키 · 휠 · 밀기 한 번에 2쪽 '
                  '(끝 · 처음에선 거기서 멈춤, 리더에서 W). '
                  '태블릿 가로처럼 넓은 화면이면 양쪽 두 면이 펼쳐져요'),
              value: NovelSettings.instance.twoPageTurn,
              onChanged: (v) => NovelSettings.instance
                  .update((s) => s.pagesPerTurn = v ? 2 : 1),
            ),
          ),
          const _Header('가로 2쪽 보기 (이미지 뷰어 페이지 모드)'),
          ListTile(
            leading: const Icon(Icons.menu_book_outlined),
            title: const Text('펼침 보기'),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: SegmentedButton<SpreadMode>(
                showSelectedIcon: false,
                segments: [
                  for (final m in SpreadMode.values)
                    ButtonSegment(value: m, label: Text(m.label)),
                ],
                selected: {s.spreadMode},
                onSelectionChanged: (v) =>
                    s.update((s) => s.spreadMode = v.first),
              ),
            ),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.filter_1),
            title: const Text('표지(첫 쪽)는 혼자 보기'),
            subtitle: const Text('켜면 [표지] [2·3] [4·5] … 처럼 묶여 책을 펼친 모양이 돼요'),
            value: s.coverAlone,
            onChanged: (v) => s.update((s) => s.coverAlone = v),
          ),
          const ListTile(
            leading: Icon(Icons.swap_horiz),
            title: Text('작품별 읽기 방향'),
            subtitle: Text('뷰어 아래 쪽 표시 칩(또는 D 키)을 누르면 그 작품만 '
                '왼→오 / 오→왼이 바뀌고 저장돼요. 위의 "오른쪽에서 왼쪽으로 넘기기"는 기본값이에요.'),
          ),
          const _Header('터치존 (화면 누르는 곳마다 동작)'),
          _TapZoneEditor(settings: s),
          SwitchListTile(
            secondary: const Icon(Icons.compare_arrows),
            title: const Text('오→왼 읽기에서 왼쪽/오른쪽 바꾸기'),
            subtitle: const Text('일본 만화처럼 읽을 때 왼쪽을 누르면 다음 쪽'),
            value: s.swapZonesForRtl,
            onChanged: (v) => s.update((s) => s.swapZonesForRtl = v),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.public),
            title: const Text('웹 뷰어에서도 터치존 쓰기'),
            subtitle: const Text('링크·버튼·입력칸이 아닌 곳을 누를 때만 동작해요. '
                '다음/이전 쪽은 한 화면 아래/위로, 메뉴는 전체화면 전환'),
            value: s.webTapZones,
            onChanged: (v) => s.update((s) => s.webTapZones = v),
          ),
          const _Header('키보드 · 마우스'),
          SwitchListTile(
            secondary: const Icon(Icons.mouse_outlined),
            title: const Text('마우스 휠로 쪽 넘기기 (페이지 모드)'),
            subtitle: const Text('Ctrl+휠은 확대/축소, 마우스 뒤로/앞으로 버튼은 이전/다음'),
            value: s.wheelTurnsPages,
            onChanged: (v) => s.update((s) => s.wheelTurnsPages = v),
          ),
          const ListTile(
            leading: Icon(Icons.keyboard_outlined),
            title: Text('단축키'),
            subtitle: Text(
                '←/→ 쪽 넘기기 · ↑/↓ 조금 스크롤 · Space/PageDown 한 화면 아래(다음) · '
                'Shift+Space/PageUp 한 화면 위(이전) · Home/End 처음/끝 · +/−/0 확대 · '
                'M 메뉴 · A 자동 스크롤 · T 자동 넘기기 · R 넘기기 방향 · D 이 작품 읽기 방향 · '
                'Esc 닫기. 웹 뷰어: Alt+←/→ 사이트 안 이전/다음, F5 새로고침, F11 전체화면'),
          ),
          const _Header('자동 넘기기 (이미지 · 웹 뷰어)'),
          ListTile(
            leading: Icon(s.autoTurnDirection == AutoTurnDirection.forward
                ? Icons.skip_next
                : Icons.skip_previous),
            title: const Text('넘기는 방향'),
            trailing: SegmentedButton<AutoTurnDirection>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                    value: AutoTurnDirection.forward, label: Text('앞장 (다음)')),
                ButtonSegment(
                    value: AutoTurnDirection.backward, label: Text('뒷장 (이전)')),
              ],
              selected: {s.autoTurnDirection},
              onSelectionChanged: (v) =>
                  s.update((s) => s.autoTurnDirection = v.first),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.timer_outlined),
            title: Text('넘기기 간격 ${s.autoTurnSeconds}초'),
            subtitle: Wrap(spacing: 6, runSpacing: 6, children: [
              for (final p in autoTurnPresets)
                ChoiceChip(
                  label: Text('$p초'),
                  selected: s.autoTurnSeconds == p,
                  onSelected: (_) => s.update((s) => s.autoTurnSeconds = p),
                ),
            ]),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.repeat),
            title: const Text('끝에 닿으면 반복'),
            subtitle: Text(s.autoTurnLoop
                ? '앞장은 마지막 쪽 → 첫 쪽, 뒷장은 첫 쪽 → 마지막 쪽으로 이어서 넘겨요'
                : '앞장은 마지막 쪽, 뒷장은 첫 쪽에서 멈춰요'),
            value: s.autoTurnLoop,
            onChanged: (v) => s.update((s) => s.autoTurnLoop = v),
          ),
          const _Header('광고 차단 · 우회 (웹 뷰어)'),
          const _AdblockSettings(),
          const _Header('웹 뷰어'),
          SwitchListTile(
            secondary: const Icon(Icons.arrow_back),
            title: const Text('뒤로가기로 바로 닫기'),
            subtitle: Text(s.backClosesViewer
                ? '뒤로가기를 누르면 사이트 안 페이지를 되감지 않고 바로 목록으로 돌아가요. '
                    '사이트 안 뒤로는 위쪽 ← 버튼으로.'
                : '뒤로가기를 누르면 사이트 안에서 한 단계씩 뒤로 가고, 처음 페이지에서 닫혀요.'),
            value: s.backClosesViewer,
            onChanged: (v) => s.update((s) => s.backClosesViewer = v),
          ),
          const _Header('보안'),
          SwitchListTile(
            secondary: const Icon(Icons.lock_outline),
            title: const Text('앱 잠금 (PIN)'),
            subtitle: const Text('앱을 열거나 30초 이상 나갔다 오면 PIN을 물어요'),
            value: s.appLockEnabled,
            onChanged: (v) => v ? setupPin(context) : s.setPin(null),
          ),
          if (s.appLockEnabled)
            ListTile(
              leading: const SizedBox(),
              title: const Text('PIN 바꾸기'),
              onTap: () => setupPin(context),
            ),
          const _Header('데이터'),
          ListTile(
            leading: const Icon(Icons.upload_file),
            title: const Text('서재 · 북마크 백업 내보내기'),
            subtitle: Text(
                '책 ${LibraryStore.instance.length}권(제목·태그·상태·즐겨찾기·이어보기 쪽)과 '
                '웹 북마크 ${store.bookmarks.length}개(태그·상태·마지막 본 화). 만화 파일은 포함하지 않아요'),
            onTap: () => _exportBackup(context, store),
          ),
          ListTile(
            leading: const Icon(Icons.download_for_offline_outlined),
            title: const Text('서재 · 북마크 백업 가져오기'),
            subtitle: const Text('가져오기 전에 추가 · 변경될 항목 수를 먼저 보여 줘요'),
            onTap: () => _importBackup(context, store),
          ),
          Builder(builder: (context) {
            final missing = LibraryStore.instance.missingBooks().length;
            return ListTile(
              leading: const Icon(Icons.cleaning_services_outlined),
              title: const Text('찾을 수 없는 파일 정리'),
              subtitle: Text(missing == 0
                  ? '서재의 모든 파일이 기기에 있어요'
                  : '옮기거나 지운 파일 $missing개를 서재 목록에서 빼요 (파일·다른 책은 그대로)'),
              enabled: missing > 0,
              onTap: () => _cleanupMissing(context),
            );
          }),
          ListTile(
            leading: const Icon(Icons.delete_sweep_outlined),
            title: const Text('최근 기록 모두 지우기'),
            onTap: store.clearHistory,
          ),
          const _Header('정보'),
          const ListTile(
            leading: Icon(Icons.info_outline),
            title: Text('오픈소스 라이선스'),
            subtitle: Text('이 앱이 사용하는 라이브러리의 라이선스'),
          ),
          Builder(
            builder: (ctx) => ListTile(
              leading: const SizedBox(),
              title: const Text('라이선스 보기'),
              onTap: () =>
                  showLicensePage(context: ctx, applicationName: '툰허브'),
            ),
          ),
        ]),
      ),
    );
  }
}

Future<void> _exportBackup(BuildContext context, AppStore store) async {
  final messenger = ScaffoldMessenger.of(context);
  final json = LibraryStore.instance
      .exportJson(webBookmarks: [for (final b in store.bookmarks) b.toJson()]);
  final d = DateTime.now();
  final name = 'toonhub-library-'
      '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}.json';
  try {
    final uri = await FilePicker.saveFile(
      fileName: name,
      bytes: Uint8List.fromList(utf8.encode(json)),
      mimeType: 'application/json',
      darwinOptions: const DarwinOptions(saveExtensions: ['json']),
      windowsOptions: const WindowsOptions(saveExtensions: ['json']),
      linuxOptions: const LinuxOptions(saveExtensions: ['json']),
    );
    if (uri != null) {
      messenger.showSnackBar(const SnackBar(content: Text('백업을 저장했어요.')));
    }
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('저장하지 못했어요: $e')));
  }
}

Future<void> _importBackup(BuildContext context, AppStore store) async {
  final messenger = ScaffoldMessenger.of(context);
  final lib = LibraryStore.instance;
  try {
    final f = await FilePicker.pickFile(
        type: FileType.custom, allowedExtensions: ['json']);
    if (f == null) return;
    final text = f.path != null
        ? await File(f.path!).readAsString()
        : utf8.decode(await f.readAsBytes());
    final p = lib.previewImport(text, webBookmarks: {
      for (final b in store.bookmarks) b.url: b.toJson(),
    });
    if (!context.mounted) return;
    final skipMissing = await showDialog<bool>(
      context: context,
      builder: (ctx) => _ImportPreviewDialog(preview: p),
    );
    if (skipMissing == null) return; // 취소
    var web = 0;
    final n = lib.importJson(
      text,
      skipMissingFiles: skipMissing,
      onWebBookmarks: (list) => web = store.importBookmarks(list),
    );
    messenger.showSnackBar(SnackBar(
        content: Text('책 $n권${web > 0 ? ', 웹 북마크 $web개' : ''}를 가져왔어요.')));
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('가져오지 못했어요: $e')));
  }
}

/// 복원 미리보기: 추가 · 변경 · 그대로인 항목 수와 기기에 없는 파일 수.
/// 확인을 누르면 '없는 파일 제외' 선택값을 돌려줘요 (취소는 null).
class _ImportPreviewDialog extends StatefulWidget {
  final BackupPreview preview;
  const _ImportPreviewDialog({required this.preview});

  @override
  State<_ImportPreviewDialog> createState() => _ImportPreviewDialogState();
}

class _ImportPreviewDialogState extends State<_ImportPreviewDialog> {
  late bool _skipMissing = widget.preview.booksMissingFiles > 0;

  @override
  Widget build(BuildContext context) {
    final p = widget.preview;
    Widget row(String label, int n, {Color? color}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            Expanded(child: Text(label)),
            Text('$n',
                style: TextStyle(fontWeight: FontWeight.w600, color: color)),
          ]),
        );
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('백업 가져오기 미리보기'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('서재의 책', style: Theme.of(context).textTheme.titleSmall),
          row('새로 추가', p.booksAdded, color: cs.primary),
          row('바뀜 (태그·상태·쪽 등)', p.booksChanged, color: cs.tertiary),
          row('그대로', p.booksUnchanged),
          if (p.booksMissingFiles > 0)
            row('이 기기에 없는 파일', p.booksMissingFiles, color: cs.error),
          const SizedBox(height: 12),
          Text('웹 북마크', style: Theme.of(context).textTheme.titleSmall),
          row('새로 추가', p.webAdded, color: cs.primary),
          row('바뀜 (태그·상태·마지막 본 화)', p.webChanged, color: cs.tertiary),
          row('그대로', p.webUnchanged),
          if (p.booksMissingFiles > 0)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _skipMissing,
              onChanged: (v) => setState(() => _skipMissing = v ?? false),
              title: const Text('없는 파일의 책은 가져오지 않기'),
            ),
          if (p.totalChanges == 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('바뀌는 항목이 없어요.', style: TextStyle(color: cs.outline)),
            ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('취소')),
        FilledButton(
            onPressed: () => Navigator.pop(context, _skipMissing),
            child: const Text('가져오기')),
      ],
    );
  }
}

Future<void> _cleanupMissing(BuildContext context) async {
  final lib = LibraryStore.instance;
  final missing = lib.missingBooks();
  if (missing.isEmpty) return;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('찾을 수 없는 파일 ${missing.length}개'),
      content: SizedBox(
        width: 360,
        child: ListView(shrinkWrap: true, children: [
          for (final b in missing.take(50))
            ListTile(
              dense: true,
              leading: const Icon(Icons.broken_image_outlined),
              title:
                  Text(b.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle:
                  Text(b.path, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          if (missing.length > 50) Text('… 외 ${missing.length - 50}개'),
        ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('취소')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('서재에서 빼기')),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  final gone = lib.removeMissing();
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text('${gone.length}개를 서재에서 뺐어요'),
    action: SnackBarAction(
      label: '되돌리기',
      onPressed: () {
        for (final (b, page) in gone) {
          lib.restore(b, page);
        }
      },
    ),
  ));
}

class _Header extends StatelessWidget {
  final String text;
  const _Header(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Text(text,
            style: TextStyle(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w600)),
      );
}

/// 터치존 편집: 화면 모양 그대로 다섯 칸을 그리고, 칸을 누르면 동작을 골라요.
class _TapZoneEditor extends StatelessWidget {
  final ReaderSettings settings;
  const _TapZoneEditor({required this.settings});

  Future<void> _pick(BuildContext context, TapZone z) async {
    final a = await showModalBottomSheet<TapAction>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text('${z.label} 칸을 누르면',
                style: Theme.of(ctx).textTheme.titleMedium),
          ),
          for (final a in TapAction.values)
            ListTile(
              title: Text(a.label),
              selected: settings.tapZoneActions[z] == a,
              trailing: settings.tapZoneActions[z] == a
                  ? const Icon(Icons.check)
                  : null,
              onTap: () => Navigator.pop(ctx, a),
            ),
        ]),
      ),
    );
    if (a != null) settings.update((s) => s.tapZoneActions[z] = a);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget cell(TapZone z) => Expanded(
          child: InkWell(
            onTap: () => _pick(context, z),
            child: Container(
              margin: const EdgeInsets.all(2),
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: z == TapZone.center
                    ? cs.secondaryContainer
                    : cs.primaryContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              alignment: Alignment.center,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(z.label,
                    style:
                        TextStyle(fontSize: 11, color: cs.onPrimaryContainer)),
                const SizedBox(height: 2),
                Text(
                  (settings.tapZoneActions[z] ?? TapAction.none).label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ]),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Column(children: [
        AspectRatio(
          aspectRatio: 4 / 3,
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            // 왼쪽 30% · 가운데 40% · 오른쪽 30%
            Expanded(flex: 3, child: Column(children: [cell(TapZone.left)])),
            Expanded(
              flex: 4,
              child: Column(children: [
                cell(TapZone.top),
                cell(TapZone.center),
                cell(TapZone.bottom),
              ]),
            ),
            Expanded(flex: 3, child: Column(children: [cell(TapZone.right)])),
          ]),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            icon: const Icon(Icons.restart_alt),
            label: const Text('기본 배치로'),
            onPressed: () => settings
                .update((s) => s.tapZoneActions = Map.of(defaultTapZones)),
          ),
        ),
      ]),
    );
  }
}

/// 전역 광고 차단 켜기/끄기 · 우회 강도 · 사이트별 규칙 목록
class _AdblockSettings extends StatelessWidget {
  const _AdblockSettings();

  Future<void> _addDomain(BuildContext context) async {
    final c = TextEditingController();
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('사이트 규칙 추가'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
              labelText: '도메인 또는 주소', hintText: 'example.com'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text),
              child: const Text('다음')),
        ],
      ),
    );
    c.dispose();
    final t = v?.trim() ?? '';
    if (t.isEmpty || !t.contains('.') || !context.mounted) return;
    await showAdblockRulesSheet(context, t.contains('://') ? t : 'https://$t/');
  }

  @override
  Widget build(BuildContext context) {
    final store = AdBlockStore.instance;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final g = store.config;
        final domains = g.domains.entries.toList()
          ..sort((a, b) => a.key.compareTo(b.key));
        return Column(children: [
          SwitchListTile(
            secondary: const Icon(Icons.shield_outlined),
            title: const Text('광고 차단'),
            subtitle: const Text('광고·트래커 차단, 광고 자리 숨기기, 팝업·광고 이동 막기. '
                '사이트마다 예외로 둘 수 있어요'),
            value: g.enabled,
            onChanged: store.setEnabled,
          ),
          ListTile(
            enabled: g.enabled,
            leading: const Icon(Icons.tune),
            title: const Text('우회 강도 (전역)'),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 6),
                SegmentedButton<BypassLevel>(
                  showSelectedIcon: false,
                  segments: [
                    for (final l in BypassLevel.values)
                      ButtonSegment(value: l, label: Text(l.label)),
                  ],
                  selected: {g.level},
                  onSelectionChanged:
                      g.enabled ? (v) => store.setLevel(v.first) : null,
                ),
                const SizedBox(height: 4),
                Text(g.level.description),
              ],
            ),
          ),
          ListTile(
            enabled: g.enabled,
            leading: const Icon(Icons.notifications_off_outlined),
            title: const Text('사이트 알림창(alert · confirm) 차단'),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 6),
                SegmentedButton<DialogMode>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: DialogMode.off, label: Text('보이기')),
                    ButtonSegment(value: DialogMode.smart, label: Text('의심만')),
                    ButtonSegment(value: DialogMode.all, label: Text('모두')),
                  ],
                  selected: {g.dialogMode},
                  onSelectionChanged:
                      g.enabled ? (v) => store.setDialogMode(v.first) : null,
                ),
                const SizedBox(height: 4),
                const Text('의심만: 광고 칸·다른 사이트에서 띄운 것, 도배, 나가기 붙잡기 '
                    '(강화는 빈 메시지·광고성 문구도). 사이트의 보통 안내는 그대로'),
              ],
            ),
          ),
          for (final e in domains)
            ListTile(
              leading: Icon(e.value.enabled == false
                  ? Icons.remove_moderator_outlined
                  : Icons.verified_user_outlined),
              title: Text(e.key),
              subtitle: Text([
                if (e.value.enabled == false) '예외(끔)',
                if (e.value.enabled == true) '켬',
                if (e.value.level != null) '강도 ${e.value.level!.label}',
                if (e.value.extraBlocks.isNotEmpty)
                  '추가 차단 ${e.value.extraBlocks.length}',
                if (e.value.hideSelectors.isNotEmpty)
                  '숨김 ${e.value.hideSelectors.length}',
                if (e.value.allowPaths.isNotEmpty)
                  '허용 경로 ${e.value.allowPaths.length}',
              ].join(' · ')),
              onTap: () => showAdblockRulesSheet(context, 'https://${e.key}/'),
              trailing: IconButton(
                tooltip: '이 사이트 규칙 지우기',
                icon: const Icon(Icons.close),
                onPressed: () => store.removeDomain(e.key),
              ),
            ),
          ListTile(
            leading: const Icon(Icons.add),
            title: const Text('사이트 규칙 추가'),
            subtitle: const Text('서비스 카드를 길게 눌러도 만들 수 있어요'),
            onTap: () => _addDomain(context),
          ),
        ]);
      },
    );
  }
}
