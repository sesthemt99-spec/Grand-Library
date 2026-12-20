#!/usr/bin/env python3
"""GitHub Release 제목 · 본문 만들기.

lib/app_info.dart 의 patchNotes 에서 해당 버전의 패치노트(제목 · 항목)를 읽어
변경 요약으로 쓰고, CHANGELOG.md 에 같은 버전 절(## [X.Y.Z] …)이 있으면 통합 변경으로 덧붙이고, 지난 태그 이후 커밋 목록 · 서명 지문 · 설치 안내를 붙여요.

사용: release_notes.py <tag> [--title-out FILE] [--notes-out FILE] [--sha256 HEX] [--prev-tag TAG]
"""
import argparse
import pathlib
import re
import subprocess
import sys

STR = r"'((?:[^'\\]|\\.)*)'"


def unescape(s: str) -> str:
    return re.sub(r"\\(.)", r"\1", s)


def patch_note(version: str, src: str):
    """(제목, [항목]) 또는 None"""
    m = re.search(r"PatchNote\(\s*'" + re.escape(version) + r"'\s*,\s*" + STR + r"\s*,\s*\[", src)
    if not m:
        return None
    title = unescape(m.group(1))
    end = src.find("])", m.end())
    items = [unescape(x) for x in re.findall(STR, src[m.end():end])]
    return title, items


def changelog_section(version: str, text: str):
    """CHANGELOG.md 의 '## [X.Y.Z] 제목' 절 → (제목, 본문) 또는 None"""
    m = re.search(r"^## \[" + re.escape(version) + r"\][ \t]*(.*)$", text, re.M)
    if not m:
        return None
    nxt = re.search(r"^## ", text[m.end():], re.M)
    body = text[m.end(): m.end() + nxt.start()] if nxt else text[m.end():]
    head = m.group(1).strip().lstrip("—-· ").strip()
    return head, body.strip("\n")


TAG_RE = re.compile(r"^v(\d+\.\d+\.\d+)(?:-((?:rc|beta|alpha|pre)(?:\.?\d+)?))?$", re.I)


def split_tag(tag: str):
    """'v1.20.0-rc.1' → ('1.20.0', 'rc.1'), 'v1.20.0' → ('1.20.0', None). 형식이 아니면 None."""
    m = TAG_RE.match(tag.strip())
    return (m.group(1), m.group(2)) if m else None


def is_prerelease_tag(tag: str) -> bool:
    t = split_tag(tag)
    return bool(t and t[1])


def app_version(src: str) -> str:
    m = re.search(r"appVersion\s*=\s*'([^']+)'", src)
    return m.group(1) if m else ""


def commits_since(prev: str | None) -> list[str]:
    rng = f"{prev}..HEAD" if prev else "HEAD"
    try:
        out = subprocess.run(
            ["git", "log", "--no-merges", "--format=%s", "-n", "30", rng],
            capture_output=True, text=True, check=True,
        ).stdout
    except Exception:
        return []
    return [l for l in out.splitlines() if l.strip()]


def build(tag: str, src: str, sha256: str = "", prev: str | None = None,
          commits: list[str] | None = None, changelog: str = ""):
    parts = split_tag(tag)
    version = parts[0] if parts else (tag[1:] if tag.startswith("v") else tag)
    note = patch_note(version, src)
    if note:
        title_text, items = note
        title = f"Grand Library {tag} — {title_text}"
    else:
        title_text, items = "", []
        title = f"Grand Library {tag}"
    lines = [f"## 대도서관 · Grand Library {tag}", ""]
    if note:
        lines += [f"### 변경 요약 — {title_text}", ""]
        lines += [f"- {i}" for i in items]
        lines.append("")
    section = changelog_section(version, changelog) if changelog else None
    if section:
        head, body = section
        lines += [f"### 통합 변경{f' — {head}' if head else ''}", "", body, ""]
    if commits is None:
        commits = commits_since(prev)
    if commits:
        lines += [f"### 커밋{f' ({prev} 이후)' if prev else ''}", ""]
        lines += [f"- {c}" for c in commits]
        lines.append("")
    lines += [
        "### 설치",
        "",
        f"- 아래 **grand-library-{tag}.apk** 를 받아 설치하세요. 고정 키로 서명돼 기존 설치본 위에 덮어써 업데이트돼요 (서재 · 북마크 · 설정 그대로).",
        "- 예전 임시 키로 서명된 앱이 깔려 있다면 처음 한 번만 지우고 설치해야 해요 (먼저 설정 > 백업 · 복원에서 내보내기).",
    ]
    if sha256:
        lines += ["", f"서명 인증서 SHA-256: `{sha256}`"]
    return title, "\n".join(lines) + "\n"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("tag")
    ap.add_argument("--app-info", default="lib/app_info.dart")
    ap.add_argument("--changelog", default="CHANGELOG.md")
    ap.add_argument("--sha256", default="")
    ap.add_argument("--prev-tag", default="")
    ap.add_argument("--title-out")
    ap.add_argument("--notes-out")
    ap.add_argument("--check-version", action="store_true",
                    help="태그 버전(RC 꼬리표 제외)이 appVersion 과 다르면 실패")
    ap.add_argument("--kind", action="store_true",
                    help="'stable' 또는 'prerelease' 만 출력 (형식이 틀리면 실패)")
    a = ap.parse_args()
    parts = split_tag(a.tag)
    if a.kind:
        if not parts:
            sys.exit(f"태그 형식이 아니에요: {a.tag} (vX.Y.Z 또는 vX.Y.Z-rc.N)")
        print("prerelease" if parts[1] else "stable")
        return
    src = pathlib.Path(a.app_info).read_text(encoding="utf-8")
    if a.check_version:
        if not parts:
            sys.exit(f"태그 형식이 아니에요: {a.tag} (vX.Y.Z 또는 vX.Y.Z-rc.N)")
        if parts[0] != app_version(src):
            sys.exit(f"태그 {a.tag} 와 앱 버전 {app_version(src)} 이 달라요 "
                     "(pubspec.yaml · lib/app_info.dart 버전을 올린 커밋에 태그를 붙이세요)")
    cl = pathlib.Path(a.changelog)
    changelog = cl.read_text(encoding="utf-8") if cl.is_file() else ""
    title, notes = build(a.tag, src, a.sha256, a.prev_tag or None,
                         changelog=changelog)
    if a.title_out:
        pathlib.Path(a.title_out).write_text(title, encoding="utf-8")
    if a.notes_out:
        pathlib.Path(a.notes_out).write_text(notes, encoding="utf-8")
    if not a.title_out and not a.notes_out:
        print(title)
        print()
        print(notes)


if __name__ == "__main__":
    main()
