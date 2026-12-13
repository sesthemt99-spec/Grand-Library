# 툰허브 (ToonHub)

네이버웹툰 · 카카오웹툰 · 레진코믹스 · MANGA MILLION 등 정식 웹툰/만화 서비스를
**하나의 앱**에서 보는 뷰어입니다. Flutter 하나의 코드로 **안드로이드 폰·태블릿, 아이폰·아이패드, Windows, macOS**에서 돌아갑니다.

[![Build APK](https://github.com/sesthemt99-spec/claude.ai/actions/workflows/build-apk.yml/badge.svg)](https://github.com/sesthemt99-spec/claude.ai/actions/workflows/build-apk.yml)

## 📲 APK 받기 (안드로이드)

이 저장소에 코드가 올라올 때마다 GitHub가 APK를 자동으로 만들어요.

1. 위 **Build APK** 배지를 누르거나 저장소의 **Actions** 탭으로 들어가요.
2. 목록 맨 위에 초록색 ✓ 표시가 있는 빌드를 눌러요.
3. 페이지 아래쪽 **Artifacts**에서 **toonhub-apk**를 눌러 받아요. GitHub에 로그인해야 받을 수 있어요.
4. 받은 zip 파일을 풀면 `app-release.apk`가 나와요.

> 빌드 결과물은 GitHub에 90일 동안 보관돼요. 기간이 지나서 목록에 없으면 Actions 탭 > **Build APK** > **Run workflow**를 눌러 새로 만들면 돼요.

## 📥 태블릿·폰에 설치하기

1. `app-release.apk`를 태블릿이나 폰으로 옮겨요. 기기에서 직접 받아도 되고, 카카오톡 나에게 보내기나 클라우드, USB로 옮겨도 돼요.
2. 내 파일(파일 관리자) 앱에서 APK를 눌러요.
3. **"출처를 알 수 없는 앱"** 경고가 뜨면 **설정**을 누르고, 파일을 연 앱(내 파일, Chrome 등)의 **이 출처 허용**을 켜요.
4. 뒤로 돌아와서 **설치**를 눌러요.

- **업데이트:** 새 APK를 똑같이 설치하면 기존 앱 위에 덮어써지고, 로그인 정보와 기록은 그대로 남아요.
- **Play 프로텍트 경고:** "알 수 없는 앱" 경고가 나오면 **세부정보 > 무시하고 설치**를 누르면 돼요. 직접 빌드한 앱이라 Play 스토어에 등록되어 있지 않아서 뜨는 경고예요.
- **"앱이 설치되지 않았습니다"라고 나올 때:** 다른 곳에서 빌드한 APK와 서명이 달라서 생기는 문제예요. 기존 앱을 지운 뒤 다시 설치하면 돼요. 이때 로그인 정보와 기록은 초기화돼요.
- 안드로이드 **7.0 이상**에서 돌아가요.

## 사용 팁
- **이어보기:** 서비스 카드의 ▶ 이어보기를 누르면 마지막으로 본 페이지가 열려요.
- **PC 버전 보기:** 태블릿은 기본으로 PC 화면이에요. 오른쪽 위 ⋮ 메뉴에서 서비스별로 PC와 모바일 화면을 바꿀 수 있어요.
- **전체화면:** ⋮ 메뉴 > 전체화면으로 보기를 누르면 돼요. 오른쪽 아래 버튼이나 뒤로가기로 해제해요.
- **책갈피:** 보는 중에 ☆를 누르면 책갈피 탭에 저장돼요.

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

## 읽기 보조 기능 (v1.3)
- **서재** (하단 탭 "서재"): 기기에 있는 이미지 폴더 · ZIP · CBZ를 등록해 표지 목록으로 관리
  - 책 카드의 🏷 버튼: 제목 · 태그 바로 편집 (추천 태그 칩을 누르면 바로 붙고, x로 빼기)
  - 길게 눌러 **여러 권 선택** → 태그 한 번에 붙이기/빼기, 즐겨찾기, 서재에서 빼기
  - 검색: 제목, `tag:액션`, `-tag:완결`(제외). 추천 태그 칩을 누르면 **바로 검색창에 들어가요** (길게 누르면 빼고 검색)
  - 검색 중인 태그는 칩으로 보이고 x로 뺄 수 있어요
  - 목록 위 한 줄에 **권 수 · 즐겨찾기 · 정렬(최근/추가/제목) · 보기(기본/간략) · 태그 관리**
  - 태그 관리: 즐겨찾는 태그, 이름 바꾸기(같은 이름이면 합치기), 모든 책에서 지우기
  - 스와이프: 오른쪽 = 즐겨찾기, 왼쪽 = 서재에서 빼기(되돌리기 가능, 파일은 그대로)
  - 설정 > 데이터: 서재 백업 내보내기/가져오기 (JSON)
- **이미지 뷰어**: 아래쪽 상태 칩으로 쪽 · 확대 배율(−/+, 누르면 원래대로) · 자동 스크롤(속도 −/+) · 화면 켜짐 유지를 한눈에 보고 바로 바꿀 수 있어요. 화면을 숨겨도 작은 표시가 남아요. PC 단축키 +/−/0, A.
  - 페이지 모드(왼→오 / 오→왼) · 세로 스크롤(웹툰) 모드
  - 핀치 줌, 더블탭 확대, 화면 양옆 탭으로 넘기기, 쪽 슬라이더, 이어보기
  - PC 키보드: ←/→, Space, PageUp/PageDown, Home/End
- **자동 넘기기** (이미지 뷰어): 앞장(다음 쪽) / 뒷장(이전 쪽) 방향, 간격 2~60초 프리셋, 끝에 닿으면 멈춤 또는 반복. 상태 칩에서 시작·정지, 방향(⏩/⏪), 간격(−/+ 또는 눌러서 고르기), 반복을 바로 바꾸고, 화면을 숨겨도 카운트다운 고리와 멈춤 버튼이 보여요. 확대해서 보는 동안은 기다려요. PC 단축키 T(시작/정지), R(방향).
- **뒤로가기**: 웹 뷰어에서 뒤로가기를 누르면 사이트 안 페이지를 되감지 않고 바로 이전 화면(서비스 목록·책갈피·기록)으로 돌아가요. 사이트 안 뒤로는 위쪽 ← 버튼. 예전 방식은 설정 > 웹 뷰어에서 바꿀 수 있어요.
- **웹 뷰어 보조** (⋮ 메뉴): 자동 스크롤(켜져 있는 동안 아래에 속도 −/+ · 멈춤 표시), 어둡게 필터, 블루라이트 줄이기, 화면 켜짐 유지(체크 표시)
- **설정 화면** (오른쪽 위 ⚙): 테마, 필터, 자동 스크롤 속도, 뷰어 기본값, 앱 잠금(PIN)
- **앱 잠금**: PIN 4자리. 앱을 열 때와 30초 이상 나갔다 돌아올 때 물어요. PIN 원문은 저장하지 않아요.

> 안드로이드에서 **폴더 열기**는 사진 접근 권한이 필요할 수 있어요. ZIP·CBZ 파일 열기는 권한 없이 동작해요.

## 빌드 방법

1. [Flutter SDK](https://docs.flutter.dev/get-started/install) 설치 (3.47 이상)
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
