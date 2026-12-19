import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/app_info.dart';
import 'package:toonhub/novel/novel_settings.dart';
import 'package:toonhub/reader/library_store.dart';
import 'package:toonhub/reader/reader_settings.dart';
import 'package:toonhub/screens/about_screen.dart';
import 'package:toonhub/screens/settings_screen.dart';
import 'package:toonhub/store.dart';
import 'package:toonhub/web/adblock_store.dart';

List<int> _ver(String v) => [for (final p in v.split('.')) int.parse(p)];

int _cmp(List<int> a, List<int> b) {
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i].compareTo(b[i]);
  }
  return 0;
}

void main() {
  group('버전 · 제작자 · 패치노트 데이터', () {
    test('화면에 보이는 버전 = pubspec.yaml 버전', () {
      final m = RegExp(r'^version:\s*(\d+\.\d+\.\d+)\+(\d+)', multiLine: true)
          .firstMatch(File('pubspec.yaml').readAsStringSync())!;
      expect(appVersion, m.group(1));
      expect(appBuild, int.parse(m.group(2)!));
      expect(appVersionLabel, '${m.group(1)} (${m.group(2)})');
    });

    test('제작자 표기', () {
      expect(appCredit, '제작: 멍때림1호');
    });

    test('패치노트: 맨 위가 지금 버전, 새 버전부터 차례로, 내용 있음', () {
      expect(patchNotes.first.version, appVersion);
      for (var i = 1; i < patchNotes.length; i++) {
        expect(
            _cmp(_ver(patchNotes[i - 1].version), _ver(patchNotes[i].version)),
            greaterThan(0),
            reason: '${patchNotes[i - 1].version} > ${patchNotes[i].version}');
      }
      for (final n in patchNotes) {
        expect(n.title, isNotEmpty);
        expect(n.items, isNotEmpty);
      }
      String note(String v) => patchNotes
          .firstWhere((n) => n.version == v)
          .let((n) => '${n.title} ${n.items.join(' ')}');
      expect(note('1.11.0'), contains('부드러운 페이지 넘김'));
      expect(note('1.12.0'), allOf(contains('Grand Library'), contains('5개')));
      expect(note('1.12.1'), allOf(contains('잘림'), contains('화면 높이 자동 맞춤')));
    });
  });

  group('화면', () {
    late AppStore store;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      store = AppStore();
      await store.load();
      await ReaderSettings.instance.load();
      await LibraryStore.instance.load();
      await NovelSettings.instance.load();
      await AdBlockStore.instance.load();
    });

    Future<void> openSettings(WidgetTester t) async {
      t.view.physicalSize = const Size(900, 1400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
      await t.pump();
      await t.tap(find.text('서재 · 데이터 · 보안'));
      await t.pumpAndSettle();
    }

    testWidgets('설정 > 앱 정보: 버전 · 제작 · 패치노트 요약', (t) async {
      await openSettings(t);
      final ver = find.byKey(const Key('settings-version'));
      await t.ensureVisible(ver);
      expect(find.text('버전 $appVersionLabel'), findsOneWidget);
      expect(find.text('제작: 멍때림1호'), findsOneWidget);
      final notes = find.byKey(const Key('settings-patch-notes'));
      expect(notes, findsOneWidget);
      expect(
          find.descendant(
              of: notes, matching: find.textContaining('v$appVersion')),
          findsOneWidget);
      expect(
          find.descendant(
              of: notes,
              matching: find.textContaining('v${patchNotes[1].version}')),
          findsOneWidget);
    });

    testWidgets('설정 검색: 제작 · 패치노트', (t) async {
      await openSettings(t);
      await t.enterText(find.byKey(const Key('settings-search')), '제작');
      await t.pumpAndSettle();
      expect(find.text('제작: 멍때림1호'), findsOneWidget);
      await t.enterText(find.byKey(const Key('settings-search')), '패치노트');
      await t.pumpAndSettle();
      expect(find.byKey(const Key('settings-patch-notes')), findsOneWidget);
    });

    testWidgets('패치노트를 누르면 정보 화면: 아이콘 · 버전 · 제작자 · 최신 버전 펼침', (t) async {
      await openSettings(t);
      final notes = find.byKey(const Key('settings-patch-notes'));
      await t.ensureVisible(notes);
      await t.tap(notes);
      await t.pumpAndSettle();
      expect(find.byType(AboutScreen), findsOneWidget);
      expect(find.byKey(const Key('about-icon')), findsOneWidget);
      expect(find.text('버전 $appVersionLabel'), findsOneWidget);
      expect(find.text('제작: 멍때림1호'), findsOneWidget);
      expect(find.text(appFullName), findsOneWidget);
      // 최신 버전은 펼쳐서 내용이 보이고, 지난 버전은 접혀 있음
      expect(find.text(patchNotes.first.items.first), findsOneWidget);
      expect(find.text('지금 버전'), findsOneWidget);
      final older = patchNotes[1];
      expect(find.text(older.items.first), findsNothing);
      await t.tap(find.text('v${older.version} · ${older.title}'));
      await t.pumpAndSettle();
      expect(find.text(older.items.first), findsOneWidget);
      // 모든 버전 제목이 목록에 있음
      for (final n in patchNotes) {
        // 카드 키로 찾고(미리 그려 둔 카드 포함) 화면 안으로 — 패치노트가 늘면
        // 지연 배치 보정으로 위치가 크게 튀어 200씩 내리다 작은 카드를 건너뛸 수 있어요
        final card = find.byKey(Key('patch-${n.version}'), skipOffstage: false);
        await t.scrollUntilVisible(card, 200,
            scrollable: find.byType(Scrollable).first, maxScrolls: 300);
        await t.ensureVisible(card);
        await t.pump();
        expect(
            find.descendant(
                of: find.byKey(Key('patch-${n.version}')),
                matching: find.text('v${n.version} · ${n.title}')),
            findsOneWidget);
      }
      expect(t.takeException(), isNull);
    });

    testWidgets('좁은 폰 화면 정보 화면도 넘치지 않음', (t) async {
      t.view.physicalSize = const Size(360, 700);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(const MaterialApp(home: AboutScreen()));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('제작: 멍때림1호'), findsOneWidget);
    });
  });
}

extension<T> on T {
  R let<R>(R Function(T) f) => f(this);
}
