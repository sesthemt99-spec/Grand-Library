import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import '../app_info.dart';
import 'update_cache.dart';
import 'update_checker.dart';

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

class DownloadCancelled implements Exception {}

/// 다운로드 하나 (실제 바이트 스트림 진행률 · 취소).
/// 받는 동안 .part 파일과 받은 .apk 는 [UpdateCache.hold]로 보호돼 정리되지 않아요.
/// 받은 파일을 다 쓰면 [UpdateCache.release] 해 주세요.
class ApkDownload {
  final ReleaseAsset apk;
  final ReleaseAsset? sha256Asset;
  final String dir;
  ApkDownload(this.apk, {this.sha256Asset, required this.dir});

  bool _cancelled = false;
  HttpClient? _client;

  bool get cancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    _client?.close(force: true);
  }

  /// 받은 파일. [onProgress]: 받을 때마다 (받은 바이트 / 전체 바이트)
  Future<File> run(void Function(DownloadProgress p) onProgress) async {
    // 예전에 받은 · 받다 만 업데이트 파일은 지워요 (사용 중인 파일은 빼고)
    await UpdateCache.cleanup(cacheDir: dir);
    final folder = Directory('$dir/${UpdateCache.folderName}')
      ..createSync(recursive: true);
    final safe = apk.name.replaceAll(RegExp(r'[^\w.\-]'), '_');
    final part = File('${folder.path}/$safe.part');
    final out = File('${folder.path}/$safe');
    UpdateCache.hold(part.path);
    UpdateCache.hold(out.path);
    var ok = false;
    final client =
        _client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(Uri.parse(apk.url));
      req.headers.set(HttpHeaders.userAgentHeader, 'GrandLibrary/$appVersion');
      final res = await req.close();
      if (res.statusCode != 200) {
        throw HttpException('HTTP ${res.statusCode}');
      }
      final total = res.contentLength > 0 ? res.contentLength : apk.size;
      final sink = part.openWrite();
      var got = 0;
      onProgress(DownloadProgress(0, total));
      try {
        await for (final chunk in res.timeout(const Duration(seconds: 30))) {
          if (_cancelled) throw DownloadCancelled();
          sink.add(chunk);
          got += chunk.length;
          onProgress(DownloadProgress(got, total));
        }
      } finally {
        await sink.close();
      }
      if (_cancelled) throw DownloadCancelled();
      if (apk.size > 0 && got != apk.size) {
        throw const FileSystemException('파일 크기가 맞지 않아요');
      }
      final want = await _expectedSha256(client);
      if (want != null) {
        final have = (await sha256.bind(part.openRead()).first).toString();
        if (have != want) {
          throw const FileSystemException('파일 확인값(SHA-256)이 맞지 않아요');
        }
      }
      final done = part.renameSync(out.path);
      ok = true;
      return done;
    } catch (e) {
      if (part.existsSync()) {
        try {
          part.deleteSync();
        } catch (_) {}
      }
      if (_cancelled) throw DownloadCancelled();
      rethrow;
    } finally {
      client.close(force: true);
      _client = null;
      UpdateCache.release(part.path);
      // 실패 · 취소면 받은 파일 자리도 풀어요 (성공한 파일은 쓰는 쪽이 release)
      if (!ok) UpdateCache.release(out.path, delete: true);
    }
  }

  /// `<apk>.sha256` 파일의 첫 토큰 (없거나 못 읽으면 확인 생략)
  Future<String?> _expectedSha256(HttpClient client) async {
    final a = sha256Asset;
    if (a == null) return null;
    try {
      final req = await client.getUrl(Uri.parse(a.url));
      final res = await req.close().timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return null;
      final text = await res.transform(utf8.decoder).join();
      final hex = text.trim().split(RegExp(r'\s+')).first.toLowerCase();
      return RegExp(r'^[0-9a-f]{64}$').hasMatch(hex) ? hex : null;
    } catch (_) {
      return null;
    }
  }
}
