import 'dart:async';
import 'dart:io' show File;

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_info.dart';
import 'apk_installer.dart';
import 'update_cache.dart';
import 'update_checker.dart';

enum UpdateChoice { later, skip, download }

/// 업데이트 확인 → (새 버전이면) 안내 다이얼로그 → 다운로드 · 설치.
///
/// [manual] = false (앱 시작): 조용히 — 오류 · 호출 제한 · 최신이어도 아무것도 안 띄워요.
/// [manual] = true (설정 '업데이트 확인'): 결과를 짧게 알려 줘요.
class UpdateFlow {
  static UpdateChecker checker = UpdateChecker.instance;

  /// 앱 시작 자동 확인 (테스트 · 안드로이드 외 기기에선 꺼짐)
  static bool Function() autoCheckEnabled = () => ApkInstaller.isAndroid();

  static bool _running = false;
  static _ResumeCleaner? _resumeCleaner;

  /// 앱 시작 시: 남은 업데이트 APK 정리 + (앱으로 돌아올 때마다 정리) +
  /// 잠깐 기다렸다가 백그라운드에서 새 버전 확인 (첫 화면을 막지 않게)
  static void scheduleStartupCheck(GlobalKey<NavigatorState> nav,
      {Duration delay = const Duration(seconds: 4)}) {
    if (!autoCheckEnabled()) return;
    // 지난번에 받은 · 설치한 APK 정리 (업데이트가 끝나면 앱이 새로 시작돼요)
    unawaited(UpdateCache.cleanup());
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
      final r = await checker.check(manual: manual);
      if (!context.mounted) return;
      if (r.status == UpdateStatus.available && r.release != null) {
        await _offer(context, r.release!, manual: manual);
        return;
      }
      if (!manual) return; // 자동 확인은 조용히
      final msg = switch (r.status) {
        UpdateStatus.upToDate => r.message ?? '최신 버전(v$appVersion)을 쓰고 있어요.',
        _ => r.message ?? '업데이트를 확인하지 못했어요.',
      };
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
      case UpdateChoice.download:
        await startDownload(context, rel);
      case UpdateChoice.later:
      case null:
        break;
    }
  }

  /// 앱 안에서 받아 설치 화면 열기 (안드로이드). 안 되면 브라우저로.
  static Future<void> startDownload(
      BuildContext context, ReleaseInfo rel) async {
    final apk = rel.apk;
    if (apk == null) return;
    final dir = await ApkInstaller.cacheDir();
    if (!context.mounted) return;
    if (dir == null) {
      await openInBrowser(context, apk.url);
      return;
    }
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => UpdateDownloadDialog(
        release: rel,
        download: ApkDownload(apk, sha256Asset: rel.sha256, dir: dir),
      ),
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

/// 업데이트 안내: 현재 · 최신 버전, 릴리스 노트 요약, 나중에 / 건너뛰기 / 다운로드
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

/// 앱 안 다운로드 진행 → 설치 화면. 권한이 없으면 설정으로 안내, 실패하면 브라우저로.
class UpdateDownloadDialog extends StatefulWidget {
  final ReleaseInfo release;
  final ApkDownload download;
  const UpdateDownloadDialog(
      {super.key, required this.release, required this.download});

  @override
  State<UpdateDownloadDialog> createState() => _UpdateDownloadDialogState();
}

enum _Phase { downloading, needPermission, ready, failed }

class _UpdateDownloadDialogState extends State<UpdateDownloadDialog>
    with WidgetsBindingObserver {
  _Phase _phase = _Phase.downloading;
  DownloadProgress _progress = DownloadProgress.zero;
  File? _file;
  String _error = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.download.cancel();
    // 창을 닫으면 받은 APK도 정리 (설치 화면은 이미 파일을 읽었거나 닫힌 뒤)
    final f = _file;
    if (f != null) UpdateCache.release(f.path, delete: true);
    super.dispose();
  }

  /// 설치 허용 설정에서 돌아오면 바로 설치 화면으로
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _phase == _Phase.needPermission) {
      _install();
    }
  }

  Future<void> _start() async {
    setState(() {
      _phase = _Phase.downloading;
      _progress = DownloadProgress(0, widget.release.apk?.size ?? 0);
    });
    try {
      final f = await widget.download.run((p) {
        if (mounted) setState(() => _progress = p);
      });
      if (!mounted) return;
      _file = f;
      await _install();
    } on DownloadCancelled {
      // 닫힘
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _Phase.failed;
        _error = '$e'.replaceFirst(RegExp(r'^\w+(Exception|Error): ?'), '');
      });
    }
  }

  Future<void> _install() async {
    final f = _file;
    if (f == null) return;
    if (!await ApkInstaller.canInstall()) {
      if (mounted) setState(() => _phase = _Phase.needPermission);
      return;
    }
    final ok = await ApkInstaller.install(f);
    if (!mounted) return;
    if (ok) {
      setState(() => _phase = _Phase.ready);
    } else {
      setState(() {
        _phase = _Phase.failed;
        _error = '설치 화면을 열지 못했어요.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final url = widget.release.apk?.url ?? '';
    final (Widget body, List<Widget> actions) = switch (_phase) {
      _Phase.downloading => (
          Column(mainAxisSize: MainAxisSize.min, children: [
            LinearProgressIndicator(
                key: const Key('update-progress'), value: _progress.fraction),
            const SizedBox(height: 8),
            Row(children: [
              Text(_progress.percentLabel,
                  key: const Key('update-percent'), style: tt.titleMedium),
              const Spacer(),
              Text(_progress.sizeLabel, key: const Key('update-size')),
            ]),
          ]),
          [
            // 취소: 받기를 멈추고 받던 파일을 지워요
            TextButton(
                key: const Key('update-cancel'),
                onPressed: () {
                  widget.download.cancel();
                  Navigator.pop(context);
                },
                child: const Text('취소')),
          ]
        ),
      _Phase.needPermission => (
          const Text('설치하려면 이 앱에 "출처를 알 수 없는 앱 설치"를 허용해 주세요. '
              '설정에서 켜고 돌아오면 바로 설치 화면이 열려요.'),
          [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('닫기')),
            FilledButton(
                key: const Key('update-open-settings'),
                onPressed: ApkInstaller.openInstallSettings,
                child: const Text('설정 열기')),
          ]
        ),
      _Phase.ready => (
          const Text('설치 화면에서 "업데이트"를 누르면 기존 앱 위에 설치돼요.\n'
              '"앱이 설치되지 않았습니다"가 나오면 예전 임시 키로 서명된 앱이라서예요 '
              '— 설정 > 백업 · 복원에서 내보낸 뒤 한 번만 지우고 설치해 주세요.'),
          [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('닫기')),
            FilledButton(onPressed: _install, child: const Text('설치 화면 다시 열기')),
          ]
        ),
      _Phase.failed => (
          Text('받지 못했어요: $_error\n브라우저로 받아 설치할 수도 있어요.'),
          [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('닫기')),
            TextButton(onPressed: _start, child: const Text('다시 시도')),
            FilledButton(
                key: const Key('update-browser'),
                onPressed: () {
                  Navigator.pop(context);
                  UpdateFlow.openInBrowser(context, url);
                },
                child: const Text('브라우저로 받기')),
          ]
        ),
    };
    return AlertDialog(
      key: const Key('update-download-dialog'),
      title: Text('${widget.release.tag} 받기', style: tt.titleLarge),
      content: SizedBox(width: 400, child: body),
      actions: actions,
    );
  }
}

/// 앱으로 돌아올 때마다 남은 업데이트 APK 정리 (사용 중인 파일은 [UpdateCache]가 보호)
class _ResumeCleaner with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(UpdateCache.cleanup());
  }
}
