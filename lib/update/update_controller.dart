import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'apk_installer.dart';
import 'update_cache.dart';
import 'update_checker.dart';
import 'update_state.dart';

/// 업데이트 상태 하나 (불변)
@immutable
class UpdateState {
  final UpdatePhase phase;
  final ReleaseInfo? release;
  final DownloadProgress progress;
  final UpdateErrorCode? error;
  final String? message;

  /// 확인을 마친 APK (readyToInstall 에서만)
  final String? apkPath;

  /// 이 버전을 건너뛰기로 했는지 (자동 확인이면 안내 안 함)
  final bool skipped;
  final DateTime? retryAt;

  const UpdateState({
    this.phase = UpdatePhase.idle,
    this.release,
    this.progress = DownloadProgress.zero,
    this.error,
    this.message,
    this.apkPath,
    this.skipped = false,
    this.retryAt,
  });

  static const initial = UpdateState();

  /// 설치 준비 상태인데 설치를 못 한 이유 (권한 거부 등, 파일은 그대로)
  bool get installBlocked =>
      phase == UpdatePhase.readyToInstall && error != null;
}

/// 자가 업데이트 컨트롤러 — 앱 전체에 하나.
///
/// 상태를 위젯이 아니라 여기(싱글턴)에 두어서, 태블릿 · 폴더블 회전이나 2단 보기 전환으로
/// 화면이 다시 그려져도 확인 · 받기 · 설치 준비 상태가 사라지지 않아요.
/// 전이는 [updateTransitions] 표만 따르고, `readyToInstall` 은 SHA-256 이 맞을 때만.
class UpdateController extends ChangeNotifier {
  UpdateController({UpdateChecker? checker}) : _checker = checker;
  static final instance = UpdateController();

  UpdateChecker? _checker;
  UpdateChecker get checker => _checker ?? UpdateChecker.instance;
  set checker(UpdateChecker c) => _checker = c;

  UpdateState _state = UpdateState.initial;
  UpdateState get state => _state;
  UpdatePhase get phase => _state.phase;

  ApkDownload? _download;

  /// 테스트 · 플랫폼별 설치 동작 (기본: 안드로이드 채널)
  Future<bool> Function() canInstall = ApkInstaller.canInstall;
  Future<bool> Function(File apk) installApk = ApkInstaller.install;
  Future<String?> Function() cacheDir = ApkInstaller.cacheDir;

  void _set(UpdateState next) {
    if (next.phase != _state.phase &&
        !canTransition(_state.phase, next.phase)) {
      throw UpdateTransitionError(_state.phase, next.phase);
    }
    _state = next;
    notifyListeners();
  }

  /// 처음으로 (안내를 닫았을 때 등). 받는 중이면 취소.
  void reset() {
    _download?.cancel();
    _download = null;
    if (_state.phase == UpdatePhase.idle) return;
    if (_state.phase == UpdatePhase.downloading ||
        _state.phase == UpdatePhase.verifying) {
      return; // 받기 흐름이 스스로 끝내요
    }
    _set(UpdateState(phase: UpdatePhase.idle, release: _state.release));
  }

  bool get busy =>
      _state.phase == UpdatePhase.checking ||
      _state.phase == UpdatePhase.downloading ||
      _state.phase == UpdatePhase.verifying;

  /// 새 버전 확인 → available · upToDate · failed (자동 간격 안이면 idle 로 돌아옴)
  Future<UpdateState> check({bool manual = false}) async {
    if (busy) return _state;
    if (_state.phase == UpdatePhase.readyToInstall && !manual) return _state;
    _set(UpdateState(phase: UpdatePhase.checking, release: _state.release));
    UpdateCheckResult r;
    try {
      r = await checker.check(manual: manual);
    } catch (_) {
      r = const UpdateCheckResult(UpdatePhase.failed,
          error: UpdateErrorCode.network);
    }
    _set(UpdateState(
      phase: r.phase,
      release: r.release,
      error: r.error,
      message: r.message ?? r.error?.message,
      skipped: r.skipped,
      retryAt: r.retryAt,
    ));
    return _state;
  }

