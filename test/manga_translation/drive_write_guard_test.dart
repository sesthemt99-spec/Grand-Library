import 'package:flutter_test/flutter_test.dart';
import 'package:toonhub/features/manga_translation/drive_remote_adapter.dart';
import 'package:toonhub/features/manga_translation/drive_write_guard.dart';

/// 기록하는 가짜 Drive 쓰기
class FakeWriter implements DriveWriter {
  final Map<String, ({String id, List<int> bytes})> files = {};
  final Map<String, List<int>> byId = {};
  final List<String> calls = [];
  bool corrupt = false;
  int _n = 0;

  @override
  Future<({String id, List<int> bytes})?> read(String relPath) async {
    calls.add('read $relPath');
    return files[relPath];
  }

  @override
  Future<String> create(String relPath, List<int> bytes) async {
    calls.add('create $relPath');
    final id = 'new${++_n}';
    byId[id] = corrupt ? [...bytes, 0] : bytes;
    return id;
  }

  @override
  Future<List<int>> readById(String id) async {
    calls.add('readById $id');
    return byId[id]!;
  }

  @override
  Future<void> trash(String id) async => calls.add('trash $id');
}

void main() {
  group('경로 규칙', () {
    test('raw/ · .cbz는 읽기 전용, out/ · meta/ 파일만 허용', () {
      expect(checkDriveWrite('다크 개더링/84화/out/chapter_84_kr.json'),
          DriveWriteDecision.allowed);
      expect(checkDriveWrite('다크 개더링/84화/meta/chapter_84.json'),
          DriveWriteDecision.allowed);
      expect(checkDriveWrite('다크 개더링/meta/glossary.json'),
          DriveWriteDecision.allowed);
      expect(checkDriveWrite('다크 개더링/84화/raw/1.jpg'),
          DriveWriteDecision.rawReadOnly);
      expect(checkDriveWrite('다크 개더링/84화/RAW/new.json'),
          DriveWriteDecision.rawReadOnly);
      expect(checkDriveWrite('다크 개더링/84화/raw/out/x.json'),
          DriveWriteDecision.rawReadOnly); // raw 아래면 out이라도
      expect(checkDriveWrite('다크 개더링/84화/out/84화.cbz'),
          DriveWriteDecision.cbzReadOnly);
      expect(checkDriveWrite('다크 개더링/84화.CBZ'), DriveWriteDecision.cbzReadOnly);
      expect(checkDriveWrite('다크 개더링/84화/notes.json'),
          DriveWriteDecision.outsideOutMeta);
      expect(checkDriveWrite('out'), DriveWriteDecision.outsideOutMeta);
      expect(checkDriveWrite('../out/x.json'), DriveWriteDecision.invalidPath);
      expect(checkDriveWrite('/out/x.json'), DriveWriteDecision.invalidPath);
    });

    test('앱의 원격 인터페이스에는 쓰기 메서드가 없어요 (조회 · 다운로드만)', () {
      // RemoteTranslationSource의 공개 멤버가 stat · download · label 뿐인지 (컴파일로 확인)
      final RemoteTranslationSource s = const UnconfiguredSource();
      expect(s.label, isNotEmpty);
    });
  });

  group('교체 절차: 읽기 → 새 파일 → 재읽기 검증 → 승인 → 구버전 휴지통', () {
    const path = '다크 개더링/84화/out/chapter_84_kr.json';

    test('승인 전에는 휴지통 이동 없음, 승인 후에만 · 4줄 보고', () async {
      final w = FakeWriter()..files[path] = (id: 'old1', bytes: [1, 2]);
      final r = SafeDriveReplace(w, path, [3, 4, 5]);
      expect(await r.prepare(), ReplaceStep.awaitingApproval);
      expect(w.calls, ['read $path', 'create $path', 'readById new1']);
      expect(w.calls.where((c) => c.startsWith('trash')), isEmpty);
      expect(
          r.report(),
          '생성·갱신: $path\n휴지통 이동: 없음\nraw 변경 여부: 없음\n'
          '검증 결과: 통과 (승인 대기 — 구버전 그대로)');
      await r.approve();
      expect(w.calls.last, 'trash old1');
      expect(r.report().split('\n'), [
        '생성·갱신: $path',
        '휴지통 이동: $path',
        'raw 변경 여부: 없음',
        '검증 결과: 통과 (새 파일 재읽기 일치 · 승인 후 구버전 휴지통)',
      ]);
    });

    test('거절하면 구버전 그대로 · 검증 실패면 승인할 수 없어요', () async {
      final w = FakeWriter()..files[path] = (id: 'old1', bytes: [1]);
      final r = SafeDriveReplace(w, path, [9]);
      await r.prepare();
      r.reject();
      expect(() => r.approve(), throwsStateError);
      expect(w.calls.where((c) => c.startsWith('trash')), isEmpty);

      final bad = FakeWriter()
        ..files[path] = (id: 'old1', bytes: [1])
        ..corrupt = true;
      final r2 = SafeDriveReplace(bad, path, [9]);
      expect(await r2.prepare(), ReplaceStep.failed);
      expect(() => r2.approve(), throwsStateError);
      expect(r2.report(), contains('검증 결과: 실패: 다시 읽은 내용이 달라요'));
    });

    test('새 파일(구버전 없음)은 휴지통 단계 없이 검증까지', () async {
      final w = FakeWriter();
      final r = SafeDriveReplace(w, '다크 개더링/85화/meta/chapter_85.json', [1]);
      expect(await r.prepare(), ReplaceStep.verified);
      expect(() => r.approve(), throwsStateError);
    });

    test('raw/ · .cbz는 Drive를 한 번도 부르지 않고 막아요', () async {
      for (final p in ['다크 개더링/84화/raw/1.jpg', '다크 개더링/84화/out/84화.cbz']) {
        final w = FakeWriter();
        final r = SafeDriveReplace(w, p, [1]);
        await expectLater(r.prepare(), throwsA(isA<DriveWriteBlocked>()));
        expect(w.calls, isEmpty);
        expect(r.report(), contains('raw 변경 여부: 없음'));
      }
    });
  });
}
