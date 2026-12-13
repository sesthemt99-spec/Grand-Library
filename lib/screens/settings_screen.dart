import 'package:flutter/material.dart';

import '../reader/reader_settings.dart';
import '../security/app_lock.dart';
import '../store.dart';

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
        listenable: Listenable.merge([s, store]),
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
          SwitchListTile(
            secondary: const Icon(Icons.nightlight_outlined),
            title: const Text('블루라이트 줄이기'),
            value: s.warmFilter,
            onChanged: (v) => s.update((s) => s.warmFilter = v),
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
          SwitchListTile(
            secondary: const Icon(Icons.swap_horiz),
            title: const Text('오른쪽에서 왼쪽으로 넘기기'),
            subtitle: const Text('일본 만화처럼 읽을 때'),
            value: s.direction == ReadDirection.rtl,
            onChanged: (v) => s.update((s) => s.direction =
                v ? ReadDirection.rtl : ReadDirection.ltr),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.touch_app_outlined),
            title: const Text('화면 양옆 탭으로 넘기기'),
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
              onTap: () => showLicensePage(
                  context: ctx, applicationName: '툰허브'),
            ),
          ),
        ]),
      ),
    );
  }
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
