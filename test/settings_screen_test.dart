import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/app_info.dart';
import 'package:toonhub/cache_cleaner.dart';
import 'package:toonhub/novel/novel_settings.dart';
import 'package:toonhub/reader/library_store.dart';
import 'package:toonhub/reader/reader_settings.dart';
import 'package:toonhub/screens/settings_screen.dart';
import 'package:toonhub/store.dart';
import 'package:toonhub/web/adblock_store.dart';

void main() {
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

  Future<void> open(WidgetTester t, {Size size = const Size(900, 1400)}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
    await t.pump();
  }

  const sections = ['reader', 'novel', 'input', 'web', 'data'];
  Finder section(String id) => find.byKey(Key('settings-section-$id'));

  testWidgets('다섯 묶음: 처음엔 모두 접혀 한눈에, 묶음 제목 · 요약', (t) async {
    await open(t);
    for (final id in sections) {
      expect(section(id), findsOneWidget, reason: id);
    }
    expect(find.text('읽기 · 뷰어 (만화 · 웹툰)'), findsOneWidget);
    expect(find.text('소설 리더'), findsOneWidget);
    expect(find.text('조작 · 입력'), findsOneWidget);
    expect(find.text('웹 브라우저 · 차단'), findsOneWidget);
    expect(find.text('서재 · 데이터 · 보안'), findsOneWidget);
    expect(find.text('기본 보기 방식'), findsNothing); // 접힘
    expect(find.text('앱 잠금 (PIN)'), findsNothing);
    // 접힌 묶음은 지금 값 요약을 한 줄로
    expect(find.textContaining('PIN 잠금 끔'), findsOneWidget);
  });

  testWidgets('묶음 접기/펼치기 · 모두 펼치기/접기', (t) async {
    await open(t);
    await t.tap(find.text('서재 · 데이터 · 보안'));
    await t.pumpAndSettle();
    expect(find.text('앱 잠금 (PIN)'), findsOneWidget);
    await t.tap(find.text('서재 · 데이터 · 보안')); // 다시 접기
    await t.pumpAndSettle();
    expect(find.text('앱 잠금 (PIN)'), findsNothing);
    await t.tap(find.byKey(const Key('settings-toggle-all')));
    await t.pumpAndSettle();
    expect(find.byTooltip('모두 접기'), findsOneWidget);
    await t.scrollUntilVisible(find.text('최근 기록 모두 지우기'), 300,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('최근 기록 모두 지우기'), findsOneWidget);
    await t.tap(find.byKey(const Key('settings-toggle-all')));
    await t.pumpAndSettle();
    expect(find.text('기본 보기 방식'), findsNothing);
    expect(find.byTooltip('모두 펼치기'), findsOneWidget);
  });

  testWidgets('검색: 맞는 묶음 · 줄만 펼쳐 보여 줌', (t) async {
    await open(t);
    Future<void> search(String q) async {
      await t.enterText(find.byKey(const Key('settings-search')), q);
      await t.pumpAndSettle();
    }

    await search('반전');
    expect(find.text('화면 반전'), findsOneWidget);
    expect(find.text('기본 보기 방식'), findsNothing);
    expect(section('data'), findsNothing);

    await search('pin');
    expect(section('data'), findsOneWidget);
    expect(find.text('앱 잠금 (PIN)'), findsOneWidget);
    expect(section('reader'), findsNothing);

    await search('2장');
    expect(section('novel'), findsOneWidget);
    expect(find.byKey(const Key('settings-novel')), findsOneWidget);

    await search('잘림 방지');
    expect(section('novel'), findsOneWidget);
    expect(find.byKey(const Key('novel-fit-to-screen')), findsOneWidget);

    await search('광고 차단');
    expect(section('web'), findsOneWidget);

    await search('바운스');
    expect(find.text('한 칸씩 뒤로가기 · 바운스 방지 (항상 켜짐)'), findsOneWidget);

    await search('캐시');
    expect(find.byKey(const Key('settings-cache')), findsOneWidget);

    await search('zzz없는설정');
    expect(find.text('찾는 설정이 없어요.'), findsOneWidget);

    await t.tap(find.byTooltip('지우기'));
    await t.pumpAndSettle();
    for (final id in sections) {
      expect(section(id), findsOneWidget);
    }
  });

  testWidgets('설정 값은 예전 저장 키 그대로 (반전 · 2장 · 휠)', (t) async {
    await open(t);
    Future<void> search(String q) async {
      await t.enterText(find.byKey(const Key('settings-search')), q);
      await t.pumpAndSettle();
    }

    final p = await SharedPreferences.getInstance();
    await search('반전');
    await t.tap(find.text('화면 반전'));
    await t.pump();
    expect(ReaderSettings.instance.invert, isTrue);
    expect(p.getBool('reader.invert'), isTrue);

    await search('2장');
    final two = find
        .descendant(
            of: find.byKey(const Key('novel-pages-per-turn')),
            matching: find.text('2장'))
        .first;
    await t.ensureVisible(two);
    await t.pumpAndSettle();
    await t.tap(two);
    await t.pump();
    expect(p.getInt('novel.pagesPerTurn'), 2);

    await search('마우스 휠');
    await t.tap(find.text('마우스 휠로 쪽 넘기기 (페이지 모드)'));
    await t.pump();
    expect(p.getBool('reader.wheelTurnsPages'), isFalse);
  });

  testWidgets('앱 정보: Grand Library 이름 · 버전', (t) async {
    await open(t);
    await t.enterText(find.byKey(const Key('settings-search')), '앱 버전');
    await t.pumpAndSettle();
    expect(find.text('대도서관 · Grand Library'), findsOneWidget);
    expect(find.text('버전 $appVersionLabel'), findsOneWidget);
  });

  testWidgets('좁은 폰 화면에서도 넘치지 않음', (t) async {
    await open(t, size: const Size(360, 740));
    await t.tap(find.byKey(const Key('settings-toggle-all')));
    await t.pumpAndSettle();
    for (var i = 0; i < 40; i++) {
      await t.drag(find.byType(ListView).first, const Offset(0, -500));
      await t.pump();
    }
    expect(t.takeException(), isNull);
  });

  group('앱 정보 · 캐시', () {
    test('앱 버전은 pubspec과 같음, 이름', () {
      final v = RegExp(r'^version:\s*(\S+)\+(\d+)', multiLine: true)
          .firstMatch(File('pubspec.yaml').readAsStringSync())!;
      expect(appVersion, v.group(1));
      expect(appBuild, int.parse(v.group(2)!));
      expect(appName, 'Grand Library');
      expect(appFullName, '대도서관 · Grand Library');
      // 패키지 이름(저장 경로 · 패키지 ID의 바탕)은 그대로
      expect(File('pubspec.yaml').readAsStringSync(),
          contains(RegExp(r'^name: toonhub$', multiLine: true)));
    });

    test('캐시 정리: 임시 파일은 지우고 고른 책(picked)은 남김', () async {
      final dir = await Directory.systemTemp.createTemp('cache-test');
      addTearDown(() => dir.delete(recursive: true));
      File('${dir.path}/a.tmp').writeAsBytesSync(List.filled(2048, 1));
      Directory('${dir.path}/thumbs').createSync();
      File('${dir.path}/thumbs/b.jpg').writeAsBytesSync(List.filled(1024, 1));
      Directory('${dir.path}/picked').createSync();
      File('${dir.path}/picked/book.epub')
          .writeAsBytesSync(List.filled(4096, 1));
      expect(await cacheSize(tempDir: dir), 3072);
      var web = 0, covers = 0;
      final freed = await clearAppCache(
          tempDir: dir,
          clearWebCache: () async {
            web++;
            throw PlatformException(code: 'x'); // 플러그인 실패해도 계속
          },
          clearCovers: () => covers++);
      expect(freed, 3072);
      expect(web, 1);
      expect(covers, 1);
      expect(File('${dir.path}/picked/book.epub').existsSync(), isTrue);
      expect(File('${dir.path}/a.tmp').existsSync(), isFalse);
      expect(await cacheSize(tempDir: dir), 0);
      expect(formatBytes(3072), '3 KB');
      expect(formatBytes(5 * 1024 * 1024), '5.0 MB');
    });
  });

  test('런처 아이콘: 모든 해상도 · 적응형 · 테마 아이콘이 있음', () {
    const d = {'mdpi': 1, 'hdpi': 1.5, 'xhdpi': 2, 'xxhdpi': 3, 'xxxhdpi': 4};
    for (final e in d.entries) {
      for (final f in [
        'ic_launcher',
        'ic_launcher_round',
        'ic_launcher_foreground',
        'ic_launcher_background',
        'ic_launcher_monochrome'
      ]) {
        final file = File('branding/android/res/mipmap-${e.key}/$f.png');
        expect(file.existsSync(), isTrue, reason: file.path);
        // PNG 크기 (IHDR 너비)
        final b = file.readAsBytesSync();
        final w = (b[16] << 24) | (b[17] << 16) | (b[18] << 8) | b[19];
        final dp =
            f.startsWith('ic_launcher_') && f != 'ic_launcher_round' ? 108 : 48;
        expect(w, (dp * e.value).round(), reason: file.path);
      }
    }
    final xml = File('branding/android/res/mipmap-anydpi-v26/ic_launcher.xml')
        .readAsStringSync();
    expect(xml, contains('@mipmap/ic_launcher_foreground'));
    expect(xml, contains('@mipmap/ic_launcher_monochrome'));
    final ci = File('.github/workflows/build-apk.yml').readAsStringSync();
    expect(ci, contains('android:label="Grand Library"'));
    expect(ci, contains('cp -r branding/android/res/.'));
    expect(ci, contains('--org com.toonhub')); // 패키지 ID 그대로
  });
}
