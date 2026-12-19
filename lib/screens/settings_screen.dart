import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:material_ui/material_ui.dart';

import '../app_info.dart';
import '../cache_cleaner.dart';

import '../novel/novel_reader_screen.dart';
import '../novel/novel_settings.dart';
import '../reader/display_presets.dart';
import '../reader/gap_compress.dart';
import '../reader/library_store.dart';
import '../reader/page_turn.dart';
import '../reader/screen_profile.dart';

import '../reader/reader_settings.dart';
import '../reader/spread.dart';
import '../reader/tap_zones.dart';
import '../reader/volume_keys.dart';
import '../security/app_lock.dart';
import '../store.dart';
import '../web/adblock.dart';
import '../web/adblock_store.dart';
import '../update/update_flow.dart';
import 'about_screen.dart';
import 'adblock_rules_sheet.dart';
import 'display_presets_screen.dart';
import '../features/manga_translation/translation_settings.dart';
import '../features/manga_translation/ui/translation_settings_page.dart';

/// 모든 설정을 다섯 갈래로 묶은 화면.
/// ① 읽기 · 뷰어(만화 · 웹툰) ② 소설 리더 ③ 조작 · 입력 ④ 웹 브라우저 · 차단 ⑤ 서재 · 데이터 · 보안.
/// 위쪽 검색으로 설정 이름 · 설명을 찾고(맞는 묶음만 펼쳐 보여요), 오른쪽 위 버튼으로 모두 펼치기/접기.
/// 저장 키와 동작은 예전 그대로예요 (화면 배치만 바뀜).
class SettingsScreen extends StatefulWidget {
  final AppStore store;
  const SettingsScreen({super.key, required this.store});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

/// 설정 한 줄: [terms]는 검색어와 맞춰 볼 글 (제목 · 설명 · 다른 이름)
class _Entry {
  final String terms;
  final Widget child;

