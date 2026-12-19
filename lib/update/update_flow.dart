import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_info.dart';
import 'apk_installer.dart';
import 'update_cache.dart';
import 'update_checker.dart';
import 'update_controller.dart';
import 'update_state.dart';

enum UpdateChoice { later, skip, download }

/// 업데이트 확인 → (새 버전이면) 안내 다이얼로그 → 다운로드 · 확인 · 설치.
///
/// 상태는 [UpdateController] (앱 전체 하나)에 있어요 — 화면이 다시 그려져도 유지.
/// [manual] = false (앱 시작): 조용히 — 오류 · 호출 제한 · 최신이어도 아무것도 안 띄워요.
/// [manual] = true (설정 '업데이트 확인'): 결과를 짧게 알려 줘요.
class UpdateFlow {
  static UpdateController get controller => UpdateController.instance;
  static UpdateChecker get checker => controller.checker;
  static set checker(UpdateChecker c) => controller.checker = c;

  /// 앱 시작 자동 확인 (테스트 · 안드로이드 외 기기에선 꺼짐)
  static bool Function() autoCheckEnabled = () => ApkInstaller.isAndroid();

  static bool _running = false;
  static _ResumeCleaner? _resumeCleaner;

  /// 앱 시작 시: 업데이트 파일 전역 정리 + (앱으로 돌아올 때마다 정리) +
  /// 잠깐 기다렸다가 백그라운드에서 새 버전 확인 (첫 화면을 막지 않게)
  static void scheduleStartupCheck(GlobalKey<NavigatorState> nav,
      {Duration delay = const Duration(seconds: 4)}) {
    if (!autoCheckEnabled()) return;
    // 고아 .part · 만료 · 설치 끝난 APK 정리 (받는 중 · 설치 대기 파일은 보호)
    unawaited(UpdateCache.sweep());
    if (_resumeCleaner == null) {
      _resumeCleaner = _ResumeCleaner();
      WidgetsBinding.instance.addObserver(_resumeCleaner!);
    }
    Timer(delay, () {
      final ctx = nav.currentContext;
      if (ctx != null) unawaited(run(ctx, manual: false));
    });
  }

  static Future<void> run(BuildContext context, {required bool manual}) async {
    if (_running) return;
    _running = true;
    try {
      final s = await controller.check(manual: manual);
      if (!context.mounted) return;
      if (s.phase == UpdatePhase.available && s.release != null) {
        if (s.skipped) {
          controller.reset(); // 건너뛴 버전 — 자동 확인은 조용히
          return;
        }
        await _offer(context, s.release!, manual: manual);
        return;
      }
      final msg = switch (s.phase) {
        UpdatePhase.upToDate => s.message ?? '최신 버전(v$appVersion)을 쓰고 있어요.',
        UpdatePhase.idle => null, // 자동 확인 간격 안
        _ => s.message ?? '업데이트를 확인하지 못했어요.',
      };
      if (s.phase != UpdatePhase.readyToInstall) controller.reset();
      if (!manual || msg == null) return; // 자동 확인은 조용히
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(msg)));
    } catch (_) {
      // 어떤 경우에도 앱 사용을 막지 않아요
    } finally {
      _running = false;
    }
  }

  static Future<void> _offer(BuildContext context, ReleaseInfo rel,
      {required bool manual}) async {
    final skipped = await checker.skippedVersion();
    if (!context.mounted) return;
    final choice = await showUpdateDialog(context, rel,
        alreadySkipped: manual && skipped == rel.version);
    if (!context.mounted) return;
    switch (choice) {
      case UpdateChoice.skip:
        await checker.skip(rel.version);
        controller.reset();
      case UpdateChoice.download:
        await startDownload(context, rel);
      case UpdateChoice.later:
      case null:
        controller.reset();
    }
  }

  /// 앱 안에서 받아 확인 → 설치 화면 (안드로이드). 안드로이드가 아니면 브라우저로.
  static Future<void> startDownload(
      BuildContext context, ReleaseInfo rel) async {
    final apk = rel.apk;
    if (apk == null) return;
    final dir = await controller.cacheDir();
    if (!context.mounted) return;
    if (dir == null) {
      await openInBrowser(context, apk.url);
      return;
    }
    controller.adopt(rel);
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const UpdateDownloadDialog(),
    );
  }

  static Future<void> openInBrowser(BuildContext context, String url) async {
    var ok = false;
    try {
      ok =
          await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok && context.mounted) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(const SnackBar(content: Text('브라우저를 열지 못했어요.')));
    }
  }
}

