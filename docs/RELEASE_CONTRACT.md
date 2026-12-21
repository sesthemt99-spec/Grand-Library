# 릴리스 · 자가 업데이트 공통 규약 (초안 v0.2)

## 적용 대상 · 제외

| 저장소 | 적용 | 비고 |
|---|---|---|
| `sesthemt99-spec/Grand-Library` | **공통 규약 적용** | 기준 구현 (PR #30 v1.19.1 → 현재 v1.23.4) |
| `sesthemt99-spec/keymaping` | **공통 규약 적용** | 기준 PR #23, 릴리스 워크플로는 이번 정렬 PR에서 확인 |
| `sesthemt99-spec/watch-m100-reader` | **제외 — 별도 트랙(독립 관리)** | 아래 참고 |

- **제외 사유 (`watch-m100-reader`):** 워치 전용 자동 업데이트 호환성 때문에 공통 규약을 따르지 않고 독립적으로 관리해요.
  - 태그 `v1.1.<코드>-vc<코드>` 형식과 `latest` 릴리스를 그대로 유지해요.
  - 이 태그는 1장의 정식/프리릴리스 판별 규칙과 맞지 않아요. 그래서 이 문서의 MUST · SHOULD는 이 저장소에 적용하지 않고, 현황표 · 체크리스트에서도 뺐어요.
  - 다시 넣으려면 워치 업데이트 호환 방안을 먼저 정하고, 이 문서를 바꾸는 PR에서 적용 대상에 추가해요.
- 상태: **초안**이에요. 마지막 갱신 2026-12-21 (Grand-Library v1.24.0 · keymaping v1.7.18 기준, 버전 상승 트리거 · `[no-release]` 예외 추가).
- `keymaping`의 현재 값은 이 문서를 쓸 때 열어 보지 않았어요(표에 "미확인"으로 적었어요). 적용할 때 '현재 → 목표' 차이를 채워 주세요.
- 규칙의 강도는 **MUST**(반드시), **SHOULD**(권장), **MAY**(선택)로 적어요.

---

## 1. 태그 · 버전

| 항목 | 규약 | 근거 · 비고 |
|---|---|---|
| 정식 태그 | **MUST** `vMAJOR.MINOR.PATCH` (예: `v1.19.1`) | GitHub `releases/latest`의 후보는 정식만 |
| 프리릴리스 태그 | **MUST** `vX.Y.Z-rc.N` 또는 `vX.Y.Z-beta.N` (정규 표기). 예전 표기 `-rcN`(예: `v1.7.18-rc1`)은 **MAY** 허용 | 판별 정규식: `^v(\d+\.\d+\.\d+)(?:-((?:rc\|beta\|alpha\|pre)(?:\.?\d+)?))?$` (대소문자 무시) |
| 그 밖의 태그 | **MUST** 릴리스 단계에서 실패시킴 (`v1.20`, `1.2.3`, `v1.2.3-foo`) | Grand-Library: `release_notes.py --kind` |
| 태그 ↔ 앱 버전 | **MUST** 태그의 `X.Y.Z`가 `pubspec.yaml`의 `version` 이름과 같아야 해요(RC 꼬리표 제외) | 다르면 Release에 올리지 않음 |
| 빌드 번호 (`+N`, versionCode) | **MUST** 릴리스마다 늘어나야 해요 | 덮어쓰기 설치 조건 |
| 자동 릴리스 | **MUST** `main` 병합 시 ① 병합 PR 제목에 `[release]`(대소문자 무시)가 있거나 ② 앱 버전(pubspec · Gradle `versionName`)이 최신 정식 태그(`vX.Y.Z`, 프리릴리스 제외)보다 높으면, 그 버전 그대로 `vX.Y.Z` 태그 · Release. 같은 태그가 있으면 **MUST** 건너뜀(실패 아님) | 수동 `bump_patch`는 패치 +1 (프리릴리스 태그는 계산에서 빼요) |
| 릴리스 예외 | **MUST** PR 제목에 `[no-release]` 또는 `[skip release]`(대소문자 무시)가 있으면 버전이 올라가도 태그 · Release를 건너뜀. 앱 버전이 최신 정식 태그보다 낮으면 `releases/latest`를 되돌리므로 **MUST** 건너뜀 | 그 밖의 병합(문서 · CI, 버전 변동 없음)은 빌드 · 검증만 |
| 수동 실행 | **MUST** `workflow_dispatch`를 유지 | |
| RC 내기 | **SHOULD** 앱 버전을 `X.Y.Z`로 올린 커밋에 `vX.Y.Z-rc.N` 태그를 직접 푸시 | 자동 버전 올림은 정식만 만들어요 |

## 2. Release 자산 · 플래그

| 항목 | 규약 |
|---|---|
| 자산 이름 | **MUST** `<app-slug>-<tag>.apk` (예: `grand-library-v1.19.1.apk`) |
| 체크섬 자산 | **MUST** APK마다 짝 `<apk 이름>.sha256`. 내용은 `sha256sum` 출력 한 줄: `<64자리 소문자 hex>␠␠<apk 이름>\n` |
| 올리기 전 검증 | **MUST** APK 0바이트 아님, `.sha256` 있음 · 비어 있지 않음 · 형식 맞음 · 파일 이름 일치 · 해시 일치. 하나라도 틀리면 업로드하지 않음 |
| 올린 뒤 검증 | **MUST** `gh release view --json tagName,isPrerelease,assets`로 모든 `.apk` 자산에 `.sha256` 자산이 있고 둘 다 0바이트가 아닌지 확인. **SHOULD** 올라간 `.sha256`을 받아 만든 것과 `cmp` |
| 정식 플래그 | **MUST** `gh release create … --latest` (이미 있으면 `edit --prerelease=false --latest`) |
| 프리릴리스 플래그 | **MUST** `--prerelease --latest=false`. 올린 뒤 `releases/latest`가 이 태그가 **아닌지** 확인 |
| debug 키 빌드 | **MUST NOT** Release에 올림 (Artifacts에만, 이름에 `-debugkey`) |
| 서명 지문 | **SHOULD** 빌드 요약에 인증서 SHA-256을 남기고, 저장소 변수 `ANDROID_CERT_SHA256`이 있으면 다를 때 실패 |
| 설치 권한 확인 | **MUST** 빌드된 APK의 `aapt2 dump xmltree`에 `android.permission.REQUEST_INSTALL_PACKAGES`와 `androidx.core.content.FileProvider`(authority `<applicationId>.update_files`)가 있어야 해요 |

## 3. 시크릿 · 권한

| 이름 | 종류 | 용도 |
|---|---|---|
| `ANDROID_KEYSTORE_BASE64` | Secret | 고정 키스토어(base64 한 줄) |
| `ANDROID_KEYSTORE_PASSWORD` | Secret | 키스토어 비밀번호 (ASCII) |
| `ANDROID_KEY_ALIAS` | Secret | 키 별칭 |
| `ANDROID_KEY_PASSWORD` | Secret | 키 비밀번호 (비우면 키스토어 비밀번호와 같다고 봄) |
| `ANDROID_CERT_SHA256` | Variable (선택) | 기대 서명 지문 |
| `GITHUB_TOKEN` | 내장 | `permissions: contents: write` — Release 생성, 자동 태그 푸시 |

- **MUST NOT** PAT를 쓰지 않아요. `GITHUB_TOKEN`으로 푸시한 태그는 워크플로를 다시 실행시키지 않으므로, 자동 태그 뒤 빌드는 **같은 실행 안의 다음 잡**이 이어서 해요. 이것이 무한 루프 방지 장치예요.
- **MUST NOT** 키스토어, `key.properties`, 비밀번호는 커밋하지 않아요(`*.jks`, `*.keystore`, `key.properties`는 `.gitignore`).

## 4. 앱(클라이언트) 계약

### 4.1 상태 · 오류

- **MUST** 단일 상태머신 8단계를 써요: `idle`, `checking`, `available`, `downloading`, `verifying`, `readyToInstall`, `upToDate`, `failed`
  - **MUST** `readyToInstall`로는 `verifying`에서 SHA-256이 맞을 때만 들어가요.
  - **MUST** 상태는 위젯 밖(앱 전체 싱글턴 등)에 두어요. 회전, 폴더블 접기·펴기, 분할·2단 보기 전환에도 유지돼야 해요.
- **MUST** 오류 코드 13종: `network`, `timeout`, `rateLimited`, `httpError`, `invalidResponse`, `noApkAsset`, `checksumMismatch`, `sizeMismatch`, `storage`, `cancelled`, `installPermissionDenied`, `installFailed`, `unsupportedPlatform`
- **SHOULD** 설치 권한 거부는 `readyToInstall`을 유지하고 오류만 기록해요(확인된 파일 보존). 권한을 허용하고 돌아오면 다시 설치 화면을 열어요.

### 4.2 무결성

- **MUST** `.sha256` 자산이 없거나(`expected == null`), 형식이 틀리거나, 계산값과 다르면 받은 파일(`.part`, `.apk`)을 즉시 지우고 `checksumMismatch`로 끝내요.
- **MUST NOT** 체크섬이 실패했을 때 브라우저 받기 등 다른 설치 경로를 권하지 않아요.
- **MUST** 정식 판정은 `releases/latest`로 하되, 응답의 `prerelease == true`나 태그의 `-…` 꼬리표가 있으면 무시해요(이중 방어).

### 4.3 다운로드 · 캐시

| 상황 | `.part` 처리 |
|---|---|
| 연결 끊김 · 시간 초과 | **보존** → 다음에 `Range: bytes=N-` 로 이어받기 |
| 206 Partial Content | 이어 붙이기 |
| 200 (서버가 Range 무시) | 비우고 처음부터 |
| 416 Range Not Satisfiable | 폐기하고 **한 번만** 처음부터 |
| 기대 크기보다 큼 · 받은 뒤 크기 불일치 | 폐기 (`sizeMismatch`) |
| 사용자 취소 | 폐기 (`cancelled`) |
| 해시 불일치 · 확인값 없음 | 폐기 (`checksumMismatch`) |

**전역 정리 (sweep):**
- **MUST** 앱 시작 시, **SHOULD** 앱으로 돌아올 때 해요. 범위는 앱 캐시 루트와 `updates/`예요.
- 지우는 것:
  - 고아 `.part`: 24시간 넘게 손대지 않은 것
  - 만료 APK: 설치된 버전 이하이거나 6시간 넘은 것
  - 짝 잃은 `.sha256`
- **MUST** 받는 중이거나 설치 화면에 넘긴 파일은 보호(hold)해서 지우지 않아요.

### 4.4 GitHub API · 쿨다운

| 항목 | 규약 |
|---|---|
| 캐시 | **MUST** `ETag` 저장 → 다음 요청에 `If-None-Match`. 304면 저장한 본문 사용. 캐시 본문을 읽지 못하면 버림 |
| 호출 제한 판정 | 429, 또는 403 + (`X-RateLimit-Remaining: 0` 또는 `Retry-After` 또는 본문에 "rate limit") |
| 쿨다운 끝 | **MUST** `Retry-After`(초 또는 HTTP 날짜) → `X-RateLimit-Reset`(epoch 초) → 기본 15분. 최대 6시간 |
| 쿨다운 중 | **MUST** 수동 확인이어도 네트워크를 쓰지 않고 `rateLimited`(남은 시간)를 돌려줘요 |
| 자동 확인 간격 | **SHOULD** 3시간. 자동 확인 실패는 조용히, 수동 확인만 안내 |
| 저장 네임스페이스 | **MUST** `<app_snake>_updater:` 접두어 — `grand_library_updater:`, `keymaping_updater:` |
| 키 | `etag`, `latest_body`, `last_check_ms`, `cooldown_until_ms`, `cooldown_reason`, `skip_version` |

### 4.5 설치 경로 (Android)

- **MUST** `REQUEST_INSTALL_PACKAGES` 권한을 두어요.
- **MUST** FileProvider authority는 `${applicationId}.update_files`이고, 코드에서는 `"$packageName.update_files"`로 같은 꼬리를 써요.
- **MUST** 공유 경로는 `cache/updates/`만 열어요.
- **SHOULD** 설치는 `ACTION_VIEW` + `application/vnd.android.package-archive` + `FLAG_GRANT_READ_URI_PERMISSION`으로 해요.

---

## 5. 저장소별 현황 (적용 대상 2개)

| 항목 | Grand-Library | keymaping (PR #23) |
|---|---|---|
| 패키지 ID | `com.toonhub.toonhub` | `com.personal.padmapper` |
| app-slug | `grand-library` | `padmapper` (자산 `padmapper-vX.Y.Z.apk`) |
| 최신 정식 태그 | `v1.23.4` (Release · APK · `.sha256` 자동 발행 확인, PR #47) | `v1.7.18` |
| RC 태그 | 규칙만 있음 (발행한 RC 없음) | `v1.7.18-rc1` (예전 표기) |
| 버전 기준 | `pubspec.yaml` `version` | `app/build.gradle.kts` `versionName` |
| 자동 릴리스 | `main` 병합 PR 제목 `[release]` 또는 pubspec 버전 상승 → 그 버전 그대로 태그 · Release, `[no-release]`/`[skip release]` 예외, 같은 태그면 건너뜀 | PR closed(merged) + 제목 `[release]` 또는 `versionName` 상승 → 태그 · Release, 같은 예외 · 건너뜀 |
| Release 본문 | 패치노트 + `CHANGELOG.md` 같은 버전 절 + 커밋 목록 + 서명 지문 (PR #45) | `CHANGELOG.md` `## X.Y.Z` 절 + 서명 지문 |
| 워크플로 권한 | `contents: write`, `pull-requests: read` | `contents: write`, `pull-requests: read` |
| `.sha256` 짝 · 전후 검증 | 있음 | 미확인 |
| RC → 프리릴리스 · latest 제외 | 있음 | 미확인 |
| 8단계 · 13종 | 있음 | 미확인 |
| 네임스페이스 | `grand_library_updater:` | `keymaping_updater:`(목표) |
| ETag · 쿨다운 | 있음 | 미확인 |
| Range · 416 · 스윕 | 있음 | 미확인 |
| FileProvider `.update_files` | 있음 (aapt2 확인) | 미확인 |
| 서명 Secrets 이름 | 3장의 4개 | `SIGNING_KEY_STORE_BASE64`, `SIGNING_STORE_PASSWORD`, `SIGNING_KEY_ALIAS`, `SIGNING_KEY_PASSWORD` (이름 유지, 없으면 릴리스 실패) |

## 6. 남은 체크리스트

**Grand-Library**
- [ ] 첫 RC(`vX.Y.Z-rc.N`)를 발행해서 프리릴리스 플래그와 `releases/latest` 제외를 실제로 확인
- [ ] 저장소 변수 `ANDROID_CERT_SHA256` 등록 여부 확인 (등록하면 서명 지문이 다를 때 빌드가 실패해요)
- [ ] 태그 보호 규칙을 켠다면 `github-actions[bot]`의 태그 푸시 허용 확인

**keymaping**
- [ ] 5장의 "미확인" 칸을 채우기 ('현재 → 목표' 차이)
- [ ] RC 태그를 정규 표기 `vX.Y.Z-rc.N`으로 바꾸기 (예전 `-rcN`은 판별만 허용)
- [ ] APK마다 `.sha256` 짝 + 올리기 전후 검증
- [ ] 8단계 상태머신 · 13종 오류 코드 · `keymaping_updater:` 네임스페이스(예전 키 이전 포함)
- [ ] ETag · 쿨다운, `.part` 이어받기 · 전역 정리, FileProvider `.update_files`
- [x] `[release]` · 버전 상승 자동 릴리스, `[no-release]` 예외와 `permissions: contents: write`, `pull-requests: read` (keymaping 릴리스 정렬 PR)

**추후 `release-kit` 이관** (두 저장소가 같은 도구를 쓰도록)
- [ ] 릴리스 도구: 태그 판별 · 버전 확인 · Release 본문(`release_notes.py`), 자산 검증(`verify_release_assets.py`), 수동 `bump_patch`(`auto_release.py`)
- [ ] 워크플로 단계: 병합 PR 제목 `[release]` 판별 · 태그 생성(중복 건너뜀), Release 발행 · 올린 뒤 검증
- [ ] 서명 · 매니페스트 확인: 키스토어 Secrets 처리, 인증서 지문 비교, aapt2로 설치 권한 · FileProvider 확인
- [ ] 이관한 뒤 각 저장소는 `release-kit` 버전을 고정해서 쓰고, 규약이 바뀌면 이 문서와 `release-kit`을 함께 고쳐요

## 7. 바꿀 때

- 이 문서를 바꾸는 PR은 적용 대상 두 저장소(Grand-Library · keymaping)에 영향을 주므로, 변경 항목과 저장소별 적용 계획을 함께 적어요. `watch-m100-reader`는 별도 트랙이라 영향 범위에 넣지 않아요.
- 규칙을 깨는 변경(예: 네임스페이스 이름 변경)은 **MUST** 예전 키를 옮기는 코드와 함께 내요(Grand-Library의 `update.*` → `grand_library_updater:` 참고).
