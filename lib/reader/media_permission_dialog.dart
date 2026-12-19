import 'package:material_ui/material_ui.dart';

import 'storage_access.dart';

/// 권한 안내에서 고른 동작
enum MediaPermissionChoice { retry, settings, openZip, close }

/// 폴더를 읽지 못했을 때 (권한 거부 · 다시 묻지 않음 · 선택한 사진만)
Future<MediaPermissionChoice> showMediaPermissionDialog(
    BuildContext context, MediaAccess access) async {
  final limited = access == MediaAccess.limited;
  final r = await showDialog<MediaPermissionChoice>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const Key('media-permission-dialog'),
      icon: const Icon(Icons.photo_library_outlined),
      title: Text(limited ? '일부 사진만 허용돼 있어요' : '사진 접근 권한이 필요해요'),
      content: Text(limited
          ? '"선택한 사진만" 허용이라 이 폴더의 그림을 다 읽지 못했어요. '
              '앱 정보 > 권한 > 사진 및 동영상에서 "모두 허용"으로 바꾸면 폴더째 열 수 있어요.'
          : access == MediaAccess.permanentlyDenied
              ? '사진 접근이 거부돼 있어 다른 앱(Drive · 내 파일 등)이 저장한 그림을 읽지 못해요. '
                  '앱 정보 > 권한에서 "사진 및 동영상"(Android 12 이하는 "파일 및 미디어")을 허용해 주세요.'
              : '다른 앱(Drive · 내 파일 등)이 저장한 그림을 폴더째 읽으려면 사진 접근 권한이 필요해요. '
                  '그림을 읽기만 하고 바꾸거나 지우지 않아요.'),
      actions: [
        TextButton(
          key: const Key('media-permission-zip'),
          onPressed: () => Navigator.pop(ctx, MediaPermissionChoice.openZip),
          child: const Text('ZIP · CBZ로 열기'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, MediaPermissionChoice.close),
          child: const Text('닫기'),
        ),
        if (access.needsSettings)
          FilledButton(
            key: const Key('media-permission-settings'),
            onPressed: () => Navigator.pop(ctx, MediaPermissionChoice.settings),
            child: const Text('설정 열기'),
          )
        else
          FilledButton(
            key: const Key('media-permission-retry'),
            onPressed: () => Navigator.pop(ctx, MediaPermissionChoice.retry),
            child: const Text('권한 허용'),
          ),
      ],
    ),
  );
  return r ?? MediaPermissionChoice.close;
}

/// 설정에서 돌아오면 한 번만 [onResume]을 불러요
void callOnNextResume(VoidCallback onResume) {
  late final AppLifecycleListener l;
  l = AppLifecycleListener(onResume: () {
    l.dispose();
    onResume();
  });
}