Future<UpdateChoice?> showUpdateDialog(BuildContext context, ReleaseInfo rel,
    {bool alreadySkipped = false}) {
  return showDialog<UpdateChoice>(
    context: context,
    builder: (context) {
      final tt = Theme.of(context).textTheme;
      final cs = Theme.of(context).colorScheme;
      final notes = summarizeNotes(rel.body);
      return AlertDialog(
        key: const Key('update-dialog'),
        icon: const Icon(Icons.system_update_alt),
        title: const Text('새 버전이 나왔어요'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('현재 버전: v$appVersion', key: const Key('update-current')),
                Text('최신 버전: ${rel.tag}',
                    key: const Key('update-latest'),
                    style: tt.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600, color: cs.primary)),
                if (alreadySkipped)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('이전에 건너뛰기로 한 버전이에요.',
                        style:
                            tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ),
                if (notes.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text('변경 사항', style: tt.titleSmall),
                  const SizedBox(height: 4),
                  Text(notes,
                      key: const Key('update-notes'), style: tt.bodySmall),
                ],
                const SizedBox(height: 12),
                Text('받은 APK를 설치하면 기존 앱 위에 덮어써져 서재 · 북마크 · 설정이 그대로 남아요.',
                    style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
              ],
            ),
          ),
        ),
        actionsOverflowButtonSpacing: 4,
        actions: [
          TextButton(
            key: const Key('update-later'),
            onPressed: () => Navigator.pop(context, UpdateChoice.later),
            child: const Text('나중에'),
          ),
          TextButton(
            key: const Key('update-skip'),
            onPressed: () => Navigator.pop(context, UpdateChoice.skip),
            child: const Text('이 버전 건너뛰기'),
          ),
          FilledButton.icon(
            key: const Key('update-download'),
            icon: const Icon(Icons.download),
            onPressed: () => Navigator.pop(context, UpdateChoice.download),
            label: const Text('업데이트 다운로드'),
          ),
        ],
      );
    },
  );
}

/// 받기 · 확인 · 설치 창 — [UpdateController] 상태를 그대로 보여 줘요.
/// (창이 다시 그려져도 상태는 컨트롤러에 있으니 진행률 · 결과가 유지돼요)
class UpdateDownloadDialog extends StatefulWidget {
  const UpdateDownloadDialog({super.key});

  @override
  State<UpdateDownloadDialog> createState() => _UpdateDownloadDialogState();
}

