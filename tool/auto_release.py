#!/usr/bin/env python3
"""PR 병합 · 수동 실행으로 자동 릴리스할 때 다음 버전을 정하고 파일에 적용해요.

  auto_release.py next  [--tags "v1.17.2 v1.18.0 ..."]
      → 'version=X.Y.Z', 'build=N', 'tag=vX.Y.Z', 'bumped=true|false' 를 출력 (GITHUB_OUTPUT 형식)
  auto_release.py apply --version X.Y.Z --build N --title "제목" [--item "항목" ...]
      → pubspec.yaml · lib/app_info.dart (appVersion · appBuild · 패치노트 맨 위) 갱신

다음 버전 규칙
  - 기준 = pubspec 버전과 최신 v* 태그 중 높은 것
  - pubspec 버전이 아직 태그가 없는 새 버전이면(PR에서 이미 올려 둠) 그 버전을 그대로 릴리스
  - 아니면 기준의 패치 버전 + 1 (예: v1.18.0 → v1.18.1), 태그가 이미 있으면 빈 번호까지 올림
  - 빌드 번호(+N)는 항상 1 올림 (덮어쓰기 설치는 versionCode 가 커야 해요)
"""
import argparse
import pathlib
import re
import subprocess
import sys

PUBSPEC = pathlib.Path("pubspec.yaml")
APP_INFO = pathlib.Path("lib/app_info.dart")


def parse(v: str):
    m = re.fullmatch(r"v?(\d+)\.(\d+)\.(\d+)", v.strip())
    return tuple(int(x) for x in m.groups()) if m else None


def fmt(t) -> str:
    return "%d.%d.%d" % t


def pubspec_version(text: str):
    m = re.search(r"^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$", text, re.M)
    if not m:
        sys.exit("pubspec.yaml 에서 version: X.Y.Z+N 을 찾지 못했어요")
    return parse(m.group(1)), int(m.group(2))


def git_tags():
    out = subprocess.run(["git", "tag", "-l", "v*"], capture_output=True, text=True).stdout
    return out.split()


def decide(pub_ver, build, tags):
    tagged = {parse(t) for t in tags if parse(t)}
    latest = max(tagged) if tagged else None
    if latest is None or pub_ver > latest:
        if pub_ver not in tagged:
            return pub_ver, build + 1, False
    base = max(pub_ver, latest) if latest else pub_ver
    nxt = (base[0], base[1], base[2] + 1)
    while nxt in tagged:
        nxt = (nxt[0], nxt[1], nxt[2] + 1)
    return nxt, build + 1, True


def dart_str(s: str) -> str:
    s = s.replace("\\", "\\\\").replace("'", "\\'").replace("$", "\\$")
    s = re.sub(r"[\r\n]+", " ", s).strip()
    return "'" + s + "'"


def clean_title(t: str) -> str:
    t = re.sub(r"\[release\]", "", t, flags=re.I)
    return re.sub(r"\s{2,}", " ", t).strip(" -·:") or "업데이트"


def apply(version: str, build: int, title: str, items):
    pub = PUBSPEC.read_text(encoding="utf-8")
    pub = re.sub(r"^version:\s*\S+", f"version: {version}+{build}", pub, count=1, flags=re.M)
    PUBSPEC.write_text(pub, encoding="utf-8")

    src = APP_INFO.read_text(encoding="utf-8")
    src, n1 = re.subn(r"(appVersion\s*=\s*)'[^']*'", rf"\g<1>'{version}'", src, count=1)
    src, n2 = re.subn(r"(appBuild\s*=\s*)\d+", rf"\g<1>{build}", src, count=1)
    if n1 != 1 or n2 != 1:
        sys.exit("lib/app_info.dart 의 appVersion/appBuild 를 찾지 못했어요")
    if not re.search(r"PatchNote\(\s*'" + re.escape(version) + "'", src):
        lines = [f"  PatchNote('{version}', {dart_str(clean_title(title))}, ["]
        for it in ([clean_title(i) for i in items] or [clean_title(title)]):
            lines.append(f"    {dart_str(it)},")
        lines.append("  ]),")
        marker = "const List<PatchNote> patchNotes = [\n"
        if marker not in src:
            sys.exit("patchNotes 목록을 찾지 못했어요")
        src = src.replace(marker, marker + "\n".join(lines) + "\n", 1)
    APP_INFO.write_text(src, encoding="utf-8")


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    n = sub.add_parser("next")
    n.add_argument("--tags", help="공백으로 구분한 태그 (기본: git tag -l 'v*')")
    a = sub.add_parser("apply")
    a.add_argument("--version", required=True)
    a.add_argument("--build", type=int, required=True)
    a.add_argument("--title", required=True)
    a.add_argument("--item", action="append", default=[])
    args = ap.parse_args()
    if args.cmd == "next":
        pub_ver, build = pubspec_version(PUBSPEC.read_text(encoding="utf-8"))
        tags = args.tags.split() if args.tags is not None else git_tags()
        ver, b, bumped = decide(pub_ver, build, tags)
        print(f"version={fmt(ver)}")
        print(f"build={b}")
        print(f"tag=v{fmt(ver)}")
        print(f"bumped={'true' if bumped else 'false'}")
    else:
        if not parse(args.version):
            sys.exit("version 은 X.Y.Z 형식이어야 해요")
        apply(args.version, args.build, args.title, args.item)


if __name__ == "__main__":
    main()
