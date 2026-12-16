#!/usr/bin/env python3
"""Grand Library: release 빌드를 고정 키스토어로 서명하도록 android/app/build.gradle(.kts)를 고쳐요.

- flutter create 로 매번 새로 만드는 android/ 폴더에 적용 (CI의 'Create Android platform folder' 다음)
- android/key.properties 가 있으면 그 키(storeFile · storePassword · keyAlias · keyPassword)로 서명
  → 빌드마다 서명이 같아서 기존 설치본 위에 덮어쓰기(업그레이드) 설치가 돼요.
- 없으면 예전처럼 debug 키로 서명 (CI에선 실행마다 새로 만들어져 덮어쓰기가 안 돼요)
- 키 · 비밀번호는 이 파일이나 저장소에 넣지 않아요 (GitHub Secrets → 실행 중에만 key.properties)
- 여러 번 실행해도 한 번만 적용돼요.
"""
import pathlib
import re
import sys

MARK = "Grand Library release signing"

KTS = """    // {mark}: android/key.properties 가 있으면 고정 키로 서명 (덮어쓰기 업그레이드)
    val glKeyProps = java.util.Properties().apply {{
        val f = rootProject.file("key.properties")
        if (f.exists()) f.inputStream().use {{ load(it) }}
    }}
    signingConfigs {{
        if (glKeyProps.getProperty("storeFile") != null) {{
            create("release") {{
                storeFile = file(glKeyProps.getProperty("storeFile"))
                storePassword = glKeyProps.getProperty("storePassword")
                keyAlias = glKeyProps.getProperty("keyAlias")
                keyPassword = glKeyProps.getProperty("keyPassword")
            }}
        }}
    }}

""".format(mark=MARK)

GROOVY = """    // {mark}: android/key.properties 가 있으면 고정 키로 서명 (덮어쓰기 업그레이드)
    def glKeyProps = new Properties()
    def glKeyFile = rootProject.file('key.properties')
    if (glKeyFile.exists()) {{ glKeyFile.withInputStream {{ glKeyProps.load(it) }} }}
    signingConfigs {{
        if (glKeyProps['storeFile'] != null) {{
            release {{
                storeFile file(glKeyProps['storeFile'])
                storePassword glKeyProps['storePassword']
                keyAlias glKeyProps['keyAlias']
                keyPassword glKeyProps['keyPassword']
            }}
        }}
    }}

""".format(mark=MARK)


def patch(text: str, kts: bool) -> str:
    if MARK in text:
        return text
    m = re.search(r"^(\s*)buildTypes\s*\{", text, re.M)
    if not m:
        raise SystemExit("buildTypes 블록을 찾지 못했어요")
    text = text[: m.start()] + (KTS if kts else GROOVY) + text[m.start():]
    if kts:
        new, n = re.subn(
            r'signingConfig\s*=\s*signingConfigs\.getByName\("debug"\)',
            'signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")',
            text,
        )
    else:
        new, n = re.subn(
            r"signingConfig\s+signingConfigs\.debug",
            "signingConfig signingConfigs.findByName('release') ?: signingConfigs.debug",
            text,
        )
    if n == 0:
        raise SystemExit("release 의 signingConfig 줄을 찾지 못했어요")
    return new


def main() -> None:
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "android")
    for name, kts in (("build.gradle.kts", True), ("build.gradle", False)):
        f = root / "app" / name
        if f.exists():
            f.write_text(patch(f.read_text(encoding="utf-8"), kts), encoding="utf-8")
            print(f"patched {f}")
            return
    raise SystemExit(f"{root}/app/build.gradle(.kts) 가 없어요")


if __name__ == "__main__":
    main()
