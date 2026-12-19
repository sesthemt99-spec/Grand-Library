import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import '../app_info.dart';
import 'update_cache.dart';
import 'update_checker.dart';
import 'update_state.dart';

/// 받은 APK를 앱 캐시에 두고 Android 패키지 설치 화면을 열어요.
/// (Android 쪽: tool/android_update_install.py 가 CI에서 MainActivity · FileProvider ·
///  REQUEST_INSTALL_PACKAGES 권한을 넣어요)
class ApkInstaller {
  static const channel = MethodChannel('grandlibrary/update');

  /// 테스트에서 바꿔 끼우는 용도
  static bool Function() isAndroid = () => Platform.isAndroid;

  /// 앱 안에서 받아 설치할 수 있는지 (Android + 채널 연결됨)
  static Future<String?> cacheDir() async {
    if (!isAndroid()) return null;
    try {
      return await channel.invokeMethod<String>('cacheDir');
    } catch (_) {
      return null;
    }
  }

  /// '출처를 알 수 없는 앱 설치'가 이 앱에 허용됐는지
  static Future<bool> canInstall() async {
    try {
      return await channel.invokeMethod<bool>('canInstall') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openInstallSettings() async {
    try {
      await channel.invokeMethod('openInstallSettings');
    } catch (_) {}
  }

  /// 설치 화면 열기. 실패하면 false.
  static Future<bool> install(File apk) async {
    try {
      return await channel.invokeMethod<bool>('install', {'path': apk.path}) ??
          false;
    } catch (_) {
      return false;
    }
  }
}

/// 다운로드 하나 — `.part` 이어받기(Range) · 크기 확인 · SHA-256 강제 확인.
///
/// - 같은 파일의 `.part` 가 남아 있으면 `Range: bytes=N-` 로 이어받아요
///   - 206: 이어 붙임 · 200: 서버가 처음부터 보냄 → `.part` 비우고 새로
///   - 416: 범위가 맞지 않음 → `.part` 버리고 한 번만 처음부터
/// - 연결이 끊기면 `.part` 를 남겨 다음에 이어받아요 (취소하면 지워요)
/// - 다 받으면 `.sha256` 으로 확인: 확인값이 없거나(`expected == null`) 다르면
///   **받은 파일을 바로 지우고** [UpdateErrorCode.checksumMismatch] — 설치 준비로 가지 않아요
/// 받는 동안 `.part` 와 받은 `.apk` 는 [UpdateCache.hold] 로 정리에서 보호돼요.
class ApkDownload {
  final ReleaseAsset apk;
  final ReleaseAsset? sha256Asset;
  final String dir;

  /// 테스트용: 확인값을 받아 오는 방법 (기본은 `.sha256` 자산을 HTTP 로)
  final Future<String?> Function()? expectedSha256;
  ApkDownload(this.apk,
      {this.sha256Asset, required this.dir, this.expectedSha256});

  bool _cancelled = false;
  HttpClient? _client;

  bool get cancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    _client?.close(force: true);
  }

  String get _safeName => apk.name.replaceAll(RegExp(r'[^\w.\-]'), '_');
  File get partFile => File('$dir/${UpdateCache.folderName}/$_safeName.part');
  File get outFile => File('$dir/${UpdateCache.folderName}/$_safeName');

  /// 받기 + 크기 확인. 끝나면 확인 전 파일(.part)을 돌려줘요. [onProgress]: 받을 때마다.
  /// 실패는 [UpdateFailure] 로 던져요.
  Future<File> download(void Function(DownloadProgress p) onProgress) async {
    final folder = Directory('$dir/${UpdateCache.folderName}');
    try {
      folder.createSync(recursive: true);
    } on FileSystemException catch (e) {
      throw UpdateFailure(UpdateErrorCode.storage, e.message);
    }
    final part = partFile;
    // 다른 파일 · 오래된 파일은 정리 (이어받을 .part 는 남김)
    UpdateCache.purgeExcept(dir, keepPart: part.path);
    UpdateCache.hold(part.path);
    try {
      return await _fetch(part, onProgress, allowRestart: true);
    } on UpdateFailure catch (e) {
      // 취소 · 크기 오류면 지우고, 연결 문제면 이어받게 남겨요
      if (e.code == UpdateErrorCode.cancelled ||
          e.code == UpdateErrorCode.sizeMismatch ||
          e.code == UpdateErrorCode.storage) {
        _deleteSilently(part);
      }
      rethrow;
    } finally {
      UpdateCache.release(part.path);
    }
  }

  Future<File> _fetch(File part, void Function(DownloadProgress p) onProgress,
      {required bool allowRestart}) async {
    var have = part.existsSync() ? part.lengthSync() : 0;
    if (apk.size > 0 && have > apk.size) {
      _deleteSilently(part); // 기대보다 큰 조각은 다른 파일 → 버림
      have = 0;
    }
    if (apk.size > 0 && have == apk.size) {
      onProgress(DownloadProgress(have, apk.size, resumedFrom: have));
      return part; // 이미 다 받음 (확인만)
    }
    final client =
        _client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(Uri.parse(apk.url));
      req.headers.set(HttpHeaders.userAgentHeader, 'GrandLibrary/$appVersion');
      if (have > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode == 416) {
        await res.drain<void>();
        _deleteSilently(part);
        if (!allowRestart) {
          throw const UpdateFailure(UpdateErrorCode.httpError, 'HTTP 416');
        }
        client.close(force: true);
        return await _fetch(part, onProgress, allowRestart: false);
      }
      final append = res.statusCode == 206 && have > 0;
      if (res.statusCode != 200 && res.statusCode != 206) {
        await res.drain<void>();
        throw UpdateFailure(
            UpdateErrorCode.httpError, 'HTTP ${res.statusCode}');
      }
      if (!append) have = 0; // 200 이면 처음부터
      final total = apk.size > 0
          ? apk.size
          : (res.contentLength > 0 ? res.contentLength + have : 0);
      final sink =
          part.openWrite(mode: append ? FileMode.append : FileMode.write);
      var got = have;
      onProgress(DownloadProgress(got, total, resumedFrom: have));
      try {
        await for (final chunk in res.timeout(const Duration(seconds: 30))) {
          if (_cancelled) throw const UpdateFailure(UpdateErrorCode.cancelled);
          sink.add(chunk);
          got += chunk.length;
          onProgress(DownloadProgress(got, total, resumedFrom: have));
        }
      } finally {
        try {
          await sink.close();
        } catch (_) {}
      }
      if (_cancelled) throw const UpdateFailure(UpdateErrorCode.cancelled);
      if (apk.size > 0 && got != apk.size) {
        throw UpdateFailure(UpdateErrorCode.sizeMismatch, '$got / ${apk.size}');
      }
      return part;
    } on UpdateFailure {
      rethrow;
    } on TimeoutException {
      if (_cancelled) throw const UpdateFailure(UpdateErrorCode.cancelled);
      throw const UpdateFailure(UpdateErrorCode.timeout);
    } on FileSystemException catch (e) {
      throw UpdateFailure(UpdateErrorCode.storage, e.message);
    } on IOException catch (e) {
      if (_cancelled) throw const UpdateFailure(UpdateErrorCode.cancelled);
      throw UpdateFailure(UpdateErrorCode.network, '$e');
    } finally {
      client.close(force: true);
      _client = null;
    }
  }

