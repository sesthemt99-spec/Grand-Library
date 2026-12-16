import 'dart:io';

import 'apk_installer.dart';

/// 다운로드 진행 상태 (실제 받은 바이트 기준)
class DownloadProgress {
  final int received;

  /// 전체 크기 (모르면 0)
  final int total;
  const DownloadProgress(this.received, this.total);

  static const zero = DownloadProgress(0, 0);

  bool get known => total > 0;

  /// 0.0 ~ 1.0 (전체 크기를 모르면 null → 막대가 흐르는 모양)
  double? get fraction =>
      known ? (received / total).clamp(0.0, 1.0).toDouble() : null;

  /// 0 ~ 100 (모르면 null). 다 받기 전엔 100이 되지 않게 내림.
  int? get percent {
    final f = fraction;
    if (f == null) return null;
    if (received >= total) return 100;
    return (f * 100).floor().clamp(0, 99);
  }

  static String mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

  /// "12.3 / 45.6 MB" (전체를 모르면 "12.3 MB")
  String get sizeLabel =>
      known ? '${mb(received)} / ${mb(total)} MB' : '${mb(received)} MB';

  /// "45%" (모르면 빈 문자열)
  String get percentLabel => percent == null ? '' : '$percent%';
}

/// 업데이트 APK 캐시(앱 캐시/updates) 정리.
///
/// - 앱 시작 · 앱으로 돌아올 때 · 새 다운로드 전에, 남은 .apk · .part · .sha256 을 지워요
///   (이미 설치했거나 받다 만 파일 — 업데이트가 끝나면 앱이 새로 시작되니 그때 사라져요)
/// - 지금 받는 중인 파일과, 설치 화면에 넘겨 아직 열려 있는 파일([hold])은 지우지 않아요
class UpdateCache {
  static const folderName = 'updates';
  static final Set<String> _held = {};

  /// 사용 중 (지우지 않음)
  static void hold(String path) => _held.add(path);

  /// 사용 끝 — [delete]면 바로 지워요
  static void release(String path, {bool delete = false}) {
    _held.remove(path);
    if (delete) {
      try {
        final f = File(path);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
  }

  static bool isHeld(String path) => _held.contains(path);

  /// 정리할 파일인지 (업데이트 관련 파일만 — 다른 캐시는 건드리지 않음)
  static bool _isUpdateFile(String name) {
    final n = name.toLowerCase();
    return n.endsWith('.apk') ||
        n.endsWith('.apk.part') ||
        n.endsWith('.apk.sha256');
  }

  /// [cacheDir]/updates 안의 남은 업데이트 파일을 지우고 지운 개수를 돌려줘요.
  /// [cacheDir]를 안 주면 기기 캐시 폴더 (안드로이드가 아니면 아무것도 안 함).
  static Future<int> cleanup({String? cacheDir}) async {
    final dir = cacheDir ?? await ApkInstaller.cacheDir();
    if (dir == null) return 0;
    final folder = Directory('$dir/$folderName');
    if (!folder.existsSync()) return 0;
    var n = 0;
    for (final e in folder.listSync()) {
      if (e is! File) continue;
      final name = e.uri.pathSegments.last;
      if (!_isUpdateFile(name) || isHeld(e.path)) continue;
      try {
        e.deleteSync();
        n++;
      } catch (_) {}
    }
    return n;
  }
}