class _UpdateDownloadDialogState extends State<UpdateDownloadDialog>
    with WidgetsBindingObserver {
  UpdateController get c => UpdateFlow.controller;
  bool _autoInstalled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    c.addListener(_onState);
    if (c.phase == UpdatePhase.available) unawaited(c.download());
    if (c.phase == UpdatePhase.readyToInstall) _onState();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    c.removeListener(_onState);
    super.dispose();
  }

  void _onState() {
    if (!mounted) return;
    // 확인을 마치면 한 번 바로 설치 화면
    if (c.phase == UpdatePhase.readyToInstall && !_autoInstalled) {
      _autoInstalled = true;
      unawaited(c.install());
    }
    setState(() {});
  }

  /// 설치 허용 설정에서 돌아오면 바로 설치 화면으로 (권한 거부 복구)
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        c.state.error == UpdateErrorCode.installPermissionDenied) {
      unawaited(c.install());
    }
  }

  void _close() {
    if (c.phase == UpdatePhase.downloading) c.cancelDownload();
    if (c.phase == UpdatePhase.readyToInstall) {
      c.finish(); // 받은 APK 정리
    } else if (c.phase != UpdatePhase.downloading &&
        c.phase != UpdatePhase.verifying) {
      c.reset();
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final s = c.state;
    final url = s.release?.apk?.url ?? '';
    final p = s.progress;
    final (Widget body, List<Widget> actions) = switch (s.phase) {
      UpdatePhase.downloading || UpdatePhase.available => (
          Column(mainAxisSize: MainAxisSize.min, children: [
            LinearProgressIndicator(
                key: const Key('update-progress'), value: p.fraction),
            const SizedBox(height: 8),
            Row(children: [
              Text(p.percentLabel,
                  key: const Key('update-percent'), style: tt.titleMedium),
              const Spacer(),
              Text(p.sizeLabel, key: const Key('update-size')),
            ]),
            if (p.resumedFrom > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                    '이어받는 중 (${DownloadProgress.mb(p.resumedFrom)} MB부터)',
                    key: const Key('update-resumed'),
                    style: tt.bodySmall),
              ),
          ]),
          [
            // 취소: 받기를 멈추고 받던 파일을 지워요
            TextButton(
                key: const Key('update-cancel'),
                onPressed: _close,
                child: const Text('취소')),
          ]
        ),
      UpdatePhase.verifying => (
          const Row(children: [
            SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2)),
            SizedBox(width: 12),
            Expanded(child: Text('받은 파일을 확인하는 중 (SHA-256)…')),
          ]),
          const <Widget>[]
        ),
      UpdatePhase.readyToInstall
          when s.error == UpdateErrorCode.installPermissionDenied =>
        (
          const Text('설치하려면 이 앱에 "출처를 알 수 없는 앱 설치"를 허용해 주세요. '
              '설정에서 켜고 돌아오면 바로 설치 화면이 열려요.'),
          [
            TextButton(onPressed: _close, child: const Text('닫기')),
            FilledButton(
                key: const Key('update-open-settings'),
                onPressed: ApkInstaller.openInstallSettings,
                child: const Text('설정 열기')),
          ]
        ),
      UpdatePhase.readyToInstall => (
          Text(s.error == null
              ? '설치 화면에서 "업데이트"를 누르면 기존 앱 위에 설치돼요.\n'
                  '"앱이 설치되지 않았습니다"가 나오면 예전 임시 키로 서명된 앱이라서예요 '
                  '— 설정 > 백업 · 복원에서 내보낸 뒤 한 번만 지우고 설치해 주세요.'
              : s.message ?? s.error!.message),
          [
            TextButton(onPressed: _close, child: const Text('닫기')),
            FilledButton(
                key: const Key('update-install-again'),
                onPressed: () => unawaited(c.install()),
                child: const Text('설치 화면 다시 열기')),
          ]
        ),
      _ => (
          Text(
              '받지 못했어요: ${s.message ?? s.error?.message ?? ''}'
              '${s.error == UpdateErrorCode.checksumMismatch ? '' : '\n브라우저로 받아 설치할 수도 있어요.'}',
              key: Key('update-error-${s.error?.name ?? 'unknown'}')),
          [
            TextButton(onPressed: _close, child: const Text('닫기')),
            TextButton(
                key: const Key('update-retry'),
                onPressed: s.release?.apk == null
                    ? null
                    : () => unawaited(c.download()),
                child: const Text('다시 시도')),
            // 확인값이 맞지 않은 파일은 다른 경로로도 받게 하지 않아요 (무결성 우회 금지)
            if (s.error != UpdateErrorCode.checksumMismatch)
              FilledButton(
                  key: const Key('update-browser'),
                  onPressed: () {
                    _close();
                    UpdateFlow.openInBrowser(context, url);
                  },
                  child: const Text('브라우저로 받기')),
          ]
        ),
    };
    return AlertDialog(
      key: const Key('update-download-dialog'),
      title: Text('${s.release?.tag ?? ''} 받기', style: tt.titleLarge),
      content: SizedBox(width: 400, child: body),
      actions: actions,
    );
  }
}

/// 앱으로 돌아올 때마다 업데이트 파일 정리 (사용 중인 파일은 [UpdateCache]가 보호)
class _ResumeCleaner with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(UpdateCache.sweep());
  }
}