  /// SHA-256 강제 확인. 맞으면 `.apk` 로 이름을 바꿔 돌려주고(보호 상태),
  /// 확인값이 없거나 다르면 파일을 지우고 [UpdateErrorCode.checksumMismatch].
  Future<File> verify(File part) async {
    UpdateCache.hold(part.path);
    try {
      final expected = await (expectedSha256 ?? _fetchExpectedSha256)();
      String? actual;
      try {
        actual = (await sha256.bind(part.openRead()).first).toString();
      } catch (_) {
        actual = null;
      }
      if (expected == null || actual == null || actual != expected) {
        _deleteSilently(part);
        _deleteSilently(outFile);
        throw UpdateFailure(
            UpdateErrorCode.checksumMismatch,
            expected == null
                ? '.sha256 없음'
                : actual == null
                    ? '읽기 실패'
                    : '불일치');
      }
      final out = outFile;
      UpdateCache.hold(out.path);
      try {
        if (out.existsSync()) out.deleteSync();
        return part.renameSync(out.path);
      } on FileSystemException catch (e) {
        UpdateCache.release(out.path, delete: true);
        throw UpdateFailure(UpdateErrorCode.storage, e.message);
      }
    } finally {
      UpdateCache.release(part.path);
    }
  }

  /// `<apk>.sha256` 의 첫 토큰 (64자리 16진수). 없거나 못 읽으면 null.
  Future<String?> _fetchExpectedSha256() async {
    final a = sha256Asset;
    if (a == null) return null;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(Uri.parse(a.url));
      final res = await req.close().timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return null;
      final text = await res.transform(utf8.decoder).join();
      return parseSha256File(text);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static void _deleteSilently(File f) {
    try {
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }
}

/// `sha256sum` 출력("<hex>  <파일>")에서 확인값. 형식이 아니면 null.
String? parseSha256File(String text) {
  final t = text.trim();
  if (t.isEmpty) return null;
  final hex = t.split(RegExp(r'\s+')).first.toLowerCase();
  return RegExp(r'^[0-9a-f]{64}$').hasMatch(hex) ? hex : null;
}
