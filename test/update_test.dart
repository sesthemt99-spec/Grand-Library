import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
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
import 'package:toonhub/update/update_controller.dart';
import 'package:toonhub/update/update_flow.dart';
import 'package:toonhub/update/update_state.dart';
import 'package:toonhub/update/updater_store.dart';
import 'package:toonhub/web/adblock_store.dart';

Map<String, Object?> release(String tag,
        {bool apk = true,
        bool sha = true,
        String body = '',
        bool pre = false}) =>
    {
      'tag_name': tag,
      'name': 'Grand Library $tag',
      'html_url': 'https://github.com/$updateRepo/releases/tag/$tag',
      'draft': false,
      'prerelease': pre,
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

/// 가짜 GitHub API (보낸 헤더 기록)
class FakeApi {
  final List<Map<String, String>> sent = [];
  HttpResult Function(Map<String, String> headers) reply;
  FakeApi(this.reply);
  Future<HttpResult> call(Uri u,
      {Map<String, String> headers = const {}}) async {
    sent.add(headers);
    return reply(headers);
  }
}

const manifestDump = """
N: android=http://schemas.android.com/apk/res/android (line=2)
  E: manifest (line=2)
    A: package="com.toonhub.toonhub" (Raw: "com.toonhub.toonhub")
    E: uses-permission (line=3)
      A: android:name(0x01010003)="android.permission.REQUEST_INSTALL_PACKAGES" (Raw: "android.permission.REQUEST_INSTALL_PACKAGES")
    E: application (line=5)
      E: provider (line=9)
        A: android:name(0x01010003)="androidx.core.content.FileProvider" (Raw: "androidx.core.content.FileProvider")
        A: android:authorities(0x01010018)="com.toonhub.toonhub.update_files" (Raw: "com.toonhub.toonhub.update_files")
""";

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    UpdateController.instance.debugReset();
  });

  group('상태머신 · 오류 코드', () {
    test('8단계 · 13종', () {
      expect(UpdatePhase.values.map((e) => e.name), [
        'idle',
        'checking',
        'available',
        'downloading',
        'verifying',
        'readyToInstall',
        'upToDate',
        'failed'
      ]);
      expect(UpdateErrorCode.values.length, 13);
    });

    test('설치 준비(readyToInstall)로는 확인(verifying)에서만', () {
      for (final from in UpdatePhase.values) {
        expect(canTransition(from, UpdatePhase.readyToInstall),
            from == UpdatePhase.verifying || from == UpdatePhase.readyToInstall,
            reason: from.name);
      }
      expect(canTransition(UpdatePhase.idle, UpdatePhase.downloading), isFalse);
      expect(canTransition(UpdatePhase.verifying, UpdatePhase.failed), isTrue);
      expect(
          canTransition(UpdatePhase.failed, UpdatePhase.downloading), isTrue);
    });
  });

  group('버전 · 태그', () {
    test('비교 · RC 태그 구분', () {
      expect(compareVersions('1.17.10', '1.17.9'), greaterThan(0));
      expect(compareVersions('v1.17.2', '1.17.2'), 0);
      expect(isPrereleaseTag('v1.20.0-rc.1'), isTrue);
      expect(isPrereleaseTag('1.20.0-beta'), isTrue);
      expect(isPrereleaseTag('v1.20.0'), isFalse);
    });

    test('프리릴리스 표시 · RC 태그는 정식 업데이트로 안 봄 · .sha256 짝', () {
      expect(ReleaseInfo.fromJson(release('v1.20.0', pre: true)), isNull);
      expect(ReleaseInfo.fromJson(release('v1.20.0-rc.1')), isNull);
      final r = ReleaseInfo.fromJson(release('v1.20.0'))!;
      expect(r.sha256!.name, 'grand-library-v1.20.0.apk.sha256');
      expect(
          ReleaseInfo.fromJson(release('v1.20.0', sha: false))!.sha256, isNull);
      expect(parseSha256File('${'a' * 64}  x.apk\n'), 'a' * 64);
      expect(parseSha256File('zzz'), isNull);
      expect(parseSha256File(''), isNull);
    });

    test('현재 버전 = pubspec 버전 · 노트 요약', () {
      final v = RegExp(r'^version:\s*([\d.]+)\+', multiLine: true)
          .firstMatch(File('pubspec.yaml').readAsStringSync())!
          .group(1);
      expect(v, appVersion);
      expect(
          summarizeNotes('### 변경\n- **새** 기능\n```\nx\n```'), '변경\n• 새 기능\nx');
    });
  });

  group('저장소 (grand_library_updater: 네임스페이스)', () {
    test('예전 키를 옮기고, 새 키는 모두 네임스페이스 안', () async {
      SharedPreferences.setMockInitialValues({
        'update.skipVersion': '1.18.0',
        'update.lastCheckMs': 5,
        'other': 1
      });
      final s = await UpdaterStore.open();
      expect(s.skippedVersion, '1.18.0');
      expect(s.lastCheck!.millisecondsSinceEpoch, 5);
      s.saveResponse('"e1"', '{}');
      s.setCooldown(DateTime(2030), 'HTTP 403');
      final p = await SharedPreferences.getInstance();
      final keys = p.getKeys().where((k) => k != 'other');
      expect(keys.length, 6);
      for (final k in keys) {
        expect(k, startsWith('grand_library_updater:'));
      }
      expect(p.containsKey('update.skipVersion'), isFalse);
    });

    test('쿨다운 끝: Retry-After(초 · 날짜) → X-RateLimit-Reset → 기본 · 최대 6시간', () {
      final now = DateTime.utc(2026, 12, 19, 1);
      expect(cooldownUntilFrom({'retry-after': '120'}, now),
          now.add(const Duration(minutes: 2)));
      expect(
          cooldownUntilFrom(
              {'retry-after': 'Sat, 19 Dec 2026 01:30:00 GMT'}, now),
          DateTime.utc(2026, 12, 19, 1, 30));
      final reset = now.add(const Duration(minutes: 40));
      expect(
          cooldownUntilFrom({
            'x-ratelimit-reset': '${reset.millisecondsSinceEpoch ~/ 1000}'
          }, now)
              .isAtSameMomentAs(reset),
          isTrue);
      expect(cooldownUntilFrom({}, now), now.add(const Duration(minutes: 15)));
      expect(cooldownUntilFrom({'retry-after': '999999'}, now),
          now.add(const Duration(hours: 6)));
    });
  });

  group('확인 (ETag · 쿨다운)', () {
    var t = DateTime(2026, 12, 19, 12);
    UpdateChecker checker(FakeApi api, {String current = '1.19.0'}) =>
        UpdateChecker(get: api.call, currentVersion: current, now: () => t);

    setUp(() => t = DateTime(2026, 12, 19, 12));

    test('새 버전 · 최신 · APK 없음 · 건너뛴 버전', () async {
      final api =
          FakeApi((_) => HttpResult(200, jsonEncode(release('v1.20.0'))));
      expect((await checker(api).check()).phase, UpdatePhase.available);
      SharedPreferences.setMockInitialValues({});
      expect(
          (await checker(FakeApi(
                      (_) => HttpResult(200, jsonEncode(release('v1.19.0')))))
                  .check(manual: true))
              .phase,
          UpdatePhase.upToDate);
      final noApk = await checker(FakeApi((_) =>
              HttpResult(200, jsonEncode(release('v1.20.0', apk: false)))))
          .check(manual: true);
      expect(noApk.error, UpdateErrorCode.noApkAsset);
      SharedPreferences.setMockInitialValues({UpdaterStore.skipKey: '1.20.0'});
      final c = checker(api);
      expect((await c.check()).skipped, isTrue);
      expect((await c.check(manual: true)).skipped, isFalse);
    });

    test('ETag: 저장 → If-None-Match → 304 면 저장한 본문으로', () async {
      final api = FakeApi((h) => h['If-None-Match'] == '"abc"'
          ? const HttpResult(304, '')
          : HttpResult(200, jsonEncode(release('v1.20.0')), {'etag': '"abc"'}));
      final c = checker(api);
      final r1 = await c.check(manual: true);
      expect(r1.fromCache, isFalse);
      expect(api.sent.last.containsKey('If-None-Match'), isFalse);
      final r2 = await c.check(manual: true);
      expect(api.sent.last['If-None-Match'], '"abc"');
      expect(r2.fromCache, isTrue);
      expect(r2.phase, UpdatePhase.available);
      expect(r2.release!.tag, 'v1.20.0');
      // 캐시가 망가졌으면 버리고 다음엔 새로
      final p = await SharedPreferences.getInstance();
      await p.setString(UpdaterStore.bodyKey, 'broken');
      expect(
          (await c.check(manual: true)).error, UpdateErrorCode.invalidResponse);
      await c.check(manual: true);
      expect(api.sent.last.containsKey('If-None-Match'), isFalse);
    });

    test('403/429: 쿨다운 저장 → 그동안 네트워크 안 씀(수동도) → 끝나면 다시', () async {
      var limited = true;
      final api = FakeApi((_) => limited
          ? const HttpResult(403, 'API rate limit exceeded',
              {'x-ratelimit-remaining': '0', 'retry-after': '600'})
          : HttpResult(200, jsonEncode(release('v1.20.0'))));
      final c = checker(api);
      final r1 = await c.check(manual: true);
      expect(r1.error, UpdateErrorCode.rateLimited);
      expect(r1.retryAt, t.add(const Duration(minutes: 10)));
      expect(r1.message, contains('10분 뒤'));
      expect((await UpdaterStore.open()).cooldownUntil,
          t.add(const Duration(minutes: 10)));
      limited = false;
      t = t.add(const Duration(minutes: 5));
      expect((await c.check(manual: true)).error, UpdateErrorCode.rateLimited);
      expect(api.sent.length, 1); // 쿨다운 중엔 호출 안 함
      t = t.add(const Duration(minutes: 6));
      expect((await c.check(manual: true)).phase, UpdatePhase.available);
      expect(api.sent.length, 2);
      expect((await UpdaterStore.open()).cooldownUntil, isNull);
      SharedPreferences.setMockInitialValues({});
      expect(
          (await checker(FakeApi((_) => const HttpResult(429, ''))).check())
              .error,
          UpdateErrorCode.rateLimited);
      SharedPreferences.setMockInitialValues({});
      expect(
          (await checker(FakeApi((_) => const HttpResult(403, 'forbidden')))
                  .check())
              .error,
          UpdateErrorCode.httpError);
    });

    test('연결 · 시간 초과 · 서버 오류는 코드로 (예외 없음), 자동 확인 간격', () async {
      final net = UpdateChecker(
          get: (u, {headers = const {}}) async =>
              throw const UpdateFailure(UpdateErrorCode.network));
      expect((await net.check(manual: true)).error, UpdateErrorCode.network);
      final slow = UpdateChecker(
          get: (u, {headers = const {}}) async => throw TimeoutException('x'));
      expect((await slow.check(manual: true)).error, UpdateErrorCode.timeout);
      expect(
          (await checker(FakeApi((_) => const HttpResult(500, ''))).check())
              .error,
          UpdateErrorCode.httpError);
      final api =
          FakeApi((_) => HttpResult(200, jsonEncode(release('v1.19.0'))));
      await checker(api).check();
      t = t.add(const Duration(hours: 1));
      expect((await checker(api).check()).throttled, isTrue);
      expect(api.sent.length, 1);
    });
  });

  group('다운로드 (Range 이어받기 · SHA-256 강제)', () {
    late HttpServer server;
    late Directory cache;
    late List<int> bytes;
    late String hash;
    final ranges = <String?>[];
    var mode = 'range'; // range · ignore · 416 · drop
    var dropAt = 0;
    HttpOverrides? saved;

    setUp(() async {
      saved = HttpOverrides.current;
      HttpOverrides.global = null;
      cache = Directory.systemTemp.createTempSync('gl-dl');
      bytes = List.generate(300000, (i) => (i * 7) % 251);
      hash = sha256.convert(bytes).toString();
      ranges.clear();
      mode = 'range';
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final res = req.response;
        if (req.uri.path.endsWith('.sha256')) {
          res.write('$hash  app.apk\n');
          await res.close();
          return;
        }
        final range = req.headers.value(HttpHeaders.rangeHeader);
        ranges.add(range);
        var start = 0;
        if (range != null && mode != 'ignore') {
          start =
              int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
          if (mode == '416') {
            mode = 'range'; // 한 번만
            res.statusCode = 416;
            await res.close();
            return;
          }
          res.statusCode = 206;
        }
        final body = bytes.sublist(start);
        res.contentLength = body.length;
        if (mode == 'drop') {
          // 일부만 보내고 연결 끊기 (길이가 모자란 채로 닫음)
          res.add(body.sublist(0, dropAt));
          await res.flush();
          try {
            await res.close();
          } catch (_) {}
          return;
        }
        res.add(body);
        await res.close();
      });
    });

    tearDown(() async {
      HttpOverrides.global = saved;
      await server.close(force: true);
      cache.deleteSync(recursive: true);
    });

    ApkDownload dl({Future<String?> Function()? expected, int? size}) {
      final base = 'http://127.0.0.1:${server.port}';
      return ApkDownload(
        ReleaseAsset('app.apk', '$base/app.apk', size ?? bytes.length),
        sha256Asset: ReleaseAsset('app.apk.sha256', '$base/app.apk.sha256', 80),
        dir: cache.path,
        expectedSha256: expected,
      );
    }

    File part() => File('${cache.path}/updates/app.apk.part');
    File apk() => File('${cache.path}/updates/app.apk');
    final mismatch = isA<UpdateFailure>()
        .having((e) => e.code, 'code', UpdateErrorCode.checksumMismatch);

    test('받기 → 확인 성공 → .apk (보호됨)', () async {
      final d = dl();
      final out = await d.verify(await d.download((_) {}));
      expect(out.path, apk().path);
      expect(out.readAsBytesSync(), bytes);
      expect(part().existsSync(), isFalse);
      expect(UpdateCache.isHeld(out.path), isTrue);
      UpdateCache.release(out.path, delete: true);
    });

    test('.sha256 없음(expected == null) → 파일 삭제 + checksumMismatch', () async {
      final d = dl(expected: () async => null);
      final p = await d.download((_) {});
      await expectLater(d.verify(p), throwsA(mismatch));
      expect(part().existsSync(), isFalse);
      expect(apk().existsSync(), isFalse);
      // 자산 자체가 없을 때도 (기본 확인값 가져오기)
      final base = 'http://127.0.0.1:${server.port}';
      final noAsset = ApkDownload(
          ReleaseAsset('app.apk', '$base/app.apk', bytes.length),
          dir: cache.path);
      await expectLater(
          noAsset.verify(await noAsset.download((_) {})), throwsA(mismatch));
      expect(part().existsSync(), isFalse);
    });

    test('해시 불일치 → 파일 삭제 + checksumMismatch', () async {
      final d = dl(expected: () async => 'f' * 64);
      final p = await d.download((_) {});
      await expectLater(d.verify(p), throwsA(mismatch));
      expect(part().existsSync(), isFalse);
      expect(apk().existsSync(), isFalse);
    });

    test('남은 .part 는 Range 로 이어받기 (206)', () async {
      Directory('${cache.path}/updates').createSync();
      part().writeAsBytesSync(bytes.sublist(0, 120000));
      final seen = <DownloadProgress>[];
      final d = dl();
      final p = await d.download(seen.add);
      expect(ranges.last, 'bytes=120000-');
      expect(seen.first.resumedFrom, 120000);
      expect(seen.last.received, bytes.length);
      expect((await d.verify(p)).readAsBytesSync(), bytes);
    });

    test('서버가 Range 를 무시(200)하면 처음부터 다시', () async {
      mode = 'ignore';
      Directory('${cache.path}/updates').createSync();
      part().writeAsBytesSync(List.filled(5000, 9)); // 잘못된 조각
      final d = dl();
      final p = await d.download((_) {});
      expect((await d.verify(p)).readAsBytesSync(), bytes);
    });

    test('416 이면 .part 버리고 한 번 처음부터', () async {
      mode = '416';
      Directory('${cache.path}/updates').createSync();
      part().writeAsBytesSync(bytes.sublist(0, 1000));
      final d = dl();
      final p = await d.download((_) {});
      expect(ranges, ['bytes=1000-', null]);
      expect((await d.verify(p)).readAsBytesSync(), bytes);
    });

    test('연결이 끊기면 .part 를 남겨 다음에 이어받기', () async {
      mode = 'drop';
      dropAt = 100000;
      await expectLater(dl().download((_) {}), throwsA(isA<UpdateFailure>()));
      expect(part().existsSync(), isTrue);
      final kept = part().lengthSync();
      expect(kept, greaterThan(0));
      mode = 'range';
      final d2 = dl();
      final p = await d2.download((_) {});
      expect(ranges.last, 'bytes=$kept-');
      expect((await d2.verify(p)).readAsBytesSync(), bytes);
    });

    test('기대보다 큰 .part 는 버림 · 크기가 다르면 sizeMismatch 후 삭제', () async {
      Directory('${cache.path}/updates').createSync();
      part().writeAsBytesSync(List.filled(bytes.length + 10, 1));
      final p = await dl().download((_) {});
      expect(p.lengthSync(), bytes.length);
      p.deleteSync();
      await expectLater(
          dl(size: 999).download((_) {}),
          throwsA(isA<UpdateFailure>()
              .having((e) => e.code, 'code', UpdateErrorCode.sizeMismatch)));
      expect(part().existsSync(), isFalse);
    });
  });

  group('전역 정리 (앱 시작 · 재진입)', () {
    test('고아 .part(24시간) · 설치 끝났거나 만료(6시간) APK · 짝 잃은 .sha256', () async {
      final dir = Directory.systemTemp.createTempSync('gl-sweep');
      addTearDown(() => dir.deleteSync(recursive: true));
      final up = Directory('${dir.path}/updates')..createSync();
      final now = DateTime(2026, 12, 19, 12);
      File f(String path, Duration age) => File(path)
        ..writeAsStringSync('x')
        ..setLastModifiedSync(now.subtract(age));
      final oldPart = f('${up.path}/grand-library-v1.20.0.apk.part',
          const Duration(hours: 25));
      final freshPart = f('${up.path}/grand-library-v1.21.0.apk.part',
          const Duration(hours: 1));
      final freshSha = f('${up.path}/grand-library-v1.21.0.apk.sha256',
          const Duration(hours: 1));
      final heldPart = f(
          '${up.path}/grand-library-v1.22.0.apk.part', const Duration(days: 3));
      final installed =
          f('${up.path}/grand-library-v1.19.0.apk', const Duration(minutes: 5));
      final newer =
          f('${up.path}/grand-library-v1.20.0.apk', const Duration(hours: 1));
      final newerSha = f('${up.path}/grand-library-v1.20.0.apk.sha256',
          const Duration(hours: 1));
      final expired =
          f('${up.path}/grand-library-v1.23.0.apk', const Duration(hours: 7));
      final orphanSha = f('${up.path}/grand-library-v1.18.0.apk.sha256',
          const Duration(hours: 1));
      final rootStray =
          f('${dir.path}/legacy.apk.part', const Duration(days: 2));
      final other = f('${dir.path}/webview.db', const Duration(days: 30));
      UpdateCache.hold(heldPart.path);
      addTearDown(() => UpdateCache.release(heldPart.path));
      final n = await UpdateCache.sweep(
          cacheDir: dir.path, now: now, currentVersion: '1.19.0');
      expect(n, 5);
      for (final gone in [oldPart, installed, expired, orphanSha, rootStray]) {
        expect(gone.existsSync(), isFalse, reason: gone.path);
      }
      for (final kept in [
        freshPart,
        freshSha,
        heldPart,
        newer,
        newerSha,
        other
      ]) {
        expect(kept.existsSync(), isTrue, reason: kept.path);
      }
      expect(await UpdateCache.sweep(cacheDir: '${dir.path}/none'), 0);
      expect(await UpdateCache.sweep(), 0); // 안드로이드가 아니면 아무것도 안 함
    });

    test('진행률 표시 값', () {
      const half = DownloadProgress(5 * 1024 * 1024, 10 * 1024 * 1024);
      expect(half.percentLabel, '50%');
      expect(half.sizeLabel, '5.0 / 10.0 MB');
      expect(const DownloadProgress(9999, 10000).percent, 99);
      expect(const DownloadProgress(3, 0).fraction, isNull);
    });
  });

  group('컨트롤러 (단일 상태)', () {
    late Directory cache;
    setUp(() {
      cache = Directory.systemTemp.createTempSync('gl-ctl');
      UpdateController.instance.cacheDir = () async => cache.path;
    });
    tearDown(() => cache.deleteSync(recursive: true));

    UpdateController ctl() {
      final c = UpdateController.instance;
      c.checker = UpdateChecker(
          get: FakeApi((_) => HttpResult(200, jsonEncode(release('v1.20.0'))))
              .call,
          currentVersion: '1.19.0');
      return c;
    }

    ApkDownload Function(String) fake(List<int> data, String? expected) =>
        (dir) => FakeDownload(dir, data, expected);

    test('확인 → 받기 → 확인 → 설치 준비 (순서대로)', () async {
      final c = ctl();
      final phases = <UpdatePhase>[];
      c.addListener(() {
        if (phases.isEmpty || phases.last != c.phase) phases.add(c.phase);
      });
      await c.check(manual: true);
      final data = utf8.encode('apk-bytes');
      await c.download(make: fake(data, sha256.convert(data).toString()));
      expect(phases, [
        UpdatePhase.checking,
        UpdatePhase.available,
        UpdatePhase.downloading,
        UpdatePhase.verifying,
        UpdatePhase.readyToInstall,
      ]);
      expect(File(c.state.apkPath!).readAsBytesSync(), data);
    });

    test('.sha256 없음 · 불일치면 설치 준비로 안 가고 failed(checksumMismatch) · 파일 없음',
        () async {
      for (final expected in [null, 'e' * 64]) {
        UpdateController.instance.debugReset();
        UpdateController.instance.cacheDir = () async => cache.path;
        final c = ctl();
        final seen = <UpdatePhase>{};
        c.addListener(() => seen.add(c.phase));
        await c.check(manual: true);
        await c.download(make: fake(utf8.encode('x'), expected));
        expect(c.phase, UpdatePhase.failed);
        expect(c.state.error, UpdateErrorCode.checksumMismatch);
        expect(c.state.apkPath, isNull);
        expect(seen, isNot(contains(UpdatePhase.readyToInstall)));
        final up = Directory('${cache.path}/updates');
        expect(up.existsSync() ? up.listSync() : const [], isEmpty);
      }
    });

    test('권한 거부 → 준비 상태 유지 + 이유, 허용 후 다시 부르면 설치', () async {
      final c = ctl();
      var allowed = false;
      File? installed;
      c.canInstall = () async => allowed;
      c.installApk = (f) async {
        installed = f;
        return true;
      };
      await c.check(manual: true);
      final data = utf8.encode('ok');
      await c.download(make: fake(data, sha256.convert(data).toString()));
      await c.install();
      expect(c.phase, UpdatePhase.readyToInstall);
      expect(c.state.error, UpdateErrorCode.installPermissionDenied);
      expect(c.state.installBlocked, isTrue);
      expect(File(c.state.apkPath!).existsSync(), isTrue); // 파일 그대로
      allowed = true;
      await c.install();
      expect(c.state.error, isNull);
      expect(installed!.path, c.state.apkPath);
      c.finish();
      expect(c.phase, UpdatePhase.idle);
      expect(installed!.existsSync(), isFalse);
    });

    test('안드로이드가 아니면 unsupportedPlatform', () async {
      final c = ctl();
      c.cacheDir = () async => null;
      await c.check(manual: true);
      await c.download();
      expect(c.state.error, UpdateErrorCode.unsupportedPlatform);
    });
  });

  group('화면 (상태 유지 · 안내)', () {
    Widget host() => MaterialApp(
        home: Builder(
            builder: (ctx) => Scaffold(
                body: TextButton(
                    onPressed: () => showDialog<void>(
                        context: ctx,
                        builder: (_) => const UpdateDownloadDialog()),
                    child: const Text('open')))));

    testWidgets('회전 · 2단 보기 전환으로 다시 그려져도 받기 · 준비 상태 유지', (t) async {
      final cache = Directory.systemTemp.createTempSync('gl-ui');
      addTearDown(() => cache.deleteSync(recursive: true));
      final c = UpdateController.instance;
      c.cacheDir = () async => cache.path;
      c.checker = UpdateChecker(
          get: FakeApi((_) => HttpResult(200, jsonEncode(release('v1.20.0'))))
              .call,
          currentVersion: '1.19.0');
      c.canInstall = () async => false;
      await t.runAsync(() => c.check(manual: true));
      final gate = Completer<void>();
      final data = List.filled(1000, 7);
      // 진짜 비동기 영역에서 받기를 시작 (가짜 시계 영역 밖)
      late Future<UpdateState> done;
      await t.runAsync(() async {
        done = c.download(
            make: (dir) => FakeDownload(
                dir, data, sha256.convert(data).toString(),
                gate: gate));
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      expect(c.phase, UpdatePhase.downloading);
      t.view.physicalSize = const Size(1600, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(host());
      await t.tap(find.text('open'));
      await t.pump();
      expect(find.byKey(const Key('update-progress')), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);
      // 회전 (가로 → 세로)
      t.view.physicalSize = const Size(1000, 1600);
      await t.pump();
      expect(c.phase, UpdatePhase.downloading);
      expect(find.text('50%'), findsOneWidget);
      gate.complete();
      await t.runAsync(() => done);
      await t.pump();
      expect(c.phase, UpdatePhase.readyToInstall);
      // 화면을 통째로 다시 만들어도 (2단 보기 전환 등) 상태는 컨트롤러에
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(host());
      await t.tap(find.text('open'));
      for (var i = 0; i < 5; i++) {
        await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump();
      }
      expect(c.phase, UpdatePhase.readyToInstall);
      expect(c.state.error, UpdateErrorCode.installPermissionDenied);
      expect(find.byKey(const Key('update-open-settings')), findsOneWidget);
    });

    testWidgets('확인값 실패면 브라우저로 받기를 내지 않음 (우회 금지)', (t) async {
      final c = UpdateController.instance;
      final cache = Directory.systemTemp.createTempSync('gl-ui2');
      addTearDown(() => cache.deleteSync(recursive: true));
      c.cacheDir = () async => cache.path;
      c.checker = UpdateChecker(
          get: FakeApi((_) => HttpResult(200, jsonEncode(release('v1.20.0'))))
              .call,
          currentVersion: '1.19.0');
      await t.runAsync(() => c.check(manual: true));
      await t.runAsync(() =>
          c.download(make: (dir) => FakeDownload(dir, utf8.encode('x'), null)));
      await t.pumpWidget(host());
      await t.tap(find.text('open'));
      await t.pump();
      expect(find.byKey(const Key('update-error-checksumMismatch')),
          findsOneWidget);
      expect(find.byKey(const Key('update-browser')), findsNothing);
      expect(find.byKey(const Key('update-retry')), findsOneWidget);
    });

    testWidgets('안내창: 버전 · 노트 · 건너뛰기 저장 (네임스페이스 키)', (t) async {
      UpdateFlow.checker = UpdateChecker(
          get: FakeApi((_) => HttpResult(200,
              jsonEncode(release('v1.20.0', body: '### 변경\n- **새** 기능')))).call,
          currentVersion: '1.19.0');
      late BuildContext ctx;
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      }))));
      unawaited(UpdateFlow.run(ctx, manual: false));
      await t.pumpAndSettle();
      expect(find.text('최신 버전: v1.20.0'), findsOneWidget);
      expect(find.textContaining('• 새 기능'), findsOneWidget);
      await t.tap(find.byKey(const Key('update-skip')));
      await t.pumpAndSettle();
      final p = await SharedPreferences.getInstance();
      expect(p.getString(UpdaterStore.skipKey), '1.20.0');
      expect(UpdateController.instance.phase, UpdatePhase.idle);
    });

    testWidgets('자동 확인 실패는 조용히 · 수동 확인만 안내', (t) async {
      UpdateFlow.checker = UpdateChecker(
          get: (u, {headers = const {}}) async =>
              throw const UpdateFailure(UpdateErrorCode.network));
      late BuildContext ctx;
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      }))));
      await UpdateFlow.run(ctx, manual: false);
      await t.pump();
      expect(find.byType(SnackBar), findsNothing);
      await UpdateFlow.run(ctx, manual: true);
      await t.pump();
      expect(find.textContaining('인터넷 연결'), findsOneWidget);
    });

    testWidgets('앱 시작 자동 확인은 테스트 · 안드로이드 외 기기에선 꺼짐', (t) async {
      expect(UpdateFlow.autoCheckEnabled(), isFalse);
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

    testWidgets('호출 제한이면 안내하고, 쿨다운 중 다시 눌러도 네트워크 안 씀', (t) async {
      var calls = 0;
      UpdateFlow.checker = UpdateChecker(get: (u, {headers = const {}}) async {
        calls++;
        return const HttpResult(
            403, 'API rate limit exceeded', {'x-ratelimit-remaining': '0'});
      });
      t.view.physicalSize = const Size(900, 1400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
      await t.pump();
      await t.enterText(find.byKey(const Key('settings-search')), '업데이트');
      await t.pumpAndSettle();
      final tile = find.byKey(const Key('settings-update-check'));
      expect(find.textContaining('현재 v$appVersion'), findsOneWidget);
      await t.tap(tile);
      await t.pumpAndSettle();
      expect(find.textContaining('확인 횟수 제한'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
      await t.tap(tile);
      await t.pumpAndSettle();
      expect(calls, 1);
    });
  });

  group('릴리스 도구 (CI 가드)', () {
    test('RC 태그 종류 · 형식', () {
      String kind(String tag) =>
          (Process.runSync('python3', ['tool/release_notes.py', tag, '--kind'])
                  .stdout as String)
              .trim();
      expect(kind('v1.20.0'), 'stable');
      expect(kind('v1.20.0-rc.1'), 'prerelease');
      expect(kind('v1.20.0-beta2'), 'prerelease');
      expect(
          Process.runSync(
              'python3', ['tool/release_notes.py', 'v1.20', '--kind']).exitCode,
          isNot(0));
    });

    test('자동 버전 올림은 RC 태그를 무시', () {
      final d = Directory.systemTemp.createTempSync('gl-rc');
      addTearDown(() => d.deleteSync(recursive: true));
      File('${d.path}/pubspec.yaml').writeAsStringSync('version: 1.19.0+42\n');
      final r = Process.runSync(
          'python3',
          [
            File('tool/auto_release.py').absolute.path,
            'next',
            '--tags',
            'v1.19.0 v1.19.1-rc.1 v1.20.0-rc.1'
          ],
          workingDirectory: d.path);
      expect(r.stdout, contains('tag=v1.19.1\n'));
    });

    test('local: 0바이트 · .sha256 누락 · 형식 · 불일치를 막아요', () {
      final d = Directory.systemTemp.createTempSync('gl-assets');
      addTearDown(() => d.deleteSync(recursive: true));
      ProcessResult run() => Process.runSync(
          'python3', ['tool/verify_release_assets.py', 'local', d.path]);
      final apk = File('${d.path}/grand-library-v1.20.0.apk')
        ..writeAsBytesSync([1, 2, 3]);
      final sha = File('${apk.path}.sha256');
      expect(run().exitCode, 1); // 누락
      sha.writeAsStringSync(
          '${sha256.convert([1, 2, 3])}  grand-library-v1.20.0.apk\n');
      expect(run().exitCode, 0, reason: '${run().stdout}');
      sha.writeAsStringSync('${'0' * 64}  grand-library-v1.20.0.apk\n');
      expect(run().stdout, contains('해시가 달라요'));
      sha.writeAsStringSync('');
      expect(run().stdout, contains('비어 있어요'));
      sha.writeAsStringSync('nothex');
      expect(run().exitCode, 1);
      apk.writeAsBytesSync([]);
      expect(run().stdout, contains('0바이트'));
    });

    test('remote: 자산 짝 · 프리릴리스 표시 · releases/latest', () {
      final d = Directory.systemTemp.createTempSync('gl-remote');
      addTearDown(() => d.deleteSync(recursive: true));
      ProcessResult run(Map<String, Object?> j, String tag, String kind,
          [String? latest]) {
        File('${d.path}/r.json').writeAsStringSync(jsonEncode(j));
        return Process.runSync('python3', [
          'tool/verify_release_assets.py',
          'remote',
          '${d.path}/r.json',
          '--tag',
          tag,
          '--kind',
          kind,
          if (latest != null) ...['--latest', latest],
        ]);
      }

      Map<String, Object?> rel(String tag, bool pre, {bool sha = true}) => {
            'tagName': tag,
            'isPrerelease': pre,
            'assets': [
              {'name': 'grand-library-$tag.apk', 'size': 100},
              if (sha) {'name': 'grand-library-$tag.apk.sha256', 'size': 90},
            ],
          };
      expect(
          run(rel('v1.20.0', false), 'v1.20.0', 'stable', 'v1.20.0').exitCode,
          0);
      expect(run(rel('v1.20.0', false, sha: false), 'v1.20.0', 'stable').stdout,
          contains('.sha256 자산이 없어요'));
      expect(
          run(rel('v1.21.0-rc.1', false), 'v1.21.0-rc.1', 'prerelease').stdout,
          contains('프리릴리스로 표시되지 않았어요'));
      expect(
          run(rel('v1.21.0-rc.1', true), 'v1.21.0-rc.1', 'prerelease',
                  'v1.21.0-rc.1')
              .stdout,
          contains('releases/latest'));
      expect(
          run(rel('v1.21.0-rc.1', true), 'v1.21.0-rc.1', 'prerelease',
                  'v1.20.0')
              .exitCode,
          0);
      expect(
          run(rel('v1.20.0', false), 'v1.20.0', 'stable', 'v1.19.0').exitCode,
          1);
    });

    test('manifest: 설치 권한 · FileProvider authority = 패키지명 + .update_files', () {
      final d = Directory.systemTemp.createTempSync('gl-mf');
      addTearDown(() => d.deleteSync(recursive: true));
      int run(String dump) {
        File('${d.path}/m.txt').writeAsStringSync(dump);
        return Process.runSync('python3', [
          'tool/verify_release_assets.py',
          'manifest',
          '${d.path}/m.txt',
          '--package',
          'com.toonhub.toonhub'
        ]).exitCode;
      }

      expect(run(manifestDump), 0);
      expect(run(manifestDump.replaceAll('REQUEST_INSTALL_PACKAGES', 'X')), 1);
      expect(
          run(manifestDump.replaceAll(
              'com.toonhub.toonhub.update_files', 'com.other.update_files')),
          1);
      // 패치 스크립트의 매니페스트 · MainActivity authority 가 같은 꼬리
      final py = File('tool/android_update_install.py').readAsStringSync();
      expect(py, contains('AUTHORITY_SUFFIX = ".update_files"'));
      expect(py, contains(r'android:authorities="${{applicationId}}{suffix}"'));
      expect(py, contains(r'this, "$packageName{suffix}", File(path)'));
    });

    test('워크플로: .sha256 생성 · 검증 · 업로드 후 확인 · RC 분리 · 매니페스트 확인', () {
      final wf = File('.github/workflows/build-apk.yml').readAsStringSync();
      expect(wf, contains(r'sha256sum "grand-library-$GL_TAG.apk"'));
      expect('verify_release_assets.py local'.allMatches(wf).length, 2);
      expect(wf, contains('verify_release_assets.py remote'));
      expect(wf, contains('verify_release_assets.py manifest'));
      expect(wf, contains('--prerelease --latest=false'));
      expect(wf, contains(r'release_notes.py "$tag" --kind'));
      expect(wf, contains("--exclude 'v*-*'"));
      expect(wf, contains("tags: ['v*']"));
      expect(wf, isNot(contains('secrets.RELEASE_PAT'))); // 새 시크릿 없음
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
      // 소설 번역 'Wi-Fi에서만' 확인용
      expect('ACCESS_NETWORK_STATE'.allMatches(mf).length, 1);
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
        'install',
        'isUnmetered'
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

/// 테스트용 다운로드: [data] 를 .part 로 쓰고, 확인은 실제 [ApkDownload.verify] 를 그대로 씀
class FakeDownload extends ApkDownload {
  final List<int> data;
  final Completer<void>? gate;
  FakeDownload(String dir, this.data, String? expected, {this.gate})
      : super(
            ReleaseAsset(
                'fake.apk', 'http://127.0.0.1:9/fake.apk', data.length),
            dir: dir,
            expectedSha256: () async => expected);

  @override
  Future<File> download(void Function(DownloadProgress p) onProgress) async {
    final f = partFile..parent.createSync(recursive: true);
    f.writeAsBytesSync(data);
    onProgress(DownloadProgress(data.length ~/ 2, data.length));
    if (gate != null) await gate!.future;
    onProgress(DownloadProgress(data.length, data.length));
    return f;
  }
}