  /// 받기 → 확인 → 설치 준비. 실패하면 failed (확인값 문제면 파일 삭제됨).
  Future<UpdateState> download({ApkDownload Function(String dir)? make}) async {
    final rel = _state.release;
    final apk = rel?.apk;
    if (rel == null || apk == null) return _state;
    if (_state.phase != UpdatePhase.available &&
        _state.phase != UpdatePhase.failed) {
      return _state;
    }
    final dir = await cacheDir();
    if (dir == null) {
      _set(UpdateState(
          phase: UpdatePhase.failed,
          release: rel,
          error: UpdateErrorCode.unsupportedPlatform,
          message: UpdateErrorCode.unsupportedPlatform.message));
      return _state;
    }
    final d = _download =
        make?.call(dir) ?? ApkDownload(apk, sha256Asset: rel.sha256, dir: dir);
    _set(UpdateState(
        phase: UpdatePhase.downloading,
        release: rel,
        progress: DownloadProgress(0, apk.size)));
    try {
      final part = await d.download((p) {
        if (_state.phase == UpdatePhase.downloading) {
          _state = UpdateState(
              phase: UpdatePhase.downloading, release: rel, progress: p);
          notifyListeners();
        }
      });
      _set(UpdateState(
          phase: UpdatePhase.verifying,
          release: rel,
          progress: _state.progress));
      final apkFile = await d.verify(part);
      _set(UpdateState(
          phase: UpdatePhase.readyToInstall,
          release: rel,
          progress: _state.progress,
          apkPath: apkFile.path));
    } on UpdateFailure catch (e) {
      if (e.code == UpdateErrorCode.cancelled) {
        _set(UpdateState(phase: UpdatePhase.available, release: rel));
      } else {
        _set(UpdateState(
            phase: UpdatePhase.failed,
            release: rel,
            error: e.code,
            message: e.message,
            progress: _state.progress));
      }
    } finally {
      if (identical(_download, d)) _download = null;
    }
    return _state;
  }

  void cancelDownload() => _download?.cancel();

  /// 안내창에서 고른 릴리스로 받기 준비 (확인 흐름을 거치지 않고 들어온 경우)
  void adopt(ReleaseInfo rel) {
    if (busy) return;
    if ((_state.phase == UpdatePhase.available ||
            _state.phase == UpdatePhase.failed) &&
        _state.release?.tag == rel.tag) {
      return;
    }
    _set(UpdateState(phase: UpdatePhase.checking, release: rel));
    _set(UpdateState(phase: UpdatePhase.available, release: rel));
  }

  /// 받은 APK 를 다 썼을 때 (창 닫기): 파일 정리 후 처음으로
  void finish() {
    final p = _state.apkPath;
    if (p != null) UpdateCache.release(p, delete: true);
    reset();
  }

  /// 설치 화면 열기 (readyToInstall 에서만). 권한이 없으면 상태는 그대로 두고 이유만 남겨요 —
  /// 설정에서 허용하고 돌아와 다시 부르면 바로 설치 화면이 열려요.
  Future<UpdateState> install() async {
    if (_state.phase != UpdatePhase.readyToInstall || _state.apkPath == null) {
      return _state;
    }
    final file = File(_state.apkPath!);
    if (!file.existsSync()) {
      _set(UpdateState(
          phase: UpdatePhase.failed,
          release: _state.release,
          error: UpdateErrorCode.storage,
          message: '받은 파일이 없어졌어요. 다시 받아 주세요.'));
      return _state;
    }
    final base = UpdateState(
        phase: UpdatePhase.readyToInstall,
        release: _state.release,
        progress: _state.progress,
        apkPath: _state.apkPath);
    if (!await canInstall()) {
      _set(UpdateState(
          phase: base.phase,
          release: base.release,
          progress: base.progress,
          apkPath: base.apkPath,
          error: UpdateErrorCode.installPermissionDenied,
          message: UpdateErrorCode.installPermissionDenied.message));
      return _state;
    }
    final ok = await installApk(file);
    _set(ok
        ? base
        : UpdateState(
            phase: base.phase,
            release: base.release,
            progress: base.progress,
            apkPath: base.apkPath,
            error: UpdateErrorCode.installFailed,
            message: UpdateErrorCode.installFailed.message));
    return _state;
  }

  @visibleForTesting
  void debugReset() {
    _download?.cancel();
    _download = null;
    _state = UpdateState.initial;
    _checker = null;
    canInstall = ApkInstaller.canInstall;
    installApk = ApkInstaller.install;
    cacheDir = ApkInstaller.cacheDir;
  }
}
