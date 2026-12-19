import 'package:flutter/foundation.dart';

/// 자가 업데이트 단일 상태머신 (8단계).
///
///   idle ─▶ checking ─▶ available ─▶ downloading ─▶ verifying ─▶ readyToInstall
///                 │           │            │              │
///                 ├─▶ upToDate │            ├─▶ failed ◀───┘ (checksumMismatch 등)
///                 └─▶ failed   └────────────┘
///
/// - `readyToInstall` 로는 오직 `verifying` 에서, SHA-256 이 맞을 때만 갈 수 있어요.
/// - `failed` · `upToDate` · `readyToInstall` 에서 다시 `checking`/`idle` 로 돌아갈 수 있어요.
enum UpdatePhase {
  idle,
  checking,
  available,
  downloading,
  verifying,
  readyToInstall,
  upToDate,
  failed,
}

/// 허용된 전이 (그 밖은 [UpdateTransitionError])
const Map<UpdatePhase, Set<UpdatePhase>> updateTransitions = {
  UpdatePhase.idle: {UpdatePhase.checking, UpdatePhase.failed},
  UpdatePhase.checking: {
    UpdatePhase.available,
    UpdatePhase.upToDate,
    UpdatePhase.failed,
    UpdatePhase.idle,
  },
  UpdatePhase.available: {
    UpdatePhase.downloading,
    UpdatePhase.checking,
    UpdatePhase.idle,
    UpdatePhase.failed,
  },
  UpdatePhase.downloading: {
    UpdatePhase.verifying,
    UpdatePhase.failed,
    UpdatePhase.available, // 취소
  },
  // 확인 단계에서만 설치 준비로 (해시가 맞을 때)
  UpdatePhase.verifying: {UpdatePhase.readyToInstall, UpdatePhase.failed},
  UpdatePhase.readyToInstall: {
    UpdatePhase.readyToInstall, // 설치 화면 다시 열기 · 권한 거부 기록
    UpdatePhase.idle,
    UpdatePhase.checking,
    UpdatePhase.failed,
  },
  UpdatePhase.upToDate: {UpdatePhase.checking, UpdatePhase.idle},
  UpdatePhase.failed: {
    UpdatePhase.checking,
    UpdatePhase.downloading, // 다시 시도 (이어받기)
    UpdatePhase.idle,
    UpdatePhase.available,
  },
};

bool canTransition(UpdatePhase from, UpdatePhase to) =>
    updateTransitions[from]?.contains(to) ?? false;

class UpdateTransitionError extends StateError {
  UpdateTransitionError(UpdatePhase from, UpdatePhase to)
      : super('업데이트 상태 전이 금지: ${from.name} → ${to.name}');
}

/// 업데이트 오류 코드 (13종)
enum UpdateErrorCode {
  /// 인터넷 연결 · DNS · 소켓 오류
  network('업데이트 서버에 연결하지 못했어요. 인터넷 연결을 확인해 주세요.'),

  /// 응답이 너무 늦음
  timeout('응답이 너무 늦어요. 잠시 후 다시 시도해 주세요.'),

  /// GitHub API 호출 제한 (403/429) — 쿨다운 중
  rateLimited('GitHub 확인 횟수 제한에 걸렸어요.'),

  /// 그 밖의 HTTP 오류 (404 제외 4xx/5xx)
  httpError('업데이트 정보를 받지 못했어요.'),

  /// JSON · 태그 형식을 읽지 못함
  invalidResponse('업데이트 정보를 읽지 못했어요.'),

  /// 새 버전에 .apk 가 없음
  noApkAsset('새 버전이 나왔지만 아직 APK 파일이 준비되지 않았어요.'),

  /// .sha256 이 없거나 계산값과 다름 → 받은 파일 삭제
  checksumMismatch('받은 파일의 확인값(SHA-256)이 없거나 맞지 않아 지웠어요.'),

  /// 받은 크기가 릴리스 정보와 다름
  sizeMismatch('받은 파일 크기가 맞지 않아요.'),

  /// 저장 공간 · 파일 쓰기 오류
  storage('파일을 저장하지 못했어요. 저장 공간을 확인해 주세요.'),

  /// 사용자가 취소
  cancelled('받기를 취소했어요.'),

  /// '출처를 알 수 없는 앱 설치' 권한이 없음
  installPermissionDenied('설치하려면 이 앱에 "출처를 알 수 없는 앱 설치"를 허용해 주세요.'),

  /// 설치 화면을 열지 못함
  installFailed('설치 화면을 열지 못했어요.'),

  /// 안드로이드가 아님 (앱 안 설치 불가 → 브라우저로)
  unsupportedPlatform('이 기기에서는 앱 안에서 설치할 수 없어요. 브라우저로 받아 주세요.');

  final String message;
  const UpdateErrorCode(this.message);
}

/// 실패 하나 (코드 + 덧붙일 말)
class UpdateFailure implements Exception {
  final UpdateErrorCode code;
  final String? detail;
  const UpdateFailure(this.code, [this.detail]);

  String get message =>
      detail == null ? code.message : '${code.message} ($detail)';

  @override
  String toString() =>
      'UpdateFailure(${code.name}${detail == null ? '' : ': $detail'})';
}

/// 받기 진행 (바이트)
@immutable
class DownloadProgress {
  final int received;

  /// 전체 크기 (모르면 0)
  final int total;

  /// 이어받기로 시작한 위치 (처음부터면 0)
  final int resumedFrom;
  const DownloadProgress(this.received, this.total, {this.resumedFrom = 0});

  static const zero = DownloadProgress(0, 0);

  bool get known => total > 0;

  /// 0.0 ~ 1.0 (전체 크기를 모르면 null)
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

  String get sizeLabel =>
      known ? '${mb(received)} / ${mb(total)} MB' : '${mb(received)} MB';

  String get percentLabel => percent == null ? '' : '$percent%';
}
