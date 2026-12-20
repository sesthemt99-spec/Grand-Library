import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:toonhub/app_info.dart';

/// GitHub Release 자동 업로드 설정 점검
void main() {
  final wf = File('.github/workflows/build-apk.yml').readAsStringSync();

  test('v* 태그 · 수동 실행(release 옵션)에서만 Release, 쓰기 권한 명시', () {
    expect(wf, contains("tags: ['v*']"));
    expect(wf, contains("branches: ['**']"));
    expect(wf, contains('workflow_dispatch:'));
    expect(wf, contains('release:'));
    expect(wf, contains('permissions:\n  contents: write'));
    expect(wf, contains("startsWith(github.ref, 'refs/tags/v')"));
    expect(wf, contains('inputs.release'));
    expect(wf, contains('gh release create'));
    expect(wf, contains('gh release upload'));
    expect(wf, contains('--clobber'));
    // 고정 키(Secrets) 그대로 · 아티팩트 업로드 유지
    expect(wf, contains('secrets.ANDROID_KEYSTORE_BASE64'));
    expect(wf, contains('actions/upload-artifact'));
    // debug 키 APK · 버전이 다른 태그는 올리지 않음
    expect(wf, contains(r'"$GL_SIGNING" != "release"'));
    expect(wf, contains('--check-version'));
  });

  Map<String, String> notes(String tag, {List<String> extra = const []}) {
    final dir = Directory.systemTemp.createTempSync('gl-rel');
    addTearDown(() => dir.deleteSync(recursive: true));
    final r = Process.runSync('python3', [
      'tool/release_notes.py',
      tag,
      '--sha256',
      'abc123',
      '--title-out',
      '${dir.path}/t',
      '--notes-out',
      '${dir.path}/n',
      ...extra,
    ]);
    expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
    return {
      'title': File('${dir.path}/t').readAsStringSync(),
      'notes': File('${dir.path}/n').readAsStringSync(),
    };
  }

  test('Release 제목 · 본문: 버전 태그 + 패치노트 변경 요약 + 서명 지문', () {
    final top = patchNotes.first;
    final tag = 'v$appVersion';
    final n = notes(tag, extra: ['--check-version']);
    expect(n['title'], 'Grand Library $tag — ${top.title}');
    expect(n['notes'], contains(tag));
    expect(n['notes'], contains('변경 요약 — ${top.title}'));
    for (final item in top.items) {
      expect(n['notes'], contains('- $item'));
    }
    expect(n['notes'], contains('grand-library-$tag.apk'));
    expect(n['notes'], contains('abc123'));
  });

  test('CHANGELOG.md 에 현재 버전 절이 있으면 Release 본문에 통합 변경으로 들어가요', () {
    final cl = File('CHANGELOG.md').readAsStringSync();
    expect(cl, contains('## [$appVersion]'));
    final n = notes('v$appVersion')['notes']!;
    expect(n, contains('### 통합 변경'));
    // 현재 버전 절 본문이 그대로 들어가고, 다른 버전 절은 섞이지 않아요
    final start = cl.indexOf('## [$appVersion]');
    final next = cl.indexOf('\n## [', start + 1);
    final body = cl
        .substring(cl.indexOf('\n', start) + 1, next < 0 ? cl.length : next)
        .trim();
    expect(n, contains(body));
    if (next >= 0) {
      final other = cl.substring(next + 1, cl.indexOf('\n', next + 1));
      expect(n, isNot(contains(other.replaceFirst('## ', '### '))));
    }
    expect(n.indexOf('### 통합 변경'), lessThan(n.indexOf('### 설치')));
  });

  test('태그 버전이 앱 버전과 다르면 실패', () {
    final r = Process.runSync(
        'python3', ['tool/release_notes.py', 'v0.0.1', '--check-version']);
    expect(r.exitCode, isNot(0));
  });
}
