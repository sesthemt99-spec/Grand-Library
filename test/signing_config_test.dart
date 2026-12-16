import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 덮어쓰기 업그레이드용 고정 서명 설정 점검 (키 · 비밀번호는 저장소에 없어야 해요)
void main() {
  final wf = File('.github/workflows/build-apk.yml').readAsStringSync();

  test('워크플로: GitHub Secrets의 고정 키스토어로 서명하고 지문을 확인', () {
    for (final name in [
      'secrets.ANDROID_KEYSTORE_BASE64',
      'secrets.ANDROID_KEYSTORE_PASSWORD',
      'secrets.ANDROID_KEY_ALIAS',
      'secrets.ANDROID_KEY_PASSWORD',
    ]) {
      expect(wf, contains(name));
    }
    expect(wf, contains('python3 tool/android_signing.py android'));
    expect(wf, contains('apksigner'));
    expect(wf, contains('vars.ANDROID_CERT_SHA256'));
    // 키 파일은 실행 임시 폴더에만, 끝나면 지움
    expect(wf, contains(r'$RUNNER_TEMP/grand-library-release.jks'));
    expect(wf, contains('rm -f android/key.properties'));
    // 패키지 ID · 이름은 그대로
    expect(wf, contains('--org com.toonhub'));
    expect(wf, contains('android:label="Grand Library"'));
  });

  test('키스토어 · key.properties 는 커밋되지 않음', () {
    final ignore = File('.gitignore').readAsStringSync();
    for (final p in ['*.jks', '*.keystore', 'key.properties']) {
      expect(ignore, contains(p));
    }
    final tracked = Process.runSync('git', ['ls-files']).stdout as String;
    for (final f in tracked.split('\n')) {
      expect(
          f.endsWith('.jks') ||
              f.endsWith('.keystore') ||
              f.endsWith('key.properties'),
          isFalse,
          reason: f);
    }
  });

  test('gradle 패치: release는 key.properties 키, 없으면 debug · 두 번 실행해도 한 번만', () {
    final dir = Directory.systemTemp.createTempSync('gl-sign');
    addTearDown(() => dir.deleteSync(recursive: true));
    Directory('${dir.path}/app').createSync();
    final f = File('${dir.path}/app/build.gradle.kts')..writeAsStringSync('''
android {
    namespace = "com.toonhub.toonhub"
    defaultConfig {
        applicationId = "com.toonhub.toonhub"
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}
''');
    for (var i = 0; i < 2; i++) {
      final r =
          Process.runSync('python3', ['tool/android_signing.py', dir.path]);
      expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
    }
    final out = f.readAsStringSync();
    expect('Grand Library release signing'.allMatches(out).length, 1);
    expect(out, contains('rootProject.file("key.properties")'));
    expect(out, startsWith('import java.io.FileInputStream'));
    expect(
        out,
        contains('signingConfig = signingConfigs.findByName("release") '
            '?: signingConfigs.getByName("debug")'));
    expect(out, contains('applicationId = "com.toonhub.toonhub"'));
    expect(
        out.indexOf('signingConfigs {'), lessThan(out.indexOf('buildTypes')));
  });
}