  /// 묶음 안 작은 제목 (검색 중에는 숨겨요)
  final bool heading;
  const _Entry(this.terms, this.child) : heading = false;
  _Entry.heading(String text)
      : terms = '',
        heading = true,
        child = _SubHeader(text);
}

class _Section {
  final String id;
  final IconData icon;
  final String title;
  final String summary;
  final List<_Entry> entries;
  const _Section(this.id, this.icon, this.title, this.summary, this.entries);
}

/// 검색어 비교: 대소문자 · 띄어쓰기 · 가운뎃점 무시
String _norm(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[\s·・()/\-]+'), '');

class _SettingsScreenState extends State<SettingsScreen> {
  final _query = TextEditingController();

  /// 처음엔 다섯 묶음을 모두 접어 한눈에 보여요 (요약 한 줄씩)
  final Set<String> _open = {};
  static const _ids = ['reader', 'novel', 'input', 'web', 'data'];

  AppStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    _query.addListener(() => setState(() {}));
    ScreenProfiles.instance.addListener(_onProfiles);
  }

  @override
  void dispose() {
    ScreenProfiles.instance.removeListener(_onProfiles);
    _query.dispose();
    super.dispose();
  }

  void _onProfiles() {
    if (mounted) setState(() {});
  }

  /// 폴더블 화면별 설정에서 지금 고쳐 볼 화면 (null = 지금 기기 화면)
  ScreenProfile? _editProfile;

  /// 폴더블 화면별 보기 설정: 켜기/끄기 + 어느 화면 값을 고칠지
  Widget _profileBar(BuildContext context) {
    final sp = ScreenProfiles.instance;
    final here = profileForSize(MediaQuery.sizeOf(context));
    return Column(
      key: const Key('settings-screen-profiles'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          key: const Key('settings-per-screen'),
          secondary: const Icon(Icons.devices_fold),
          title: const Text('폴더블 화면별 보기 설정'),
          subtitle: Text(sp.perScreen
              ? '전면 화면(접힘)과 펼친 화면(대화면)이 넘김 방식 · 1장/2장(2단 펼침) · '
                  '2쪽 보기 · 넘김 효과를 따로 써요. 접고 펴면 그 화면 설정으로 바로 바뀌어요'
                  '${sp.foldable && !sp.manual ? ' (폴더블로 자동 인식)' : ''}'
              : '모든 화면이 같은 보기 설정을 써요. 폴더블을 접고 펴면 자동으로 켜져요'),
          value: sp.perScreen,
          onChanged: (v) => setState(() => sp.setPerScreen(v)),
        ),
        if (sp.perScreen)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SegmentedButton<ScreenProfile>(
                  key: const Key('settings-edit-profile'),
                  showSelectedIcon: false,
                  segments: [
                    for (final p in ScreenProfile.values)
                      ButtonSegment(
                        value: p,
                        icon: Icon(p == ScreenProfile.compact
                            ? Icons.smartphone
                            : Icons.tablet_mac),
                        label: Text(p.label),
                      ),
                  ],
                  selected: {sp.active},
                  onSelectionChanged: (v) =>
                      setState(() => _editProfile = v.first),
                ),
                const SizedBox(height: 4),
                Text(
                  '지금 기기 화면: ${here.label} · 아래 보기 값은 고른 화면에만 저장돼요',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
      ],
    );
  }

  bool get _allOpen => _open.length == _ids.length;

  void _toggleAll() => setState(() {
        if (_allOpen) {
          _open.clear();
        } else {
          _open.addAll(_ids);
        }
      });

  @override
  Widget build(BuildContext context) {
    final s = ReaderSettings.instance;
    // 폴더블: 지금 화면을 알리고, 다른 화면 값을 고치는 중이면 그 화면으로
    final sp = ScreenProfiles.instance;
    sp.observe(
        MediaQuery.sizeOf(context), MediaQuery.displayFeaturesOf(context));
    if (sp.perScreen && _editProfile != null) sp.active = _editProfile!;
    return Scaffold(
      appBar: AppBar(
        title: const Text('설정'),
        actions: [
          IconButton(
            key: const Key('settings-toggle-all'),
            tooltip: _allOpen ? '모두 접기' : '모두 펼치기',
            icon: Icon(_allOpen ? Icons.unfold_less : Icons.unfold_more),
            onPressed: _toggleAll,
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge(
            [s, store, LibraryStore.instance, NovelSettings.instance]),
        builder: (context, _) {
          final q = _norm(_query.text);
          final sections = _sections(context, s);
          final shown = <Widget>[];
          for (final sec in sections) {
            final entries = q.isEmpty
                ? sec.entries
                : [
                    for (final e in sec.entries)
                      if (!e.heading &&
                          (_norm('${sec.title} ${e.terms}').contains(q)))
                        e
                  ];
            if (entries.isEmpty) continue;
            shown.add(_SectionCard(
              key: Key('settings-section-${sec.id}'),
              icon: sec.icon,
              title: sec.title,
              summary: sec.summary,
              // 검색 중엔 맞는 묶음을 펼쳐 보여요
              expanded: q.isNotEmpty || _open.contains(sec.id),
              onToggle: q.isNotEmpty
                  ? null
                  : () => setState(() => _open.contains(sec.id)
                      ? _open.remove(sec.id)
                      : _open.add(sec.id)),
              children: [for (final e in entries) e.child],
            ));
          }
          return Center(
            // 태블릿 가로에서도 한 줄이 너무 길지 않게
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: ListView(
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                    child: TextField(
                      key: const Key('settings-search'),
                      controller: _query,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: '설정 찾기 (예: 2장, 반전, 광고, PIN)',
                        isDense: true,
                        border: const OutlineInputBorder(),
                        suffixIcon: _query.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: '지우기',
                                icon: const Icon(Icons.close),
                                onPressed: _query.clear,
                              ),
                      ),
                    ),
                  ),
                  ...shown,
                  if (shown.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(child: Text('찾는 설정이 없어요.')),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  List<_Section> _sections(BuildContext context, ReaderSettings s) {
    final n = NovelSettings.instance;
    return [
      // ① 읽기 · 뷰어 (만화 · 웹툰)
      _Section(
        'reader',
        Icons.menu_book_outlined,
        '읽기 · 뷰어 (만화 · 웹툰)',
        '${s.mode == ReadMode.paged ? '페이지' : '세로 스크롤'} · '
            '2쪽 ${s.spreadMode.label} · ${s.pageEffect.label}'
            '${s.gapCompress != GapCompress.off ? ' · 여백 압축 ${s.gapCompress.label}' : ''}'
            '${s.invert ? ' · 반전' : ''}',
        [
          _Entry(
            '웹툰 여백 압축 세로 스크롤 컷 사이 공백 빈 여백 줄이기',
            ListTile(
              key: const Key('settings-gap-compress'),
              leading: const Icon(Icons.compress),
              title: const Text('웹툰 컷 사이 여백 압축'),
              subtitle: const Text('세로 스크롤에서 컷 사이의 긴 흰색 · 단색 여백을 줄여요. '
                  '그림은 그대로 두고 빈 부분만 덜 보여 줘요'),
              trailing: SegmentedButton<GapCompress>(
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: [
                  for (final g in GapCompress.values)
                    ButtonSegment(value: g, label: Text(g.label)),
                ],
                selected: {s.gapCompress},
                onSelectionChanged: (v) =>
                    s.update((s) => s.gapCompress = v.first),
              ),
            ),
          ),
          _Entry(
            '넓은 화면 2단 보기 분할 멀티뷰 태블릿 가로 펼친 화면 왼쪽 목록 오른쪽 뷰어',
            SwitchListTile(
              key: const Key('settings-split-view'),
              secondary: const Icon(Icons.vertical_split_outlined),
              title: const Text('넓은 화면 2단 보기'),
              subtitle: const Text('태블릿 가로 · 폴더블 펼친 화면에서 북마크 · 서재 목록을 왼쪽에 '
                  '두고 오른쪽에서 바로 열어요'),
              value: s.splitView,
              onChanged: (v) => s.update((s) => s.splitView = v),
            ),
          ),
          _Entry(
              '폴더블 화면별 보기 설정 전면 화면 접힘 펼친 화면 대화면 폴드 1장씩', _profileBar(context)),
          const _Entry(
            '화면별 글자 여백 프리셋 커버 화면 펼친 화면 태블릿 세로 가로 폰 가로 글자 크기 자동 적용 초기화',
            DisplayPresetsTile(),
          ),
          _Entry(
            '앱 테마 라이트 다크 시스템',
            ListTile(
              leading: const Icon(Icons.brightness_6_outlined),
              title: const Text('앱 테마'),
              subtitle: Text(switch (store.themeMode) {
                ThemeMode.light => '라이트',
                ThemeMode.dark => '다크',
                ThemeMode.system => '시스템 설정 따르기',
              }),
              onTap: store.cycleTheme,
            ),
          ),
          _Entry(
            '기본 보기 방식 모드 페이지 세로 웹툰',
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
          ),
          _Entry(
            '이미지 페이지 넘기기 넘김 효과 슬라이드 페이드 책장 없음 E',
            Padding(
              key: const Key('settings-image-page-effect'),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: PageEffectPicker(
                value: s.pageEffect,
                onChanged: (e) => s.update((s) => s.pageEffect = e),
                hint: '페이지 모드 · 2쪽 보기 (키보드 E로 바꾸기)',
              ),
            ),
          ),
          _Entry(
            '오른쪽에서 왼쪽으로 넘기기 오→왼 일본 만화 읽기 방향',
            SwitchListTile(
              secondary: const Icon(Icons.swap_horiz),
              title: const Text('오른쪽에서 왼쪽으로 넘기기'),
              subtitle: const Text('일본 만화처럼 읽을 때 (기본값, 작품별로 D 키 · 쪽 칩으로 바꿔요)'),
              value: s.direction == ReadDirection.rtl,
              onChanged: (v) => s.update((s) =>
                  s.direction = v ? ReadDirection.rtl : ReadDirection.ltr),
            ),
          ),
          _Entry(
            '쪽 번호 표시',
            SwitchListTile(
              secondary: const Icon(Icons.numbers),
              title: const Text('쪽 번호 표시'),
              value: s.showPageNumber,
              onChanged: (v) => s.update((s) => s.showPageNumber = v),
            ),
          ),
          _Entry(
            '최대 확대 줌',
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
          ),
          _Entry.heading('가로 2쪽 보기'),
          _Entry(
            '가로 2쪽 보기 펼침 보기 스프레드 두 쪽',
            ListTile(
              leading: const Icon(Icons.menu_book_outlined),
              title: const Text('2쪽 펼침 보기'),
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
          ),
          _Entry(
            '표지 첫 쪽 혼자 보기 2쪽',
            SwitchListTile(
              secondary: const Icon(Icons.filter_1),
              title: const Text('표지(첫 쪽)는 혼자 보기'),
              subtitle: const Text('켜면 [표지] [2·3] [4·5] … 처럼 묶여 책을 펼친 모양이 돼요'),
              value: s.coverAlone,
              onChanged: (v) => s.update((s) => s.coverAlone = v),
            ),
          ),
          const _Entry(
            '작품별 읽기 방향 D 키 오→왼 왼→오',
            ListTile(
              leading: Icon(Icons.swap_horiz),
              title: Text('작품별 읽기 방향'),
              subtitle: Text('뷰어 아래 쪽 표시 칩(또는 D 키)을 누르면 그 작품만 '
                  '왼→오 / 오→왼이 바뀌고 저장돼요. 위의 "오른쪽에서 왼쪽으로 넘기기"는 기본값이에요.'),
            ),
          ),
          _Entry.heading('야간 · 눈 보호 필터'),
          _Entry(
            '어둡게 필터 밝기',
            ListTile(
              leading: const Icon(Icons.dark_mode_outlined),
              title: Text('어둡게 필터 ${(s.nightFilter * 100).round()}%'),
              subtitle: Slider(
                value: s.nightFilter,
                max: 0.6,
                onChanged: (v) => s.update((s) => s.nightFilter = v),
              ),
            ),
          ),
          _Entry(
            '야간 색온도 블루라이트 따뜻한 색',
            ListTile(
              leading: const Icon(Icons.nightlight_outlined),
              title: Text('야간 색온도 (블루라이트 줄이기) '
                  '${s.warmth == 0 ? '끔' : '${(s.warmth * 100).round()}%'}'),
              subtitle: Slider(
                value: s.warmth,
                onChanged: (v) => s.update((s) => s.warmth = v),
              ),
            ),
          ),
          _Entry(
            '화면 반전 색 반전 흰 바탕 검게',
            SwitchListTile(
              secondary: const Icon(Icons.invert_colors),
              title: const Text('화면 반전'),
              subtitle: const Text('흰 바탕을 검게. 웹 페이지의 그림·영상은 원래 색으로 둬요'),
              value: s.invert,
              onChanged: (v) => s.update((s) => s.invert = v),
            ),
          ),
          _Entry(
            '대비',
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
          ),
          _Entry.heading('자동 넘기기 · 자동 스크롤 (이미지 · 웹 뷰어)'),
          _Entry(
            '자동 넘기기 넘기는 방향 앞장 뒷장',
            ListTile(
              leading: Icon(s.autoTurnDirection == AutoTurnDirection.forward
                  ? Icons.skip_next
                  : Icons.skip_previous),
              title: const Text('자동 넘기기 방향'),
              trailing: SegmentedButton<AutoTurnDirection>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                      value: AutoTurnDirection.forward, label: Text('앞장 (다음)')),
                  ButtonSegment(
                      value: AutoTurnDirection.backward,
                      label: Text('뒷장 (이전)')),
                ],
                selected: {s.autoTurnDirection},
                onSelectionChanged: (v) =>
                    s.update((s) => s.autoTurnDirection = v.first),
              ),
            ),
          ),
          _Entry(
            '자동 넘기기 간격 초',
            ListTile(
              leading: const Icon(Icons.timer_outlined),
              title: Text('자동 넘기기 간격 ${s.autoTurnSeconds}초'),
              subtitle: Wrap(spacing: 6, runSpacing: 6, children: [
                for (final p in autoTurnPresets)
                  ChoiceChip(
                    label: Text('$p초'),
                    selected: s.autoTurnSeconds == p,
                    onSelected: (_) => s.update((s) => s.autoTurnSeconds = p),
                  ),
              ]),
            ),
          ),
          _Entry(
            '자동 넘기기 끝에 닿으면 반복',
            SwitchListTile(
              secondary: const Icon(Icons.repeat),
              title: const Text('끝에 닿으면 반복'),
              subtitle: Text(s.autoTurnLoop
                  ? '앞장은 마지막 쪽 → 첫 쪽, 뒷장은 첫 쪽 → 마지막 쪽으로 이어서 넘겨요'
                  : '앞장은 마지막 쪽, 뒷장은 첫 쪽에서 멈춰요'),
              value: s.autoTurnLoop,
              onChanged: (v) => s.update((s) => s.autoTurnLoop = v),
            ),
          ),
          _Entry(
            '만화 번역 Drive 동기화 로컬 폴더 용어집 확정 번역 실시간 보조 번역 오버레이 translate',
            ListTile(
              key: const Key('settings-manga-translation'),
              leading: const Icon(Icons.translate),
              title: const Text('만화 번역'),
              subtitle: Text(TranslationSettings.instance.isConfigured
                  ? '${TranslationSettings.instance.source.label} · '
                      '실시간 보조 ${TranslationSettings.instance.onDemand ? '켬' : '끔'}'
                  : 'MangaTranslate 폴더의 확정 번역을 뷰어에 겹쳐 보여요 (꺼짐)'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => const TranslationSettingsPage())),
            ),
          ),
          _Entry(
            '자동 스크롤 속도 세로',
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
          ),
        ],
      ),
      // ② 소설 리더
      _Section(
        'novel',
        Icons.auto_stories_outlined,
        '소설 리더',
        '${n.fontSize.round()}pt · 줄 간격 ${n.lineHeight.toStringAsFixed(1)} · '
            '${n.theme.label} · ${n.flow.label} · ${n.pagesPerTurn}장씩 · '
            '${n.pageEffect.label}${n.rtl ? ' · 오→왼' : ''}',
        [
          _Entry(
              '폴더블 화면별 보기 설정 전면 화면 접힘 펼친 화면 대화면 폴드 1장씩', _profileBar(context)),
          const _Entry(
            '소설 글자 크기 줄 간격 좌우 여백 위아래 상하 여백 문단 간격 화면 높이 자동 맞춤 잘림 방지 '
            '배경 테마 기본 미색 세피아 다크 '
            '넘김 방식 세로 스크롤 좌우 페이지 한 번에 넘기기 1장 2장 2장씩 가로 2단 펼침 스프레드 '
            '넘기는 방향 오→왼 세로쓰기 넘김 효과 슬라이드 페이드 책장 TXT EPUB 웹소설',
            NovelSettingsSheet(key: Key('settings-novel'), embedded: true),
          ),
        ],
      ),
      // ③ 조작 · 입력
      _Section(
        'input',
        Icons.touch_app_outlined,
        '조작 · 입력',
        '터치존 ${s.tapZones ? '켬' : '끔'} · 휠 ${s.wheelTurnsPages ? '쪽 넘김' : '스크롤'}'
            '${s.volumeKeysOn ? ' · 볼륨 키 넘기기' : ''}'
            '${s.keepScreenOn ? ' · 화면 켜짐 유지' : ''}',
        [
          _Entry(
            '볼륨 키 페이지 넘기기 음량 버튼 이전 다음 쪽 화 권 매핑',
            _VolumeKeySettings(settings: s),
          ),
          _Entry(
            '터치존 사용 화면 탭',
            SwitchListTile(
              secondary: const Icon(Icons.touch_app_outlined),
              title: const Text('터치존 사용'),
              subtitle: const Text('끄면 화면 어디를 눌러도 메뉴만 보이기/숨기기'),
              value: s.tapZones,
              onChanged: (v) => s.update((s) => s.tapZones = v),
            ),
          ),
          _Entry(
              '터치존 배치 화면 탭 존 왼쪽 오른쪽 가운데 위 아래 동작', _TapZoneEditor(settings: s)),
          _Entry(
            '오→왼 읽기에서 왼쪽 오른쪽 바꾸기 터치존',
            SwitchListTile(
              secondary: const Icon(Icons.compare_arrows),
              title: const Text('오→왼 읽기에서 왼쪽/오른쪽 바꾸기'),
              subtitle: const Text('일본 만화 · 세로쓰기 소설처럼 읽을 때 왼쪽을 누르면 다음 쪽'),
              value: s.swapZonesForRtl,
              onChanged: (v) => s.update((s) => s.swapZonesForRtl = v),
            ),
          ),
          _Entry(
            '웹 뷰어에서도 터치존 쓰기',
            SwitchListTile(
              secondary: const Icon(Icons.public),
              title: const Text('웹 뷰어에서도 터치존 쓰기'),
              subtitle: const Text('링크·버튼·입력칸이 아닌 곳을 누를 때만 동작해요. '
                  '다음/이전 쪽은 한 화면 아래/위로, 메뉴는 전체화면 전환'),
              value: s.webTapZones,
              onChanged: (v) => s.update((s) => s.webTapZones = v),
            ),
          ),
          _Entry(
            '마우스 휠로 쪽 넘기기 뒤로 앞으로 버튼',
            SwitchListTile(
              secondary: const Icon(Icons.mouse_outlined),
              title: const Text('마우스 휠로 쪽 넘기기 (페이지 모드)'),
              subtitle: const Text('Ctrl+휠은 확대/축소(소설은 글자 크기), '
                  '마우스 뒤로/앞으로 버튼은 이전/다음, 오른쪽 클릭은 메뉴'),
              value: s.wheelTurnsPages,
              onChanged: (v) => s.update((s) => s.wheelTurnsPages = v),
            ),
          ),
          const _Entry(
            '단축키 키보드',
            ListTile(
              leading: Icon(Icons.keyboard_outlined),
              title: Text('단축키'),
              subtitle: Text(
                  '←/→ 쪽 넘기기 · ↑/↓ 조금 스크롤 · Space/PageDown 한 화면 아래(다음) · '
                  'Shift+Space/PageUp 한 화면 위(이전) · Home/End 처음/끝 · +/−/0 확대 · '
                  'M 메뉴 · E 넘김 효과 · A 자동 스크롤 · T 자동 넘기기 · R 넘기기 방향 · '
                  'D 이 작품 읽기 방향 · Esc 닫기. 소설: [ ] 이전/다음 화 · C 목차 · B 북마크 · '
                  'V 넘김 방식 · W 1장/2장 · T 배경. 웹 뷰어: Alt+←/→ 사이트 안 이전/다음, '
                  'F5 새로고침, F11 전체화면'),
            ),
          ),
          _Entry(
            '화면 꺼짐 방지 화면 켜짐 유지',
            SwitchListTile(
              secondary: const Icon(Icons.light_mode_outlined),
              title: const Text('화면 켜짐 유지'),
              subtitle: const Text('뷰어를 보는 동안 화면이 꺼지지 않아요'),
              value: s.keepScreenOn,
              onChanged: (v) => s.update((s) => s.keepScreenOn = v),
            ),
          ),
        ],
      ),
      // ④ 웹 브라우저 · 차단
      _Section(
        'web',
        Icons.public,
        '웹 브라우저 · 차단',
        '광고 차단 · 우회 강도 · 알림창 · 팝업 · 뒤로가기',
        [
          const _Entry(
            '광고 차단 우회 3단계 끄기 기본 강화 알림창 팝업 중앙 팝업 차단 사이트별 규칙 도메인',
            _AdblockSettings(),
          ),
          _Entry.heading('방문 기록 · 뒤로가기'),
          _Entry(
            '뒤로가기로 바로 닫기 웹 뷰어',
            SwitchListTile(
              secondary: const Icon(Icons.arrow_back),
              title: const Text('뒤로가기로 바로 닫기'),
              subtitle: Text(s.backClosesViewer
                  ? '뒤로가기를 누르면 사이트 안 페이지를 되감지 않고 바로 목록으로 돌아가요. '
                      '사이트 안 뒤로는 아래쪽 ‹ 버튼으로.'
                  : '뒤로가기를 누르면 방문 기록을 따라 한 페이지씩 뒤로 가고, '
                      '더 뒤로 갈 페이지가 없을 때만 닫혀요. (기본)'),
              value: s.backClosesViewer,
              onChanged: (v) => s.update((s) => s.backClosesViewer = v),
            ),
          ),
          const _Entry(
            '바운스 방지 한 칸씩 뒤로가기 404 광고 중간 주소 건너뛰기 방문 기록',
            ListTile(
              leading: Icon(Icons.u_turn_left),
              title: Text('한 칸씩 뒤로가기 · 바운스 방지 (항상 켜짐)'),
              subtitle: Text('뒤로가기는 한 페이지씩만, 사이트가 곧바로 앞으로 되돌리면(바운스) 무시해요. '
                  '광고 · 중간 주소 · 404 페이지는 기억해 두고 뒤로 · 목록으로 · 이어보기에서 건너뛰어요. '
                  '위쪽 "현재 / 전체"를 누르면 방문한 페이지 목록이 보여요.'),
            ),
          ),
          _Entry(
            '최근 기록 모두 지우기 방문 기록',
            ListTile(
              leading: const Icon(Icons.delete_sweep_outlined),
              title: const Text('최근 기록 모두 지우기'),
              subtitle:
                  Text('최근 기록 ${store.history.length}개 (북마크 · 이어보기는 그대로)'),
              onTap: store.clearHistory,
            ),
          ),
        ],
      ),
      // ⑤ 서재 · 데이터 · 보안
      _Section(
        'data',
        Icons.inventory_2_outlined,
        '서재 · 데이터 · 보안',
        '${s.appLockEnabled ? 'PIN 잠금 켬' : 'PIN 잠금 끔'} · 책 ${LibraryStore.instance.length}권 · '
            '$appName $appVersion',
        [
          _Entry(
            '앱 잠금 PIN 비밀번호 보안',
            SwitchListTile(
              secondary: const Icon(Icons.lock_outline),
              title: const Text('앱 잠금 (PIN)'),
              subtitle: const Text('앱을 열거나 30초 이상 나갔다 오면 PIN을 물어요'),
              value: s.appLockEnabled,
              onChanged: (v) => v ? setupPin(context) : s.setPin(null),
            ),
          ),
          if (s.appLockEnabled)
            _Entry(
              'PIN 바꾸기',
              ListTile(
                leading: const SizedBox(),
                title: const Text('PIN 바꾸기'),
                onTap: () => setupPin(context),
              ),
            ),
          _Entry(
            '시리즈 자동 묶기 서재 1권 2권 화 묶음 그룹',
            SwitchListTile(
              key: const Key('settings-group-series'),
              secondary: const Icon(Icons.collections_bookmark_outlined),
              title: const Text('서재 시리즈 자동 묶기'),
              subtitle: Text("'작품명 1권 · 2권', '001화 · 002화'처럼 이어지는 파일을 한 카드로 "
                  '(전체 진행률 · 이어보기)'
                  '${LibraryStore.instance.ungroupedSeries.isEmpty ? '' : ' · 푼 묶음 ${LibraryStore.instance.ungroupedSeries.length}개'}'),
              value: LibraryStore.instance.groupSeries,
              onChanged: (v) =>
                  setState(() => LibraryStore.instance.setGroupSeries(v)),
            ),
          ),
          if (LibraryStore.instance.ungroupedSeries.isNotEmpty)
            _Entry(
              '푼 시리즈 다시 묶기',
              ListTile(
                leading: const Icon(Icons.restart_alt),
                title: const Text('푼 시리즈 묶음 되돌리기'),
                onTap: () => setState(LibraryStore.instance.regroupAllSeries),
              ),
            ),
          _Entry.heading('백업 · 복원'),
          _Entry(
            '서재 북마크 백업 내보내기 저장',
            ListTile(
              leading: const Icon(Icons.upload_file),
              title: const Text('서재 · 북마크 백업 내보내기'),
              subtitle: Text(
                  '책 ${LibraryStore.instance.length}권(제목·태그·상태·즐겨찾기·이어보기 쪽)과 '
                  '웹 북마크 ${store.bookmarks.length}개(태그·상태·마지막 본 화). 만화 파일은 포함하지 않아요'),
              onTap: () => _exportBackup(context, store),
            ),
          ),
          _Entry(
            '서재 북마크 백업 가져오기 복원',
            ListTile(
              leading: const Icon(Icons.download_for_offline_outlined),
              title: const Text('서재 · 북마크 백업 가져오기'),
              subtitle: const Text('가져오기 전에 추가 · 변경될 항목 수를 먼저 보여 줘요'),
              onTap: () => _importBackup(context, store),
            ),
          ),
          _Entry(
            '찾을 수 없는 파일 정리 서재',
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
          ),
          const _Entry('캐시 정리 임시 파일 웹 캐시 용량', _CacheTile()),
          _Entry.heading('앱 정보'),
          _Entry(
            '앱 버전 정보 Grand Library 대도서관',
            ListTile(
              key: const Key('settings-version'),
              leading: const Icon(Icons.info_outline),
              title: const Text(appFullName),
              subtitle: Text('버전 $appVersionLabel'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const AboutScreen())),
            ),
          ),
          const _Entry(
            '업데이트 확인 새 버전 최신 버전 GitHub 릴리스 다운로드',
            _UpdateCheckTile(),
          ),
          const _Entry(
            '제작자 제작 멍때림1호 만든 사람',
            ListTile(
              key: Key('settings-author'),
              leading: Icon(Icons.person_outline),
              title: Text(appCredit),
            ),
          ),
          _Entry(
            '패치노트 변경 사항 업데이트 내역 새 기능',
            ListTile(
              key: const Key('settings-patch-notes'),
              leading: const Icon(Icons.new_releases_outlined),
              title: Text('패치노트 · v${patchNotes.first.version} '
                  '${patchNotes.first.title}'),
              // 최근 버전들의 제목을 짧게 (전체는 눌러서)
              subtitle: Text(
                [
                  for (final n in patchNotes.skip(1).take(3))
                    'v${n.version} ${n.title}'
                ].join('\n'),
              ),
              isThreeLine: true,
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const AboutScreen())),
            ),
          ),
          _Entry(
            '오픈소스 라이선스',
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: const Text('오픈소스 라이선스'),
              subtitle: const Text('이 앱이 사용하는 라이브러리의 라이선스'),
              onTap: () => showLicensePage(
                  context: context,
                  applicationName: appName,
                  applicationVersion: appVersionLabel,
                  applicationLegalese: appCredit),
            ),
          ),
        ],
      ),
    ];
  }
}

