import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/app_info.dart';
import 'package:toonhub/novel/novel_settings.dart';
import 'package:toonhub/reader/library_store.dart';
import 'package:toonhub/reader/reader_settings.dart';
import 'package:toonhub/screens/settings_screen.dart';
import 'package:toonhub/store.dart';
import 'package:toonhub/update/apk_installer.dart';
import 'package:toonhub/update/update_cache.dart';
import 'package:toonhub/update/update_checker.dart';
import 'package:toonhub/update/update_flow.dart';
import 'package:toonhub/web/adblock_store.dart';

Map<String, Object?> release(String tag,
        {bool apk = true, bool sha = true, String body = ''}) =>
    {
      'tag_name': tag,
      'name': 'Grand Library $tag — 새 기능',
      'html_url': 'https://github.com/$updateRepo/releases/tag/$tag',
      'draft': false,
      'prerelease': false,
      'body': body,
      'assets': [
        if (apk)
          {
            'name': 'grand-library-$tag.apk',
            'browser_download_url':
                'https://example.com/grand-library-$tag.apk',
            'size': 1234,
          },
        if (apk && sha)
          {
            'name': 'grand-library-$tag.apk.sha256',
            'browser_download_url':
                'https://example.com/grand-library-$tag.apk.sha256',
            'size': 90,
          },
      ],
    };

UpdateChecker checker(HttpResult Function(Uri) f,
        {String current = '1.17.2', DateTime? at}) =>
    UpdateChecker(
        get: (u) async => f(u),
        currentVersion: current,
        now: () => at ?? DateTime(2026, 12, 17, 12));

