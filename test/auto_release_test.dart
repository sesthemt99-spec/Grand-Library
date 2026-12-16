import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// PR 병합 [release] · 수동 bump_patch 자동 태그 (tool/auto_release.py + 워크플로)
void main() {
  final script = File('tool/auto_release.py').absolute.path;
  final wf = File('.github/workflows/build-apk.yml').readAsStringSync();

  /// pubspec · app_info 사본이 든 임시 폴더
  Directory sandbox(String pubVersion) {
    final d = Directory.systemTemp.createTempSync('gl-auto');
    addTearDown(() => d.deleteSync(recursive: true));
    File('${d.path}/pubspec.yaml').writeAsStringSync(File('pubspec.yaml')
        .readAsStringSync()
        .replaceFirst(
            RegExp(r'^version:.*$', multiLine: true), 'version: $pubVersion'));
    Directory('${d.path}/lib').createSync();
    File('${d.path}/lib/app_info.dart')
        .writeAsStringSync(File('lib/app_info.dart').readAsStringSync());
    return d;
  }

  Map<String, String> next(Directory d, String tags) {
    final r = Process.runSync('python3', [script, 'next', '--tags', tags],
        workingDirectory: d.path);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    return {
      for (final l in (r.stdout as String).trim().split('\n'))
        l.split('=')[0]: l.split('=')[1]
    };
  }

  group('다음 버전', () {
    test('최신 태그와 같은 버전이면 패치 +1, 빌드 +1', () {
      final n = next(sandbox('1.18.0+37'), 'v1.17.2 v1.18.0');
      expect(n, {
        'version': '1.18.1',
        'build': '38',
        'tag': 'v1.18.1',
        'bumped': 'true'
      });
    });

    test('태그가 더 앞서 있으면 태그 기준 +1, 이미 있는 태그는 건너뜀', () {
      expect(next(sandbox('1.18.0+37'), 'v1.18.0 v1.18.3')['tag'], 'v1.18.4');
      expect(next(sandbox('1.18.0+37'), 'v1.18.0 v1.18.1 v1.18.2')['tag'],
          'v1.18.3');
    });

    test('PR 에서 이미 올린(아직 태그 없는) 버전은 그대로 릴리스', () {
      final n = next(sandbox('1.19.0+40'), 'v1.18.0');
      expect(n['tag'], 'v1.19.0');
      expect(n['bumped'], 'false');
      expect(n['build'], '41');
      // 태그가 하나도 없을 때도
      expect(next(sandbox('1.0.0+1'), '')['tag'], 'v1.0.0');
    });

    test('태그 순서는 숫자로 (1.18.10 > 1.18.9)', () {
      expect(next(sandbox('1.18.0+37'), 'v1.18.9 v1.18.10')['tag'], 'v1.18.11');
    });
  });

  test(
      '적용: pubspec · appVersion · appBuild · 패치노트 맨 위 (따옴표 · \$ · [release] 처리)',
      () {
    final d = sandbox('9.9.0+90');
    final r = Process.runSync(
        'python3',
        [
          script,
          'apply',
          '--version',
          '9.9.1',
          '--build',
          '91',
          '--title',
          "웹툰 '빠른' 넘김 \$HOME [Release]",
          '--item',
          'PR #26: 개선 [release]',
        ],
        workingDirectory: d.path);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    expect(File('${d.path}/pubspec.yaml').readAsStringSync(),
        contains('version: 9.9.1+91'));
    final src = File('${d.path}/lib/app_info.dart').readAsStringSync();
    expect(src, contains("appVersion = '9.9.1'"));
    expect(src, contains('appBuild = 91;'));
    final top = src.indexOf("PatchNote('9.9.1'");
    expect(top, greaterThan(0));
    expect(top, src.indexOf("PatchNote('")); // 맨 위
    expect(src, contains(r"PatchNote('9.9.1', '웹툰 \'빠른\' 넘김 \$HOME', ["));
    expect(src, contains("'PR #26: 개선',"));
    final block = src.substring(top, src.indexOf(']),', top));
    expect(block.toLowerCase(), isNot(contains('[release]')));
    // 이미 그 버전의 패치노트가 있으면 새로 넣지 않음 (PR 에서 직접 쓴 노트 유지)
    Process.runSync(
        'python3',
        [
          script,
          'apply',
          '--version',
          '9.9.1',
          '--build',
          '92',
          '--title',
          'x'
        ],
        workingDirectory: d.path);
    final again = File('${d.path}/lib/app_info.dart').readAsStringSync();
    expect("PatchNote('9.9.1'".allMatches(again).length, 1);
    expect(again, contains('appBuild = 92;'));
  });

  group('워크플로', () {
    test('PR 병합 [release] · 수동 bump_patch → 자동 태그, 기존 트리거 유지', () {
      expect(wf,
          contains('pull_request:\n    types: [closed]\n    branches: [main]'));
      expect(wf, contains('github.event.pull_request.merged == true'));
      expect(wf, contains("grep -qi '\\[release\\]'")); // 대소문자 무시
      expect(wf, contains('bump_patch:'));
      expect(wf, contains("tags: ['v*']"));
      expect(wf, contains('release:\n        description'));
      expect(wf, contains('python3 tool/auto_release.py next'));
      expect(wf, contains('git push --atomic origin HEAD:refs/heads/main'));
      expect(wf, contains('permissions:\n  contents: write'));
    });

    test('무한 루프 없음: GITHUB_TOKEN 푸시 + 같은 실행 안에서 새 태그 빌드', () {
      // PAT 를 쓰지 않음 (GITHUB_TOKEN 푸시는 워크플로를 다시 부르지 않음)
      expect(wf, isNot(contains('secrets.RELEASE_PAT')));
      expect(wf, isNot(contains('persist-credentials: false')));
      expect(wf, contains('needs: auto-tag'));
      expect(wf, contains('ref: \${{ needs.auto-tag.outputs.tag }}'));
      expect(wf, contains("needs.auto-tag.outputs.tag != ''"));
      expect(wf, contains('GL_AUTO_TAG'));
      // 병합 PR 이라도 [release] 가 없으면 빌드 잡도 돌지 않음 (main 푸시 빌드가 따로 있음)
      expect(
          wf,
          contains(
              "(github.event_name != 'pull_request' || needs.auto-tag.outputs.tag != '')"));
      // 동시에 병합돼도 한 번에 하나씩
      expect(wf, contains('group: auto-release-tag'));
    });
  });
}
