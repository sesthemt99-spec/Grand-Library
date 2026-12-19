/// 서재 '이미지 폴더 열기'에 필요한 사진 읽기 권한.
///
/// - Android 13+ : 사진 및 동영상(READ_MEDIA_IMAGES) · 14+는 '선택한 사진만'(limited)도 구분
/// - Android 12 이하: 저장공간(READ_EXTERNAL_STORAGE)
/// - 앱 전용 폴더 · 안드로이드가 아닌 기기: 권한이 필요 없어요
///
/// 매니페스트 선언은 CI의 `tool/android_media_permission.py`가 넣어요.
library;

import 'dart:io';

import 'package:permission_handler/permission_handler.dart';

enum MediaAccess {
  /// 권한이 필요 없는 곳 (앱 폴더 · 안드로이드 아님)
  notNeeded,

  /// 모두 허용
  granted,

  /// 선택한 사진만 허용 (Android 14+) — 폴더의 일부만 보일 수 있어요
  limited,

  /// 거부 (다시 물어볼 수 있음)
  denied,

  /// 다시 묻지 않음 · 정책으로 막힘 → 설정에서 바꿔야 해요
  permanentlyDenied;

  bool get canRead => this == notNeeded || this == granted || this == limited;
  bool get needsSettings => this == permanentlyDenied || this == limited;
}

/// 두 권한 상태를 하나로. 기기 버전에 맞지 않는 쪽은 플러그인이 '거부'로 돌려줘서
/// 하나라도 허용이면 허용으로 봐요.
MediaAccess combineMediaStatus(List<PermissionStatus> statuses) {
  if (statuses.any((s) => s.isGranted)) return MediaAccess.granted;
  if (statuses.any((s) => s.isLimited)) return MediaAccess.limited;
  if (statuses.any((s) => s.isPermanentlyDenied || s.isRestricted)) {
    return MediaAccess.permanentlyDenied;
  }
  return MediaAccess.denied;
}

/// 공용 저장공간(다른 앱의 파일이 있을 수 있는 곳)인지
bool isSharedStoragePath(String path) {
  final p = path.replaceAll('\\', '/');
  if (p.contains('/Android/data/') || p.contains('/Android/obb/')) return false;
  return p.startsWith('/storage/') ||
      p.startsWith('/sdcard') ||
      p.startsWith('/mnt/sdcard') ||
      p.startsWith('/mnt/media_rw/');
}

class StorageAccess {
  StorageAccess._();
  static final StorageAccess instance = StorageAccess._();

  static const _perms = [Permission.photos, Permission.storage];

  // ----- 테스트에서 바꿔 끼우는 부분 -----
  bool Function() isAndroid = () => Platform.isAndroid;
  Future<List<PermissionStatus>> Function() readStatus =
      () async => [for (final p in _perms) await p.status];
  Future<List<PermissionStatus>> Function() requestStatus = () async {
    final r = await _perms.request();
    return [for (final p in _perms) r[p] ?? PermissionStatus.denied];
  };
  Future<bool> Function() openSettings = openAppSettings;
  bool Function(String path) isShared = isSharedStoragePath;

  /// 이 경로를 읽는 데 권한이 필요한지
  bool needsPermission(String path) => isAndroid() && isShared(path);

  Future<MediaAccess> status(String path) async {
    if (!needsPermission(path)) return MediaAccess.notNeeded;
    try {
      return combineMediaStatus(await readStatus());
    } catch (_) {
      return MediaAccess.denied;
    }
  }

  /// 아직 허용 안 됐으면 한 번 물어봐요 (거부해도 예외 없이 결과만)
  Future<MediaAccess> ensure(String path) async {
    final now = await status(path);
    if (now != MediaAccess.denied) return now;
    try {
      return combineMediaStatus(await requestStatus());
    } catch (_) {
      return MediaAccess.denied;
    }
  }

  /// 다시 물어봐요 (안내 창의 '권한 허용')
  Future<MediaAccess> request(String path) async {
    if (!needsPermission(path)) return MediaAccess.notNeeded;
    try {
      return combineMediaStatus(await requestStatus());
    } catch (_) {
      return MediaAccess.denied;
    }
  }

  void debugReset() {
    isAndroid = () => Platform.isAndroid;
    readStatus = () async => [for (final p in _perms) await p.status];
    requestStatus = () async {
      final r = await _perms.request();
      return [for (final p in _perms) r[p] ?? PermissionStatus.denied];
    };
    openSettings = openAppSettings;
    isShared = isSharedStoragePath;
  }
}
