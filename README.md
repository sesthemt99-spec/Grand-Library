# 툰허브 (ToonHub)

네이버웹툰 · 카카오웹툰 · 레진코믹스 · MANGA MILLION 등 정식 웹툰/만화 서비스를
**하나의 앱**에서 보는 뷰어입니다. Flutter 하나의 코드로 **안드로이드 폰·태블릿, 아이폰·아이패드, Windows, macOS**에서 돌아갑니다.

## 기능
- 서비스 8곳 기본 탑재: 네이버웹툰, 카카오웹툰, 레진코믹스, MANGA MILLION, 카카오페이지, 네이버 시리즈, 리디, MANGA Plus
- **서비스 직접 추가** (+ 버튼) / 길게 눌러 삭제
- **이어보기**: 서비스마다 마지막으로 본 페이지 기억
- **책갈피** (☆), **최근 기록** (최대 300개)
- **로그인 유지**: 각 서비스에 한 번 로그인하면 쿠키가 기기에 저장돼 유료 회차·구매 작품도 그대로 이용
- **PC 버전 보기**: 태블릿은 기본으로 PC 화면, 메뉴(⋮)에서 서비스별로 PC/모바일 전환 (설정 기억)
- **전체화면 모드** (메뉴 또는 PC에서 F11, Esc로 해제)
- 화면 크기에 맞춘 레이아웃: 폰은 하단 탭, 태블릿·PC는 왼쪽 레일 + 넓은 그리드
- 라이트/다크/시스템 테마
- PC 단축키: F5 새로고침, Alt+←/→ 뒤로/앞으로
- `kakaotalk://` 같은 앱 링크는 해당 앱으로 넘겨줌 (로그인 시 필요)

## 빌드 방법

1. [Flutter SDK](https://docs.flutter.dev/get-started/install) 설치 (3.24 이상)
2. 이 폴더에서 플랫폼 폴더 생성 (기존 lib/ 파일은 덮어쓰지 않음):
   ```bash
   flutter create --org com.toonhub --platforms=android,ios,windows,macos .
   flutter pub get
   ```
3. 플랫폼별 설정 (한 번만)

   **Android** — `android/app/src/main/AndroidManifest.xml`의 `<manifest>` 바로 아래에 추가:
   ```xml
   <uses-permission android:name="android.permission.INTERNET"/>
   ```
   같은 파일의 `<application` 태그에 `android:label="툰허브"`와 `android:usesCleartextTraffic="true"`를 넣어 주세요.

   그리고 `flutter pub get` 뒤에, 웹뷰 플러그인 설정 한 줄을 최신 안드로이드 빌드 도구에 맞게 고쳐야 해요.
   `~/.pub-cache/hosted/pub.dev/flutter_inappwebview_android-*/android/build.gradle`에서
   `proguard-android.txt`를 `proguard-android-optimize.txt`로 바꾸세요.
   (GitHub 자동 빌드 `.github/workflows/build-apk.yml`은 이 과정을 모두 자동으로 해요.)

   **macOS** — `macos/Runner/DebugProfile.entitlements`와 `Release.entitlements`에 추가:
   ```xml
   <key>com.apple.security.network.client</key>
   <true/>
   ```

   **Windows** — Windows 10/11에 기본 탑재된 WebView2를 사용합니다. 빌드할 때 NuGet이 필요할 수 있어요.

   **iOS** — 추가 설정 없음. (`ios/Podfile`의 platform이 12.0 이상인지 확인)

4. 실행 / 빌드
   ```bash
   flutter run                 # 연결된 기기에서 실행
   flutter build apk --release # 안드로이드 설치 파일 (build/app/outputs/flutter-apk/)
   flutter build windows       # Windows 실행 파일
   flutter build macos         # macOS 앱 (Mac 필요)
   flutter build ipa           # iOS (Mac + 개발자 계정 필요)
   ```

## 구조
```
lib/
  main.dart                 앱 시작, 테마
  models.dart               서비스 목록(기본 서비스는 여기서 수정), 기록 모델
  store.dart                책갈피·기록·이어보기 저장 (shared_preferences)
  screens/home_screen.dart  서비스 그리드 · 책갈피 · 최근 기록
  screens/viewer_screen.dart 웹뷰 뷰어 (로그인 유지, 전체화면, 앱 링크 처리)
```

## 참고
- 각 서비스의 공식 웹사이트를 그대로 띄우는 방식이라 유료 회차 결제·쿠키·이용권 등은 각 서비스 정책을 따릅니다.
- 리눅스 데스크톱은 웹뷰 플러그인이 지원하지 않아 제외했습니다.