/// 접고 펼 수 있는 설정 묶음 카드
class _SectionCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String summary;
  final bool expanded;
  final VoidCallback? onToggle;
  final List<Widget> children;
  const _SectionCard({
    super.key,
    required this.icon,
    required this.title,
    required this.summary,
    required this.expanded,
    required this.onToggle,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      color: cs.surfaceContainerLow,
      child: Column(children: [
        ListTile(
          leading: Icon(icon, color: cs.primary),
          title:
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          subtitle: expanded
              ? null
              : Text(summary, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: onToggle == null
              ? null
              : AnimatedRotation(
                  turns: expanded ? 0.5 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: const Icon(Icons.expand_more),
                ),
          onTap: onToggle,
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: expanded
              ? Column(children: [const Divider(height: 1), ...children])
              : const SizedBox(width: double.infinity),
        ),
      ]),
    );
  }
}

/// 묶음 안 작은 제목
class _SubHeader extends StatelessWidget {
  final String text;
  const _SubHeader(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 2),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(text,
              style: TextStyle(
                  color: Theme.of(context).colorScheme.primary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600)),
        ),
      );
}

/// 캐시 정리: 지울 수 있는 크기를 보여 주고, 확인 후 정리
class _CacheTile extends StatefulWidget {
  const _CacheTile();

