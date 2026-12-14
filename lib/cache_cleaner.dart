import 'dart:io';

import 'package:path/path.dart' as p;

/// 임시 폴더 중 지우면 안 되는 것: 'picked' = 저장소 선택기에서 고른 책을 복사해 둔 곳
/// (서재에 그 경로로 등록돼 있어서 지우면 책을 못 열어요)
const Set<String> keepTempEntries = {'picked'};

/// 지울 수 있는 임시 파일 크기 (바이트)
Future<int> cacheSize({Directory? tempDir}) async {
  final dir = tempDir ?? Directory.systemTemp;
  var total = 0;
  if (!await dir.exists()) return 0;
  await for (final e in dir.list(followLinks: false)) {
    if (keepTempEntries.contains(p.basename(e.path))) continue;
    total += await _sizeOf(e);
  }
  return total;
}

Future<int> _sizeOf(FileSystemEntity e) async {
  try {
    if (e is File) return await e.length();
    if (e is Directory) {
      var n = 0;
      await for (final f in e.list(recursive: true, followLinks: false)) {
        if (f is File) n += await f.length();
      }
      return n;
    }
  } catch (_) {}
  return 0;
}

/// 캐시 정리: 임시 파일(서재 복사본 'picked'는 남김) + 웹 뷰어 캐시 + 표지 미리보기.
/// 서재 · 북마크 · 설정 · 로그인(쿠키)은 그대로예요. 지운 바이트 수를 돌려줘요.
Future<int> clearAppCache({
  Directory? tempDir,
  Future<void> Function()? clearWebCache,
  void Function()? clearCovers,
}) async {
  final dir = tempDir ?? Directory.systemTemp;
  var freed = 0;
  if (await dir.exists()) {
    await for (final e in dir.list(followLinks: false)) {
      if (keepTempEntries.contains(p.basename(e.path))) continue;
      final n = await _sizeOf(e);
      try {
        await e.delete(recursive: true);
        freed += n;
      } catch (_) {
        // 쓰는 중인 파일은 건너뛰기
      }
    }
  }
  try {
    await clearWebCache?.call();
  } catch (_) {}
  clearCovers?.call();
  return freed;
}

String formatBytes(int b) {
  if (b < 1024) return '$b B';
  if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(0)} KB';
  if (b < 1024 * 1024 * 1024)
    return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
  return '${(b / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}
