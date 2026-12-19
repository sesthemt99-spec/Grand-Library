import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:toonhub/reader/library_screen.dart';
import 'package:toonhub/reader/library_store.dart';
import 'package:toonhub/reader/reader_settings.dart';
import 'package:toonhub/reader/storage_access.dart';

const _g = PermissionStatus.granted;
const _d = PermissionStatus.denied;
const _p = PermissionStatus.permanentlyDenied;
const _l = PermissionStatus.limited;

void main() {
  final sa = StorageAccess.instance;
  tearDown(sa.debugReset);

  group('권한 상태 합치기', () {
    test('기기 버전에 안 맞는 쪽은 거부로 오므로 하나라도 허용이면 허용', () {
      expect(combineMediaStatus([_g, _d]), MediaAccess.granted); // 13+: photos
      expect(
          combineMediaStatus([_d, _g]), MediaAccess.granted); // 12 이하: storage
      expect(combineMediaStatus([_l, _d]), MediaAccess.limited); // 14+ 선택한 사진만
      expect(combineMediaStatus([_p, _d]), MediaAccess.permanentlyDenied);
      expect(combineMediaStatus([PermissionStatus.restricted, _d]),
          MediaAccess.permanentlyDenied);
      expect(combineMediaStatus([_d, _d]), MediaAccess.denied);
      expect(MediaAccess.limited.canRead, isTrue);
      expect(MediaAccess.limited.needsSettings, isTrue);
      expect(MediaAccess.denied.needsSettings, isFalse);
    });

    test('공용 저장공간만 권한이 필요해요', () {
      expect(isSharedStoragePath('/storage/emulated/0/대도서관/다크 게더링'), isTrue);
      expect(isSharedStoragePath('/storage/1234-ABCD/만화'), isTrue);
      expect(isSharedStoragePath('/sdcard/Download/x'), isTrue);
      expect(
          isSharedStoragePath(
              '/storage/emulated/0/Android/data/com.toonhub.toonhub/files/a'),
          isFalse);
      expect(
          isSharedStoragePath('/data/user/0/com.toonhub.toonhub/cache/picked'),
          isFalse);
      expect(isSharedStoragePath('/tmp/x'), isFalse);
    });

    test('안드로이드가 아니거나 앱 폴더면 묻지 않아요 · 허용돼 있으면 다시 묻지 않아요', () async {
      var asked = 0;
      sa.isAndroid = () => false;
      sa.requestStatus = () async {
        asked++;
        return [_g, _d];
      };
      expect(await sa.ensure('/storage/emulated/0/a'), MediaAccess.notNeeded);
      sa.isAndroid = () => true;
      expect(await sa.ensure('/data/user/0/x'), MediaAccess.notNeeded);
      sa.readStatus = () async => [_g, _d];
      expect(await sa.ensure('/storage/emulated/0/a'), MediaAccess.granted);
      sa.readStatus = () async => [_p, _d];
      expect(await sa.ensure('/storage/emulated/0/a'),
          MediaAccess.permanentlyDenied);
      expect(asked, 0);
      sa.readStatus = () async => [_d, _d];
      expect(await sa.ensure('/storage/emulated/0/a'), MediaAccess.granted);
      expect(asked, 1);
      sa.requestStatus = () async => throw PlatformException(code: 'x');
      expect(await sa.ensure('/storage/emulated/0/a'), MediaAccess.denied);
    });
  });

  group('폴더 열기 흐름', () {
    late Directory dir;
    var requests = 0, settingsOpened = 0;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await ReaderSettings.instance.load();
      await LibraryStore.instance.load();
      final m =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      for (final name in ['toggle', 'isEnabled']) {
        m.setMockMessageHandler(
          'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.$name',
          (_) async => const StandardMessageCodec()
              .encodeMessage(<Object?>[name == 'isEnabled' ? false : null]),
        );
      }
      dir = Directory.systemTemp.createTempSync('perm_folder');
      requests = 0;
      settingsOpened = 0;
      sa.isAndroid = () => true;
      sa.isShared = (_) => true;
      sa.openSettings = () async {
        settingsOpened++;
        return true;
      };
    });
    tearDown(() => dir.deleteSync(recursive: true));

    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 40; i++) {
        await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)));
        await t.pump();
      }
    }

    Future<void> start(WidgetTester t) async {
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => LibraryPage.openPath(ctx, dir.path),
                child: const Text('열기'),
              ),
            ),
          ),
        ),
      ));
      await t.tap(find.text('열기'));
      await settle(t);
    }

    testWidgets('거부 → 안내 → 권한 허용 → 다시 열기', (t) async {
      var granted = false;
      sa.readStatus = () async => granted ? [_g, _d] : [_d, _d];
      sa.requestStatus = () async {
        requests++;
        return requests >= 2 ? [_g, _d] : [_d, _d]; // 처음 자동 요청은 거부, 안내에서 허용
      };
      await start(t);
      expect(requests, 1);
      expect(find.byKey(const Key('media-permission-dialog')), findsOneWidget);
      expect(find.text('사진 접근 권한이 필요해요'), findsOneWidget);
      expect(
          LibraryStore.instance[dir.path], isNull); // 막힌 폴더는 서재에 0쪽으로 남기지 않아요

      granted = true;
      await t.tap(find.byKey(const Key('media-permission-retry')));
      await settle(t);
      expect(requests, 2);
      // 정말 빈 폴더(권한 있음)는 뷰어의 빈 폴더 안내로
      expect(find.byKey(const Key('reader-empty')), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('다시 묻지 않음 → 설정 열기 (뷰어로 가지 않음)', (t) async {
      sa.readStatus = () async => [_p, _d];
      sa.requestStatus = () async {
        requests++;
        return [_p, _d];
      };
      await start(t);
      expect(requests, 0);
      expect(
          find.byKey(const Key('media-permission-settings')), findsOneWidget);
      await t.tap(find.byKey(const Key('media-permission-settings')));
      await settle(t);
      expect(settingsOpened, 1);
      expect(find.byKey(const Key('reader-empty')), findsNothing);
      expect(find.byKey(const Key('media-permission-dialog')), findsNothing);
    });

    testWidgets('선택한 사진만 + 0장 → 설정 안내 · 닫기', (t) async {
      sa.readStatus = () async => [_l, _d];
      await start(t);
      expect(find.text('일부 사진만 허용돼 있어요'), findsOneWidget);
      await t.tap(find.text('닫기'));
      await settle(t);
      expect(find.byKey(const Key('media-permission-dialog')), findsNothing);
      expect(find.byKey(const Key('reader-empty')), findsNothing);
    });

    testWidgets('그림이 읽히면 안내 없이 바로 뷰어', (t) async {
      File('${dir.path}/1.jpg').writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9]);
      sa.readStatus = () async => [_g, _d];
      await start(t);
      expect(find.byKey(const Key('media-permission-dialog')), findsNothing);
      expect(find.byKey(const Key('reader-empty')), findsNothing);
      expect(LibraryStore.instance[dir.path]?.pageCount, 1);
    });
  });

  group('매니페스트 패치 (CI)', () {
    test('권한 · legacy 플래그, 업데이트 패치와 함께 두 번 실행해도 한 번만', () {
      final d = Directory.systemTemp.createTempSync('gl-media');
      addTearDown(() => d.deleteSync(recursive: true));
      final main =
          Directory('${d.path}/app/src/main/kotlin/com/toonhub/toonhub')
            ..createSync(recursive: true);
      File('${d.path}/app/src/main/AndroidManifest.xml').writeAsStringSync(
          '<manifest xmlns:android="http://schemas.android.com/apk/res/android">\n'
          '    <uses-permission android:name="android.permission.INTERNET"/>\n'
          '    <application android:label="Grand Library">\n'
          '        <activity android:name=".MainActivity"/>\n'
          '    </application>\n</manifest>\n');
      File('${main.path}/MainActivity.kt').writeAsStringSync(
          'package com.toonhub.toonhub\n\nclass MainActivity : FlutterActivity()\n');
      File('${d.path}/app/build.gradle.kts').writeAsStringSync(
          'android {\n}\n\nflutter {\n    source = "../.."\n}\n');
      for (var i = 0; i < 2; i++) {
        for (final s in [
          'tool/android_update_install.py',
          'tool/android_media_permission.py'
        ]) {
          final r = Process.runSync('python3', [s, d.path]);
          expect(r.exitCode, 0, reason: '$s ${r.stdout}${r.stderr}');
        }
      }
      final mf =
          File('${d.path}/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect('android.permission.READ_MEDIA_IMAGES'.allMatches(mf).length, 1);
      expect('READ_MEDIA_VISUAL_USER_SELECTED'.allMatches(mf).length, 1);
      expect(
          mf,
          contains(
              '"android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32"'));
      expect('requestLegacyExternalStorage'.allMatches(mf).length, 1);
      expect(mf, isNot(contains('MANAGE_EXTERNAL_STORAGE')));
      expect(
          'REQUEST_INSTALL_PACKAGES'.allMatches(mf).length, 1); // 업데이트 패치 그대로
      expect(mf.indexOf('READ_MEDIA_IMAGES'),
          lessThan(mf.indexOf('<application')));
    });

    test('빌드된 APK 매니페스트 확인 (aapt2 dump)', () {
      final d = Directory.systemTemp.createTempSync('gl-dump');
      addTearDown(() => d.deleteSync(recursive: true));
      int run(String dump) {
        final f = File('${d.path}/m.txt')..writeAsStringSync(dump);
        return Process.runSync('python3',
            ['tool/android_media_permission.py', 'verify', f.path]).exitCode;
      }

      const ok = 'A: android:name="android.permission.READ_EXTERNAL_STORAGE"\n'
          'A: android:name="android.permission.READ_MEDIA_IMAGES"\n'
          'A: android:name="android.permission.READ_MEDIA_VISUAL_USER_SELECTED"\n';
      expect(run(ok), 0);
      expect(run(ok.replaceAll('READ_MEDIA_IMAGES', 'X')), 1);
      expect(
          run('${ok}A: android:name="android.permission.MANAGE_EXTERNAL_STORAGE"\n'),
          1);
    });

    test('워크플로가 패치 · 확인을 불러요', () {
      final wf = File('.github/workflows/build-apk.yml').readAsStringSync();
      expect(wf, contains('python3 tool/android_media_permission.py android'));
      expect(wf, contains('python3 tool/android_media_permission.py verify'));
      expect(wf.indexOf('android_update_install.py android'),
          lessThan(wf.indexOf('android_media_permission.py android')));
    });
  });
}