  @override
  State<_CacheTile> createState() => _CacheTileState();
}

class _CacheTileState extends State<_CacheTile> {
  late Future<int> _size = cacheSize();

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('캐시를 정리할까요?'),
        content: const Text('임시 파일 · 웹 뷰어 캐시 · 표지 미리보기를 지워요. '
            '서재 · 북마크 · 설정 · 로그인 상태와 고른 책 파일은 그대로예요.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('취소')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('정리')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final freed = await clearAppCache(
      clearWebCache: () => InAppWebViewController.clearAllCache(),
      clearCovers: LibraryStore.instance.clearCoverCache,
    );
    if (!mounted) return;
    setState(() => _size = cacheSize());
    messenger.showSnackBar(
        SnackBar(content: Text('캐시 ${formatBytes(freed)}를 정리했어요.')));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<int>(
        future: _size,
        builder: (context, snap) => ListTile(
          key: const Key('settings-cache'),
          leading: const Icon(Icons.cached),
          title: const Text('캐시 정리'),
          subtitle: Text(snap.hasData
              ? '임시 파일 ${formatBytes(snap.data!)} · 웹 뷰어 캐시 · 표지 미리보기'
              : '크기 계산 중…'),
          onTap: _clear,
        ),
      );
}

Future<void> _exportBackup(BuildContext context, AppStore store) async {
  final messenger = ScaffoldMessenger.of(context);
  final json = LibraryStore.instance.exportJson(
      webBookmarks: [for (final b in store.bookmarks) b.toJson()],
      // 화면별 글자 · 여백 프리셋도 함께
      displayPresets: DisplayPresets.instance.toJson());
  final d = DateTime.now();
  final name = 'grand-library-backup-'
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
      onDisplayPresets: DisplayPresets.instance.importJson,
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

/// 설정 > 앱 정보 > 업데이트 확인 (GitHub Releases)
class _UpdateCheckTile extends StatefulWidget {
  const _UpdateCheckTile();

  @override
  State<_UpdateCheckTile> createState() => _UpdateCheckTileState();
}

class _UpdateCheckTileState extends State<_UpdateCheckTile> {
  bool _busy = false;

  Future<void> _check() async {
    setState(() => _busy = true);
    try {
      await UpdateFlow.run(context, manual: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      key: const Key('settings-update-check'),
      leading: const Icon(Icons.system_update_alt),
      title: const Text('업데이트 확인'),
      subtitle: const Text('현재 v$appVersion · GitHub 릴리스에서 새 버전을 찾아 '
          '받아서 바로 덮어쓰기 설치해요'),
      trailing: _busy
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.chevron_right),
      onTap: _busy ? null : _check,
    );
  }
}

/// 설정 > 조작 · 입력 > 볼륨 키: 켜기/끄기 + 프리셋 + 위/아래 키 직접 고르기
class _VolumeKeySettings extends StatelessWidget {
  final ReaderSettings settings;
  const _VolumeKeySettings({required this.settings});

  @override
  Widget build(BuildContext context) {
    final s = settings;
    final preset = VolumeKeyPreset.of(s.volumeUp, s.volumeDown);
    Widget pick(String label, Key key, VolumeKeyAction v,
            void Function(ReaderSettings s, VolumeKeyAction a) set) =>
        Row(children: [
          SizedBox(width: 56, child: Text(label)),
          Flexible(
            child: DropdownButton<VolumeKeyAction>(
              key: key,
              value: v,
              isDense: true,
              isExpanded: true,
              items: [
                for (final a in VolumeKeyAction.values)
                  DropdownMenuItem(value: a, child: Text(a.label)),
              ],
              onChanged: (a) {
                if (a != null) s.update((s) => set(s, a));
              },
            ),
          ),
        ]);
    return Column(
      key: const Key('settings-volume-keys'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          key: const Key('settings-volume-switch'),
          secondary: const Icon(Icons.volume_up_outlined),
          title: const Text('볼륨 키로 넘기기'),
          subtitle: const Text('이미지 뷰어 · 소설 리더에서만. 넘기기로 정한 키는 그 화면에서 '
              "음량을 바꾸지 않고, '기기 음량'으로 둔 키는 평소처럼 음량을 바꿔요"),
          value: s.volumeKeysOn,
          onChanged: (v) => s.update((s) {
            final p = v ? VolumeKeyPreset.pages : VolumeKeyPreset.off;
            s.volumeUp = p.up;
            s.volumeDown = p.down;
          }),
        ),
        if (s.volumeKeysOn)
          Padding(
            padding: const EdgeInsets.fromLTRB(72, 0, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(spacing: 6, runSpacing: 4, children: [
                  for (final p in VolumeKeyPreset.values.skip(1))
                    ChoiceChip(
                      label: Text(p.label),
                      selected: preset == p,
                      onSelected: (_) => s.update((s) {
                        s.volumeUp = p.up;
                        s.volumeDown = p.down;
                      }),
                    ),
                ]),
                const SizedBox(height: 6),
                pick('위 키', const Key('settings-volume-up'), s.volumeUp,
                    (s, a) => s.volumeUp = a),
                pick('아래 키', const Key('settings-volume-down'), s.volumeDown,
                    (s, a) => s.volumeDown = a),
                const SizedBox(height: 4),
                Text("'이전/다음 화 · 권': 소설은 화, 만화는 같은 시리즈의 앞/뒤 권",
                    style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
      ],
    );
  }
}