const notesBody = '''## 대도서관 · Grand Library v1.18.0

### 변경 요약 — 인앱 업데이트

- 앱 시작 시 **새 버전**을 확인해요
- [GitHub Releases](https://github.com) 에서 받아 설치

### 설치

```
apk
```
''';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('버전 비교', () {
    test('태그 · pubspec 형식', () {
      expect(parseVersion('v1.17.2'), [1, 17, 2]);
      expect(parseVersion('1.18.0+40'), [1, 18, 0]);
      expect(parseVersion('v2.0'), [2, 0, 0]);
      expect(parseVersion('v1.18.0-beta.1'), [1, 18, 0]);
      expect(parseVersion('latest'), isNull);
      expect(compareVersions('1.18.0', '1.17.2'), greaterThan(0));
      expect(compareVersions('1.17.10', '1.17.9'), greaterThan(0)); // 문자열 비교 아님
      expect(compareVersions('v1.17.2', '1.17.2'), 0);
      expect(compareVersions('1.9.0', '1.17.2'), lessThan(0));
      expect(compareVersions('garbage', '1.0.0'), 0); // 못 읽으면 새 버전 아님
    });

    test('현재 버전은 pubspec 버전과 같음 (package_info 없이도 정확)', () {
      final pub = File('pubspec.yaml').readAsStringSync();
      final v = RegExp(r'^version:\s*([\d.]+)\+', multiLine: true)
          .firstMatch(pub)!
          .group(1);
      expect(v, appVersion);
    });
  });

  group('릴리스 읽기', () {
    test('.apk · 짝이 맞는 .sha256 고르기', () {
      final r = ReleaseInfo.fromJson(release('v1.18.0'))!;
      expect(r.version, '1.18.0');
      expect(r.apk!.url, endsWith('grand-library-v1.18.0.apk'));
      expect(r.sha256!.name, 'grand-library-v1.18.0.apk.sha256');
      expect(ReleaseInfo.fromJson(release('v1.18.0', apk: false))!.apk, isNull);
      expect(ReleaseInfo.fromJson({...release('v1.18.0'), 'prerelease': true}),
          isNull);
      expect(ReleaseInfo.fromJson('x'), isNull);
    });

    test('릴리스 노트 요약: 마크다운 기호 · 코드 블록 정리, 길면 줄임', () {
      final s = summarizeNotes(notesBody);
      expect(s, contains('변경 요약 — 인앱 업데이트'));
      expect(s, contains('• 앱 시작 시 새 버전을 확인해요'));
      expect(s, contains('• GitHub Releases 에서 받아 설치'));
      expect(s, isNot(contains('**')));
      expect(s, isNot(contains('```')));
      final long = summarizeNotes(List.filled(30, '- 항목').join('\n'));
      expect(long.split('\n').length, 11);
      expect(long, endsWith('…'));
    });
  });

  group('확인 (조용한 실패)', () {
    test('새 버전 + APK → available', () async {
      final r =
          await checker((_) => HttpResult(200, jsonEncode(release('v1.18.0'))))
              .check();
      expect(r.status, UpdateStatus.available);
      expect(r.release!.tag, 'v1.18.0');
    });

    test('같거나 낮은 버전 → 최신', () async {
      for (final tag in ['v1.17.2', 'v1.17.1']) {
        SharedPreferences.setMockInitialValues({});
        final r =
            await checker((_) => HttpResult(200, jsonEncode(release(tag))))
                .check(manual: true);
        expect(r.status, UpdateStatus.upToDate, reason: tag);
      }
    });

    test('APK 가 아직 없으면 안내하지 않음', () async {
      final r = await checker((_) =>
              HttpResult(200, jsonEncode(release('v1.18.0', apk: false))))
          .check(manual: true);
      expect(r.status, UpdateStatus.noApk);
      expect(r.message, contains('APK'));
    });

    test('건너뛴 버전: 자동 확인은 조용히, 수동 확인은 다시 보여 줌', () async {
      SharedPreferences.setMockInitialValues({UpdateChecker.skipKey: '1.18.0'});
      final c = checker((_) => HttpResult(200, jsonEncode(release('v1.18.0'))));
      expect((await c.check()).status, UpdateStatus.skipped);
      expect((await c.check(manual: true)).status, UpdateStatus.available);
      // 그보다 새 버전은 다시 알림
      SharedPreferences.setMockInitialValues({UpdateChecker.skipKey: '1.18.0'});
      final c2 =
          checker((_) => HttpResult(200, jsonEncode(release('v1.18.1'))));
      expect((await c2.check()).status, UpdateStatus.available);
    });

    test('자동 확인은 3시간에 한 번 (호출 제한 아끼기), 수동은 항상', () async {
      var calls = 0;
      var at = DateTime(2026, 12, 17, 12);
      final c = UpdateChecker(
          get: (_) async {
            calls++;
            return HttpResult(200, jsonEncode(release('v1.17.2')));
          },
          currentVersion: '1.17.2',
          now: () => at);
      await c.check();
      at = at.add(const Duration(hours: 1));
      expect((await c.check()).status, UpdateStatus.throttled);
      expect(calls, 1);
      await c.check(manual: true);
      expect(calls, 2);
      at = at.add(const Duration(hours: 4));
      await c.check();
      expect(calls, 3);
    });

    test('호출 제한 · 네트워크 · 서버 오류는 예외 없이 상태로', () async {
      final limited = await checker((_) => const HttpResult(
              403, '{"message":"API rate limit exceeded"}', {
            'x-ratelimit-remaining': '0',
            'x-ratelimit-reset': '1797512400'
          })).check(manual: true);
      expect(limited.status, UpdateStatus.rateLimited);
      expect(limited.message, contains('제한'));
      expect((await checker((_) => const HttpResult(429, '')).check()).status,
          UpdateStatus.rateLimited);
      final net = await UpdateChecker(
              get: (_) async => throw const SocketException('offline'),
              currentVersion: '1.17.2')
          .check(manual: true);
      expect(net.status, UpdateStatus.error);
      expect(net.message, contains('인터넷'));
      expect((await checker((_) => const HttpResult(500, '')).check()).status,
          UpdateStatus.error);
      expect(
          (await checker((_) => const HttpResult(200, 'not json')).check())
              .status,
          UpdateStatus.error);
      // 실패는 '확인한 시각'으로 남기지 않아 다음 시작 때 다시 시도
      final p = await SharedPreferences.getInstance();
      expect(p.getInt(UpdateChecker.lastCheckKey), isNull);
    });

    test('GitHub API 주소 · 헤더용 정보', () {
      expect(latestReleaseApi.toString(),
          'https://api.github.com/repos/sesthemt99-spec/Grand-Library/releases/latest');
    });
  });

  group('다이얼로그 · 흐름', () {
    late GlobalKey<ScaffoldMessengerState> messenger;

    Future<BuildContext> host(WidgetTester t) async {
      messenger = GlobalKey<ScaffoldMessengerState>();
      late BuildContext ctx;
      await t.pumpWidget(MaterialApp(
        scaffoldMessengerKey: messenger,
        home: Scaffold(body: Builder(builder: (c) {
          ctx = c;
          return const SizedBox.expand();
        })),
      ));
      return ctx;
    }

    testWidgets('안내: 현재 · 최신 버전 · 노트 요약 · 버튼 3개, 건너뛰기 저장', (t) async {
      UpdateFlow.checker = checker((_) =>
          HttpResult(200, jsonEncode(release('v1.18.0', body: notesBody))));
      addTearDown(() => UpdateFlow.checker = UpdateChecker.instance);
      final ctx = await host(t);
      UpdateFlow.run(ctx, manual: false);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('update-dialog')), findsOneWidget);
      expect(find.text('현재 버전: v$appVersion'), findsOneWidget);
      expect(find.text('최신 버전: v1.18.0'), findsOneWidget);
      expect(find.textContaining('• 앱 시작 시 새 버전을 확인해요'), findsOneWidget);
      expect(find.text('나중에'), findsOneWidget);
      expect(find.text('이 버전 건너뛰기'), findsOneWidget);
      expect(find.text('업데이트 다운로드'), findsOneWidget);
      await t.tap(find.byKey(const Key('update-skip')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('update-dialog')), findsNothing);
      final p = await SharedPreferences.getInstance();
      expect(p.getString(UpdateChecker.skipKey), '1.18.0');
    });

    testWidgets('나중에: 아무것도 저장하지 않음', (t) async {
      UpdateFlow.checker =
          checker((_) => HttpResult(200, jsonEncode(release('v1.18.0'))));
      addTearDown(() => UpdateFlow.checker = UpdateChecker.instance);
      final ctx = await host(t);
      UpdateFlow.run(ctx, manual: true);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('update-later')));
      await t.pumpAndSettle();
      final p = await SharedPreferences.getInstance();
      expect(p.getString(UpdateChecker.skipKey), isNull);
    });

    testWidgets('자동 확인 실패는 조용히, 수동 확인만 안내', (t) async {
      UpdateFlow.checker =
          UpdateChecker(get: (_) async => throw const SocketException('x'));
      addTearDown(() => UpdateFlow.checker = UpdateChecker.instance);
      final ctx = await host(t);
      await UpdateFlow.run(ctx, manual: false);
      await t.pump();
      expect(find.byType(SnackBar), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      await UpdateFlow.run(ctx, manual: true);
      await t.pump();
      expect(find.textContaining('인터넷 연결'), findsOneWidget);
    });

    testWidgets('수동 확인 · 최신이면 짧게 알림', (t) async {
      UpdateFlow.checker = checker(
          (_) => HttpResult(200, jsonEncode(release('v$appVersion'))),
          current: appVersion);
      addTearDown(() => UpdateFlow.checker = UpdateChecker.instance);
      final ctx = await host(t);
      await UpdateFlow.run(ctx, manual: true);
      await t.pump();
      expect(find.text('최신 버전(v$appVersion)을 쓰고 있어요.'), findsOneWidget);
    });

    testWidgets('앱 시작 자동 확인은 테스트 · 안드로이드 외 기기에선 꺼짐', (t) async {
      expect(UpdateFlow.autoCheckEnabled(), isFalse);
    });
  });

  group('앱 안 다운로드 → 설치 화면', () {
    const ch = MethodChannel('grandlibrary/update');
    late HttpServer server;
    late Directory cache;
    late List<int> apkBytes;
    final calls = <MethodCall>[];
    var canInstall = true;
    var slowStop = false;
    HttpOverrides? savedOverrides;

    setUp(() async {
      // flutter_test 는 모든 HTTP 를 400으로 막아 두므로, 이 묶음만 진짜 로컬 서버로
      savedOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      calls.clear();
      canInstall = true;
      slowStop = false;
      cache = Directory.systemTemp.createTempSync('gl-upd');
      apkBytes = List.generate(200000, (i) => i % 251);
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        if (req.uri.path.endsWith('slow.apk')) {
          // 조금씩 천천히 보내서 진행 중 화면을 볼 수 있게 (취소 확인용)
          req.response.contentLength = apkBytes.length;
          for (var i = 0; i < apkBytes.length; i += 20000) {
            if (slowStop) break;
            req.response.add(
                apkBytes.sublist(i, (i + 20000).clamp(0, apkBytes.length)));
            await req.response.flush();
            await Future<void>.delayed(const Duration(milliseconds: 60));
          }
          try {
            await req.response.close();
          } catch (_) {}
          return;
        }
        if (req.uri.path.endsWith('.apk.sha256')) {
          req.response.write(
              '${sha256.convert(apkBytes)}  grand-library-v1.18.0.apk\n');
        } else if (req.uri.path.endsWith('bad.apk')) {
          req.response.statusCode = 404;
        } else {
          req.response.contentLength = apkBytes.length;
          req.response.add(apkBytes);
        }
        req.response.close();
      });
      ApkInstaller.isAndroid = () => true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ch, (call) async {
        calls.add(call);
        return switch (call.method) {
          'cacheDir' => cache.path,
          'canInstall' => canInstall,
          'install' => true,
          _ => true,
        };
      });
    });

    tearDown(() async {
      slowStop = true;
      HttpOverrides.global = savedOverrides;
      ApkInstaller.isAndroid = () => Platform.isAndroid;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ch, null);
      await server.close(force: true);
      cache.deleteSync(recursive: true);
    });

    /// 실제 소켓 · 파일 작업이 진행되게 잠깐씩 진짜 시간을 흘리며 프레임을 돌려요
    Future<void> waitFor(WidgetTester t, bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)));
        await t.pump();
      }
    }

    ReleaseInfo rel({String file = 'grand-library-v1.18.0.apk', int? size}) {
      final base = 'http://127.0.0.1:${server.port}';
      return ReleaseInfo(
        tag: 'v1.18.0',
        name: 'v1.18.0',
        body: '',
        htmlUrl: '',
        apk: ReleaseAsset(file, '$base/$file', size ?? apkBytes.length),
        sha256: ReleaseAsset('$file.sha256', '$base/$file.sha256', 90),
      );
    }

    testWidgets('받아서 SHA-256 확인 후 캐시 updates/ 의 APK로 설치 화면', (t) async {
      late BuildContext ctx;
      await t.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      UpdateFlow.startDownload(ctx, rel());
      await waitFor(t, () => calls.any((c) => c.method == 'install'));
      await t.pump();
      final install = calls.firstWhere((c) => c.method == 'install');
      final path = (install.arguments as Map)['path'] as String;
      expect(path, '${cache.path}/updates/grand-library-v1.18.0.apk');
      expect(File(path).readAsBytesSync(), apkBytes);
      expect(find.text('설치 화면 다시 열기'), findsOneWidget);
    });

    testWidgets('설치 허용이 꺼져 있으면 설정으로 안내', (t) async {
      canInstall = false;
      late BuildContext ctx;
      await t.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      UpdateFlow.startDownload(ctx, rel());
      await waitFor(
          t,
          () => find
              .byKey(const Key('update-open-settings'))
              .evaluate()
              .isNotEmpty);
      expect(find.byKey(const Key('update-open-settings')), findsOneWidget);
      expect(calls.any((c) => c.method == 'install'), isFalse);
      await t.tap(find.byKey(const Key('update-open-settings')));
      await t.pump();
      expect(calls.any((c) => c.method == 'openInstallSettings'), isTrue);
    });

    testWidgets('받기 실패 · 크기 불일치면 브라우저로 받기 제안 (설치 안 함)', (t) async {
      for (final r in [rel(file: 'bad.apk'), rel(size: 999)]) {
        calls.clear();
        late BuildContext ctx;
        await t.pumpWidget(MaterialApp(home: Builder(builder: (c) {
          ctx = c;
          return const SizedBox();
        })));
        UpdateFlow.startDownload(ctx, r);
        await waitFor(
            t,
            () =>
                find.byKey(const Key('update-browser')).evaluate().isNotEmpty);
        expect(find.byKey(const Key('update-browser')), findsOneWidget);
        expect(calls.any((c) => c.method == 'install'), isFalse);
        expect(Directory('${cache.path}/updates').listSync(), isEmpty);
        await t.tap(find.text('닫기'));
        await t.pumpAndSettle();
      }
    });

    testWidgets('받는 중 진행률 · % · MB 실시간, 취소하면 멈추고 받던 파일 삭제', (t) async {
      late BuildContext ctx;
      await t.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      UpdateFlow.startDownload(ctx, rel(file: 'slow.apk'));
      String pct() => find.byKey(const Key('update-percent')).evaluate().isEmpty
          ? ''
          : (t.widget<Text>(find.byKey(const Key('update-percent'))).data ??
              '');
      // 중간 값이 보일 때까지
      await waitFor(t, () {
        final p = int.tryParse(pct().replaceAll('%', ''));
        return p != null && p > 0 && p < 100;
      });
      final p1 = int.parse(pct().replaceAll('%', ''));
      expect(p1, inInclusiveRange(1, 99));
      final bar = t.widget<LinearProgressIndicator>(
          find.byKey(const Key('update-progress')));
      expect(bar.value, closeTo(p1 / 100, 0.011));
      expect(t.widget<Text>(find.byKey(const Key('update-size'))).data,
          endsWith(' / 0.2 MB'));
      // 시간이 지나면 더 늘어남 (실시간)
      await waitFor(t, () {
        final p = int.tryParse(pct().replaceAll('%', ''));
        return p != null && p > p1;
      });
      expect(int.parse(pct().replaceAll('%', '')), greaterThan(p1));
      final part = File('${cache.path}/updates/slow.apk.part');
      expect(part.existsSync(), isTrue);
      expect(UpdateCache.isHeld(part.path), isTrue); // 받는 중엔 정리 안 됨
      expect(
          await t.runAsync(() => UpdateCache.cleanup(cacheDir: cache.path)), 0);
      await t.tap(find.byKey(const Key('update-cancel')));
      await waitFor(t, () => !part.existsSync());
      expect(find.byKey(const Key('update-download-dialog')), findsNothing);
      expect(part.existsSync(), isFalse);
      expect(calls.any((c) => c.method == 'install'), isFalse);
      expect(UpdateCache.isHeld(part.path), isFalse);
    });

    testWidgets('설치 화면을 연 뒤 창을 닫으면 받은 APK 정리', (t) async {
      late BuildContext ctx;
      await t.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      UpdateFlow.startDownload(ctx, rel());
      await waitFor(t, () => calls.any((c) => c.method == 'install'));
      await t.pump();
      final apk = File('${cache.path}/updates/grand-library-v1.18.0.apk');
      expect(apk.existsSync(), isTrue);
      // 설치 화면에 넘긴 파일은 창이 열려 있는 동안 (다시 열기용) 정리되지 않음
      expect(
          await t.runAsync(() => UpdateCache.cleanup(cacheDir: cache.path)), 0);
      expect(apk.existsSync(), isTrue);
      await t.tap(find.text('닫기'));
      await t.pumpAndSettle();
      expect(apk.existsSync(), isFalse);
    });

    testWidgets('앱 시작 · 앱으로 돌아올 때 남은 APK 자동 정리', (t) async {
      final up = Directory('${cache.path}/updates')..createSync();
      final left = File('${up.path}/grand-library-v1.17.2.apk')
        ..writeAsStringSync('old');
      final savedAuto = UpdateFlow.autoCheckEnabled;
      UpdateFlow.autoCheckEnabled = () => true;
      UpdateFlow.checker = UpdateChecker(
          get: (_) async => throw const SocketException('offline'));
      addTearDown(() {
        UpdateFlow.autoCheckEnabled = savedAuto;
        UpdateFlow.checker = UpdateChecker.instance;
      });
      final nav = GlobalKey<NavigatorState>();
      await t
          .pumpWidget(MaterialApp(navigatorKey: nav, home: const SizedBox()));
      UpdateFlow.scheduleStartupCheck(nav, delay: Duration.zero);
      await waitFor(t, () => !left.existsSync());
      expect(left.existsSync(), isFalse);
      // 설치 화면에서 돌아왔을 때 (다음 실행 전) 남은 파일도
      final again = File('${up.path}/grand-library-v1.18.0.apk')
        ..writeAsStringSync('installed');
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await waitFor(t, () => !again.existsSync());
      expect(again.existsSync(), isFalse);
      await t.pump(const Duration(seconds: 1)); // 시작 확인 타이머 정리
    });
  });

  group('진행률 · 캐시 정리', () {
    test('진행률: 0.0~1.0 · % · MB (전체 크기를 모르면 흐르는 막대)', () {
      const half = DownloadProgress(5 * 1024 * 1024, 10 * 1024 * 1024);
      expect(half.fraction, 0.5);
      expect(half.percent, 50);
      expect(half.percentLabel, '50%');
      expect(half.sizeLabel, '5.0 / 10.0 MB');
      // 다 받기 전엔 100%가 되지 않음
      expect(const DownloadProgress(9999, 10000).percent, 99);
      expect(const DownloadProgress(10000, 10000).percent, 100);
      expect(const DownloadProgress(0, 10000).percentLabel, '0%');
      const unknown = DownloadProgress(3 * 1024 * 1024, 0);
      expect(unknown.fraction, isNull);
      expect(unknown.percentLabel, '');
      expect(unknown.sizeLabel, '3.0 MB');
      expect(const DownloadProgress(20, 10).fraction, 1.0);
    });

    test('정리: 남은 .apk · .part · .sha256 만 지우고 사용 중 파일 · 다른 캐시는 그대로', () async {
      final dir = Directory.systemTemp.createTempSync('gl-cache');
      addTearDown(() => dir.deleteSync(recursive: true));
      final up = Directory('${dir.path}/updates')..createSync();
      File f(String n) => File('${up.path}/$n')..writeAsStringSync('x');
      final old = f('grand-library-v1.17.2.apk');
      final installed = f('grand-library-v1.18.0.apk');
      final sha = f('grand-library-v1.18.0.apk.sha256');
      final stale = f('grand-library-v1.18.1.apk.part');
      final active = f('grand-library-v1.18.2.apk.part');
      final other = f('notes.txt');
      final outside = File('${dir.path}/webview.cache')..writeAsStringSync('x');
      UpdateCache.hold(active.path); // 받는 중
      addTearDown(() => UpdateCache.release(active.path));
      expect(await UpdateCache.cleanup(cacheDir: dir.path), 4);
      expect(old.existsSync() || installed.existsSync() || sha.existsSync(),
          isFalse);
      expect(stale.existsSync(), isFalse);
      expect(active.existsSync(), isTrue);
      expect(other.existsSync(), isTrue);
      expect(outside.existsSync(), isTrue);
      // 폴더가 없거나 안드로이드가 아니면 조용히 0
      expect(await UpdateCache.cleanup(cacheDir: '${dir.path}/none'), 0);
      expect(await UpdateCache.cleanup(), 0);
    });
  });

  group('설정 > 앱 정보 > 업데이트 확인', () {
    late AppStore store;
    setUp(() async {
      store = AppStore();
      await store.load();
      await ReaderSettings.instance.load();
      await LibraryStore.instance.load();
      await NovelSettings.instance.load();
      await AdBlockStore.instance.load();
    });

    testWidgets('버튼으로 바로 확인 (호출 제한이면 안내)', (t) async {
      var calls = 0;
      UpdateFlow.checker = UpdateChecker(get: (_) async {
        calls++;
        return const HttpResult(
            403, 'API rate limit exceeded', {'x-ratelimit-remaining': '0'});
      });
      addTearDown(() => UpdateFlow.checker = UpdateChecker.instance);
      t.view.physicalSize = const Size(900, 1400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
      await t.pump();
      await t.enterText(find.byKey(const Key('settings-search')), '업데이트');
      await t.pumpAndSettle();
      final tile = find.byKey(const Key('settings-update-check'));
      expect(tile, findsOneWidget);
      expect(find.textContaining('현재 v$appVersion'), findsOneWidget);
      await t.tap(tile);
      await t.pumpAndSettle();
      expect(calls, 1);
      expect(find.textContaining('확인 횟수 제한'), findsOneWidget);
    });
  });

  group('Android 설정 (CI 패치)', () {
    test('권한 · FileProvider · 채널 · 의존성, 두 번 실행해도 한 번만', () {
      final dir = Directory.systemTemp.createTempSync('gl-and');
      addTearDown(() => dir.deleteSync(recursive: true));
      final main =
          Directory('${dir.path}/app/src/main/kotlin/com/toonhub/toonhub')
            ..createSync(recursive: true);
      File('${dir.path}/app/src/main/AndroidManifest.xml').writeAsStringSync(
          '<manifest xmlns:android="http://schemas.android.com/apk/res/android">\n'
          '    <application android:label="Grand Library">\n'
          '        <activity android:name=".MainActivity"/>\n'
          '    </application>\n</manifest>\n');
      File('${main.path}/MainActivity.kt').writeAsStringSync(
          'package com.toonhub.toonhub\n\nimport io.flutter.embedding.android.FlutterActivity\n\n'
          'class MainActivity : FlutterActivity()\n');
      File('${dir.path}/app/build.gradle.kts').writeAsStringSync(
          'android {\n}\n\nflutter {\n    source = "../.."\n}\n');
      for (var i = 0; i < 2; i++) {
        final r = Process.runSync(
            'python3', ['tool/android_update_install.py', dir.path]);
        expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
      }
      final mf = File('${dir.path}/app/src/main/AndroidManifest.xml')
          .readAsStringSync();
      expect('REQUEST_INSTALL_PACKAGES'.allMatches(mf).length, 1);
      expect('androidx.core.content.FileProvider'.allMatches(mf).length, 1);
      expect(mf, contains(r'${applicationId}.update_files'));
      expect(mf.indexOf('<provider'), lessThan(mf.indexOf('</application>')));
      final act = File('${main.path}/MainActivity.kt').readAsStringSync();
      expect(act, startsWith('package com.toonhub.toonhub'));
      expect(act, contains('"grandlibrary/update"'));
      for (final m in [
        'cacheDir',
        'canInstall',
        'openInstallSettings',
        'install'
      ]) {
        expect(act, contains('"$m"'));
      }
      expect(act, contains('application/vnd.android.package-archive'));
      expect(
          File('${dir.path}/app/src/main/res/xml/update_file_paths.xml')
              .readAsStringSync(),
          contains('path="updates/"'));
      final g = File('${dir.path}/app/build.gradle.kts').readAsStringSync();
      expect('androidx.core:core-ktx'.allMatches(g).length, 1);
      final wf = File('.github/workflows/build-apk.yml').readAsStringSync();
      expect(wf, contains('python3 tool/android_update_install.py android'));
    });
  });
}
