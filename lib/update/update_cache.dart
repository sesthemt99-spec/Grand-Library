import 'dart:io';

import '../app_info.dart';
import 'apk_installer.dart';
import 'update_checker.dart';

export 'update_state.dart' show DownloadProgress;

/// 업데이트 APK 캐시 정리.
///
/// - 받는 중인 `.part` 와 설치 화면에 넘긴 APK 는 [hold] 로 보호해요 (절대 안 지움)
/// - 앱 시작 · 앱으로 돌아올 때 [sweep]: 앱 캐시 폴더와 `updates/` 를 훑어
///   - 고아 `.part`: [partTtl](24시간) 넘게 손대지 않은 것 (그 안이면 이어받기용으로 남겨요)
///   - 만료 임시 APK: 지금 버전 이하(이미 설치됨)이거나 [apkTtl](6시간) 넘은 것
///   - 짝 잃은 `.sha256`
/// - 새로 받기 전 [purgeExcept]: 지금 받을 파일의 `.part` 만 빼고 정리
class UpdateCache {
  static const folderName = 'updates';
  static const partTtl = Duration(hours: 24);
  static const apkTtl = Duration(hours: 6);
  static final Set<String> _held = {};

  static void hold(String path) => _held.add(path);

  static void release(String path, {bool delete = false}) {
    _held.remove(path);
    if (delete) _delete(File(path));
  }

  static bool isHeld(String path) => _held.contains(path);

  static bool _delete(File f) {
    try {
      if (f.existsSync()) {
        f.deleteSync();
        return true;
      }
    } catch (_) {}
    return false;
  }

  static bool _isPart(String n) => n.toLowerCase().endsWith('.apk.part');
  static bool _isApk(String n) => n.toLowerCase().endsWith('.apk');
  static bool _isSha(String n) => n.toLowerCase().endsWith('.apk.sha256');

  /// 파일 이름 속 버전 (grand-library-v1.19.1.apk → 1.19.1)
  static String? versionInName(String name) =>
      RegExp(r'v?(\d+\.\d+\.\d+)').firstMatch(name)?.group(1);

  static Iterable<File> _candidates(String dir) sync* {
    for (final d in [Directory(dir), Directory('$dir/$folderName')]) {
      if (!d.existsSync()) continue;
      for (final e in d.listSync(followLinks: false)) {
        if (e is File) yield e;
      }
    }
  }

  /// 앱 시작 · 재진입 전역 정리. 지운 개수.
  static Future<int> sweep({
    String? cacheDir,
    DateTime? now,
    String currentVersion = appVersion,
  }) async {
    final dir = cacheDir ?? await ApkInstaller.cacheDir();
    if (dir == null) return 0;
    final t = now ?? DateTime.now();
    var n = 0;
    final files = _candidates(dir).toList();
    final apks = <String>{};
    for (final f in files) {
      final name = f.uri.pathSegments.last;
      if (isHeld(f.path)) {
        if (_isApk(name)) apks.add(name);
        continue;
      }
      DateTime modified;
      try {
        modified = f.lastModifiedSync();
      } catch (_) {
        continue;
      }
      final age = t.difference(modified);
      if (_isPart(name)) {
        if (age > partTtl && _delete(f)) n++;
      } else if (_isApk(name)) {
        final v = versionInName(name);
        final installed = v != null && compareVersions(v, currentVersion) <= 0;
        if ((installed || age > apkTtl) && _delete(f)) {
          n++;
        } else {
          apks.add(name);
        }
      }
    }
    // 짝(APK · 받는 중인 .part) 없는 .sha256
    for (final f in files) {
      final name = f.uri.pathSegments.last;
      if (!_isSha(name) || isHeld(f.path)) continue;
      final apk = name.substring(0, name.length - '.sha256'.length);
      final partAlive = File('${f.parent.path}/$apk.part').existsSync();
      if (!apks.contains(apk) && !partAlive && _delete(f)) n++;
    }
    return n;
  }

  /// 새로 받기 전: [keepPart](이어받을 .part)와 사용 중 파일만 빼고 업데이트 파일 정리
  static int purgeExcept(String dir, {String? keepPart}) {
    var n = 0;
    for (final f in _candidates(dir)) {
      final name = f.uri.pathSegments.last;
      if (!(_isPart(name) || _isApk(name) || _isSha(name))) continue;
      if (isHeld(f.path) || f.path == keepPart) continue;
      if (_delete(f)) n++;
    }
    return n;
  }
}
