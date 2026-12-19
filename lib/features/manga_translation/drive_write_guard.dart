/// Google Drive 쓰기 안전 규칙 (MangaTranslate).
///
/// 앱은 지금 Drive에 **쓰지 않아요** (조회 · 다운로드만, 실시간 번역은 기기 캐시에만).
/// 나중에 쓰기(OAuth, 별도 PR)를 붙일 때 반드시 이 가드를 거치게 하려고 규칙을 코드로 둬요.
///
/// 1. `raw/` 폴더와 `.cbz` 파일은 읽기 전용 — 생성 · 수정 · 이동 · 삭제 · 휴지통 모두 막아요
/// 2. 생성 · 갱신은 `…/out/<파일>` · `…/meta/<파일>` 만
/// 3. 기존 파일 교체: 읽기 → 새 파일 생성 → 다시 읽어 검증 → **승인** → 구버전 휴지통 이동
/// 4. 끝나면 4줄 보고: 생성·갱신 / 휴지통 이동 / raw 변경 여부 / 검증 결과
library;

import 'drive_remote_adapter.dart' show safeSegments, RemoteFailure;

enum DriveWriteDecision {
  allowed,

  /// raw/ 아래 (원본)
  rawReadOnly,

  /// .cbz (원본 묶음)
  cbzReadOnly,

  /// out/ · meta/ 바로 아래가 아님
  outsideOutMeta,

  /// .. · 절대 경로 · 빈 조각
  invalidPath;

  String get message => switch (this) {
        allowed => '허용',
        rawReadOnly => 'raw/ 원본은 읽기 전용이에요',
        cbzReadOnly => '.cbz 파일은 읽기 전용이에요',
        outsideOutMeta => 'out/ · meta/ 안의 파일만 만들거나 바꿀 수 있어요',
        invalidPath => '허용하지 않는 경로예요',
      };
}

/// `MangaTranslate/` 아래 상대 경로 하나에 쓰기(생성 · 갱신 · 휴지통)를 해도 되는지
DriveWriteDecision checkDriveWrite(String relPath) {
  final List<String> segs;
  try {
    segs = safeSegments(relPath);
  } on RemoteFailure {
    return DriveWriteDecision.invalidPath;
  }
  if (segs.any((s) => s.toLowerCase() == 'raw'))
    return DriveWriteDecision.rawReadOnly;
  if (segs.last.toLowerCase().endsWith('.cbz'))
    return DriveWriteDecision.cbzReadOnly;
  if (segs.length < 2) return DriveWriteDecision.outsideOutMeta;
  final parent = segs[segs.length - 2].toLowerCase();
  if (parent != 'out' && parent != 'meta')
    return DriveWriteDecision.outsideOutMeta;
  return DriveWriteDecision.allowed;
}

class DriveWriteBlocked implements Exception {
  final String path;
  final DriveWriteDecision decision;
  const DriveWriteBlocked(this.path, this.decision);
  @override
  String toString() => 'DriveWriteBlocked($path: ${decision.message})';
}

/// 실제 Drive 쓰기 (OAuth 연결 시 구현). 가드 밖에서 직접 부르지 마세요.
abstract class DriveWriter {
  /// 경로의 지금 파일 (없으면 null)
  Future<({String id, List<int> bytes})?> read(String relPath);

  /// 같은 폴더에 새 파일을 만들고 id를 돌려줘요 (기존 파일은 그대로)
  Future<String> create(String relPath, List<int> bytes);

  /// id로 다시 읽기 (검증용)
  Future<List<int>> readById(String id);

  /// 휴지통으로 (영구 삭제 아님)
  Future<void> trash(String id);
}

enum ReplaceStep {
  start,
  read,
  created,
  verified,
  awaitingApproval,
  trashed,
  rejected,
  failed
}

/// 교체 절차 하나. [prepare] 뒤 [approve]를 부르기 전에는 아무것도 휴지통으로 가지 않아요.
class SafeDriveReplace {
  final DriveWriter writer;
  final String relPath;
  final List<int> newBytes;
  SafeDriveReplace(this.writer, this.relPath, this.newBytes);

  ReplaceStep step = ReplaceStep.start;
  String? oldId, newId;
  bool? verified;
  final List<String> created = [], trashed = [];
  String? error;

  /// 읽기 → 새 파일 생성 → 재읽기 검증 → 승인 대기
  Future<ReplaceStep> prepare() async {
    final d = checkDriveWrite(relPath);
    if (d != DriveWriteDecision.allowed) {
      step = ReplaceStep.failed;
      error = d.message;
      throw DriveWriteBlocked(relPath, d);
    }
    try {
      final old = await writer.read(relPath);
      oldId = old?.id;
      step = ReplaceStep.read;
      newId = await writer.create(relPath, newBytes);
      created.add(relPath);
      step = ReplaceStep.created;
      final back = await writer.readById(newId!);
      verified = _same(back, newBytes);
      if (!verified!) {
        step = ReplaceStep.failed;
        error = '다시 읽은 내용이 달라요';
        return step;
      }
      step = ReplaceStep.verified;
      // 구버전이 없으면 휴지통 단계도 없어요
      step =
          oldId == null ? ReplaceStep.verified : ReplaceStep.awaitingApproval;
      return step;
    } catch (e) {
      step = ReplaceStep.failed;
      error = '$e';
      rethrow;
    }
  }

  /// 승인: 검증이 끝난 경우에만 구버전을 휴지통으로
  Future<void> approve() async {
    if (step != ReplaceStep.awaitingApproval ||
        oldId == null ||
        verified != true) {
      throw StateError('승인할 단계가 아니에요 ($step)');
    }
    await writer.trash(oldId!);
    trashed.add(relPath);
    step = ReplaceStep.trashed;
  }

  /// 거절: 새 파일은 남기고 구버전도 그대로
  void reject() {
    if (step == ReplaceStep.awaitingApproval) step = ReplaceStep.rejected;
  }

  /// 4줄 보고
  String report() => driveReport(
        createdOrUpdated: created,
        trashed: trashed,
        rawChanged: false, // 가드가 raw/ · .cbz 쓰기를 막아요
        verification: switch (step) {
          ReplaceStep.trashed => '통과 (새 파일 재읽기 일치 · 승인 후 구버전 휴지통)',
          ReplaceStep.awaitingApproval => '통과 (승인 대기 — 구버전 그대로)',
          ReplaceStep.verified => '통과 (새 파일 재읽기 일치)',
          ReplaceStep.rejected => '통과 · 승인 거절 (구버전 그대로)',
          ReplaceStep.failed => '실패: ${error ?? '알 수 없음'}',
          _ => '진행 전',
        },
      );
}

/// 4줄 형식: 생성·갱신 / 휴지통 이동 / raw 변경 여부 / 검증 결과
String driveReport({
  required List<String> createdOrUpdated,
  required List<String> trashed,
  required bool rawChanged,
  required String verification,
}) =>
    [
      '생성·갱신: ${createdOrUpdated.isEmpty ? '없음' : createdOrUpdated.join(', ')}',
      '휴지통 이동: ${trashed.isEmpty ? '없음' : trashed.join(', ')}',
      'raw 변경 여부: ${rawChanged ? '있음' : '없음'}',
      '검증 결과: $verification',
    ].join('\n');

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
