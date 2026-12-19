#!/usr/bin/env python3
"""서재 '이미지 폴더 열기'에 필요한 사진 읽기 권한을 AndroidManifest 에 넣어요.

CI가 매번 flutter create 로 만드는 android/ 폴더에 적용 (여러 번 실행해도 한 번만).

- Android 13+ (API 33~): READ_MEDIA_IMAGES  → 앱 정보 > 권한 '사진 및 동영상'
- Android 14+ (API 34~): READ_MEDIA_VISUAL_USER_SELECTED → '선택한 사진만' 허용을 구분
- Android 12 이하 (~API 32): READ_EXTERNAL_STORAGE (maxSdkVersion 32) → '파일 및 미디어' / '저장공간'
- Android 10 (API 29): requestLegacyExternalStorage="true" → 폴더 경로로 그림 읽기

모든 파일 접근(MANAGE_EXTERNAL_STORAGE)은 넣지 않아요 — 그림 읽기에는 필요 없어요.

사용:
  android_media_permission.py <android 폴더>          매니페스트에 적용
  android_media_permission.py verify <aapt2 dump>      빌드된 APK 매니페스트 확인
"""
import pathlib
import sys

MARK = "Grand Library media read"

PERMS = [
    ("android.permission.READ_EXTERNAL_STORAGE", ' android:maxSdkVersion="32"'),
    ("android.permission.READ_MEDIA_IMAGES", ""),
    ("android.permission.READ_MEDIA_VISUAL_USER_SELECTED", ""),
]

MANIFEST_OPEN = '<manifest xmlns:android="http://schemas.android.com/apk/res/android">'


def patch_manifest(text: str) -> str:
    lines = []
    for name, extra in PERMS:
        if f'"{name}"' not in text:
            lines.append(f'    <uses-permission android:name="{name}"{extra}/>')
    if lines:
        if MANIFEST_OPEN not in text:
            sys.exit("AndroidManifest.xml 의 <manifest> 시작 태그를 찾지 못했어요")
        block = f"\n    <!-- {MARK}: 서재 이미지 폴더 열기 -->\n" + "\n".join(lines)
        text = text.replace(MANIFEST_OPEN, MANIFEST_OPEN + block, 1)
    if "android:requestLegacyExternalStorage" not in text:
        if "<application" not in text:
            sys.exit("AndroidManifest.xml 의 <application> 을 찾지 못했어요")
        text = text.replace(
            "<application", '<application\n        android:requestLegacyExternalStorage="true"', 1)
    return text


def check_dump(dump: str) -> list[str]:
    errs = []
    for name, _ in PERMS:
        if name not in dump:
            errs.append(f"{name} 권한이 없어요")
    if "MANAGE_EXTERNAL_STORAGE" in dump:
        errs.append("MANAGE_EXTERNAL_STORAGE 는 넣지 않아요")
    return errs


def main(argv):
    if len(argv) == 3 and argv[1] == "verify":
        errs = check_dump(pathlib.Path(argv[2]).read_text(encoding="utf-8", errors="replace"))
        for e in errs:
            print(f"::error::{e}")
        if errs:
            return 1
        print("사진 읽기 권한 OK")
        return 0
    if len(argv) != 2:
        print(__doc__)
        return 2
    m = pathlib.Path(argv[1]) / "app/src/main/AndroidManifest.xml"
    before = m.read_text(encoding="utf-8")
    after = patch_manifest(before)
    if after != before:
        m.write_text(after, encoding="utf-8")
    missing = [n for n, _ in PERMS if f'"{n}"' not in after]
    if missing:
        sys.exit(f"권한을 넣지 못했어요: {missing}")
    print("사진 읽기 권한을 매니페스트에 넣었어요" if after != before else "이미 들어 있어요")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
