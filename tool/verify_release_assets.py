#!/usr/bin/env python3
"""릴리스 자산 무결성 확인 (CI 가드).

  verify_release_assets.py local <폴더>
      폴더의 모든 .apk 에 대해: 0바이트가 아닌지, 짝 `<apk>.sha256` 이 있고 비어 있지 않은지,
      `sha256sum` 형식(64자리 16진수 + 파일 이름)인지, 실제 해시와 같은지.
  verify_release_assets.py remote <release.json> --tag vX.Y.Z --kind stable|prerelease [--latest vA.B.C]
      `gh release view --json tagName,isPrerelease,assets` 결과로: 모든 .apk 자산에 .sha256 자산이
      있고 둘 다 0바이트가 아닌지, 프리릴리스 표시가 태그 종류와 맞는지, 정식이면 releases/latest 가
      이 태그인지 · RC 면 releases/latest 가 이 태그가 아닌지.
  verify_release_assets.py manifest <aapt2 xmltree 출력> --package com.toonhub.toonhub
      빌드된 APK 매니페스트에 REQUEST_INSTALL_PACKAGES 와 `<package>.update_files` FileProvider 가 있는지.
문제가 있으면 모두 적고 1로 끝나요.
"""
import argparse
import hashlib
import json
import pathlib
import re
import sys

HEX = re.compile(r"^[0-9a-f]{64}$")


def check_local(folder: pathlib.Path) -> list[str]:
    errs = []
    apks = sorted(folder.glob("*.apk"))
    if not apks:
        return [f"{folder} 에 .apk 가 없어요"]
    for apk in apks:
        size = apk.stat().st_size
        if size == 0:
            errs.append(f"{apk.name}: 0바이트")
            continue
        sha = apk.with_name(apk.name + ".sha256")
        if not sha.exists():
            errs.append(f"{apk.name}: {sha.name} 이 없어요")
            continue
        text = sha.read_text(encoding="utf-8").strip()
        if not text:
            errs.append(f"{sha.name}: 비어 있어요")
            continue
        parts = text.split()
        if len(parts) < 2 or not HEX.match(parts[0].lower()):
            errs.append(f"{sha.name}: sha256sum 형식이 아니에요")
            continue
        if parts[-1].lstrip("*") != apk.name:
            errs.append(f"{sha.name}: 파일 이름이 {apk.name} 이 아니에요 ({parts[-1]})")
        actual = hashlib.sha256(apk.read_bytes()).hexdigest()
        if actual != parts[0].lower():
            errs.append(f"{apk.name}: 해시가 달라요 ({actual} ≠ {parts[0]})")
    for sha in folder.glob("*.apk.sha256"):
        if not sha.with_name(sha.name[: -len(".sha256")]).exists():
            errs.append(f"{sha.name}: 짝 APK 가 없어요")
    return errs


def check_remote(data: dict, tag: str, kind: str, latest: str | None) -> list[str]:
    errs = []
    if data.get("tagName") != tag:
        errs.append(f"Release 태그가 {data.get('tagName')} (기대 {tag})")
    pre = bool(data.get("isPrerelease"))
    if kind == "prerelease" and not pre:
        errs.append("RC 태그인데 프리릴리스로 표시되지 않았어요")
    if kind == "stable" and pre:
        errs.append("정식 태그인데 프리릴리스로 표시됐어요")
    assets = {a["name"]: a for a in data.get("assets", [])}
    apks = [n for n in assets if n.lower().endswith(".apk")]
    if not apks:
        errs.append("APK 자산이 없어요")
    for n in apks:
        if int(assets[n].get("size", 0)) <= 0:
            errs.append(f"{n}: 0바이트 자산")
        s = assets.get(n + ".sha256")
        if s is None:
            errs.append(f"{n}: {n}.sha256 자산이 없어요")
        elif int(s.get("size", 0)) <= 0:
            errs.append(f"{n}.sha256: 0바이트 자산")
    if latest is not None:
        if kind == "stable" and latest != tag:
            errs.append(f"releases/latest 가 {latest} 예요 (정식 {tag} 이어야)")
        if kind == "prerelease" and latest == tag:
            errs.append(f"RC {tag} 가 releases/latest 가 됐어요")
    return errs


def check_manifest(dump: str, package: str) -> list[str]:
    errs = []
    if "android.permission.REQUEST_INSTALL_PACKAGES" not in dump:
        errs.append("REQUEST_INSTALL_PACKAGES 권한이 없어요")
    auth = f"{package}.update_files"
    if not re.search(r'android:authorities\(0x[0-9a-f]+\)="' + re.escape(auth) + '"', dump) \
            and f'"{auth}"' not in dump:
        errs.append(f"FileProvider authority {auth} 가 없어요")
    if "androidx.core.content.FileProvider" not in dump:
        errs.append("androidx.core.content.FileProvider 가 없어요")
    return errs


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    lo = sub.add_parser("local")
    lo.add_argument("folder")
    re_ = sub.add_parser("remote")
    re_.add_argument("json")
    re_.add_argument("--tag", required=True)
    re_.add_argument("--kind", choices=["stable", "prerelease"], required=True)
    re_.add_argument("--latest")
    ma = sub.add_parser("manifest")
    ma.add_argument("dump")
    ma.add_argument("--package", required=True)
    a = ap.parse_args()
    if a.cmd == "local":
        errs = check_local(pathlib.Path(a.folder))
    elif a.cmd == "remote":
        data = json.loads(pathlib.Path(a.json).read_text(encoding="utf-8"))
        errs = check_remote(data, a.tag, a.kind, a.latest)
    else:
        errs = check_manifest(pathlib.Path(a.dump).read_text(encoding="utf-8"), a.package)
    for e in errs:
        print(f"::error::{e}")
    if errs:
        sys.exit(1)
    print("OK")


if __name__ == "__main__":
    main()
