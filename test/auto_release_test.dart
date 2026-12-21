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
    String step(String name) {
      var i = wf.indexOf("- name: '$name'");
      if (i < 0) i = wf.indexOf('- name: $name');
      expect(i, greaterThanOrEqualTo(0), reason: name);
      final j = wf.indexOf('\n      - ', i + 1);
      return wf.substring(i, j < 0 ? wf.length : j);
    }

    test('main 푸시 + 병합 PR 제목 [release] 일 때만 자동 태그, 수동 옵션 유지', () {
      // pull_request(closed) 트리거는 없애고 main 푸시에서 병합 PR 제목을 조회
      expect(wf, isNot(contains('types: [closed]')));
      expect(
          wf,
          contains(
              "github.event_name == 'push' && github.ref == 'refs/heads/main'"));
      final want = step('병합 PR 제목 [release] 확인');
      expect(want, contains(r'commits/$GITHUB_SHA/pulls'));
      expect(want, contains('.merged_at != null'));
      expect(want, contains(r"grep -qi '\[release\]'")); // 대소문자 무시
      expect(want, contains('Merge pull request #')); // 예비 조회
      expect(want, isNot(contains('--format=%B'))); // 커밋 메시지는 보지 않음
      // 수동 실행 옵션 그대로
      for (final k in [
        'release:\n        description',
        'tag:\n        description',
        'bump_patch:'
      ]) {
        expect(wf, contains(k));
      }
      expect(
          wf,
          contains(
              "(github.event_name == 'workflow_dispatch' && inputs.bump_patch)"));
      expect(wf, contains('python3 tool/auto_release.py next'));
      expect(wf, contains('git push --atomic origin HEAD:refs/heads/main'));
      expect(wf, contains("tags: ['v*']"));
      expect(wf,
          contains('permissions:\n  contents: write\n  pull-requests: read'));
    });

    test('버전 상승도 릴리스 트리거, [no-release] · [skip release] 는 예외', () {
      final want = step('병합 PR 제목 [release] 확인');
      // pubspec 버전 vs 최신 정식 태그 (RC · 베타 태그 제외)
      expect(want, contains("grep -m1 '^version:' pubspec.yaml"));
      expect(want, contains(r"grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$'"));
      expect(want, contains('sort -V'));
      expect(want, contains(r'elif [ "$bumped" = true ]; then'));
      // 예외 키워드가 [release] · 버전 상승보다 먼저 (대소문자 무시)
      final skip = want.indexOf(r"grep -qiE '\[(no-release|skip release)\]'");
      expect(skip, greaterThanOrEqualTo(0));
      expect(skip, lessThan(want.indexOf(r"grep -qi '\[release\]'")));
      expect(skip, lessThan(want.indexOf(r'"$bumped" = true')));
      // 최신 태그보다 낮은 버전은 releases/latest 를 되돌리므로 건너뜀
      expect(want, contains(r'[ "$lower" = true ]'));
      expect(want, contains(r'echo "release=$release" >> "$GITHUB_OUTPUT"'));
    });

    test('태그는 pubspec 버전 그대로 vX.Y.Z, 이미 있으면 건너뜀 (실패 아님)', () {
      final t = step('pubspec 버전으로 태그 만들기');
      expect(t, contains("steps.want.outputs.release == 'true'"));
      expect(t, contains(r'tag="v$version"'));
      expect(t, contains("grep -m1 '^version:' pubspec.yaml"));
      expect(t, contains('--check-version'));
      expect(t, contains('git ls-remote --exit-code --tags origin'));
      expect(t, contains('exit 0')); // 이미 있으면 성공으로 건너뜀
      expect(t, isNot(contains('auto_release.py'))); // 버전을 올리지 않음
      expect(t, contains(r'git push origin "refs/tags/$tag"'));
    });

    test('무한 루프 없음: GITHUB_TOKEN 푸시 + 같은 실행 안에서 새 태그 빌드', () {
      // PAT 를 쓰지 않음 (GITHUB_TOKEN 푸시는 워크플로를 다시 부르지 않음)
      expect(wf, isNot(contains('secrets.RELEASE_PAT')));
      expect(wf, isNot(contains('persist-credentials: false')));
      expect(wf, contains('needs: auto-tag'));
      expect(wf, contains(r'ref: ${{ needs.auto-tag.outputs.tag }}'));
      expect(wf, contains("needs.auto-tag.outputs.tag != ''"));
      expect(wf, contains('GL_AUTO_TAG'));
      // [release] 가 없어도 main 푸시는 빌드 · 검증 (auto-tag 실패 때만 멈춤)
      expect(wf, contains("always() && needs.auto-tag.result != 'failure'"));
      // 동시에 병합돼도 한 번에 하나씩
      expect(wf, contains('group: auto-release-tag'));
    });
  });
}
