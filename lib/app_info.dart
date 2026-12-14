/// 앱 이름 · 버전 (사용자에게 보이는 이름). pubspec.yaml의 version과 같게 유지해요
/// (test/app_info_test.dart가 확인). 패키지 ID · 저장 키는 예전 그대로(toonhub)예요.
library;

const String appName = 'Grand Library';
const String appNameKo = '대도서관';
const String appFullName = '$appNameKo · $appName';

const String appVersion = '1.12.1';
const int appBuild = 25;
String get appVersionLabel => '$appVersion ($appBuild)';
