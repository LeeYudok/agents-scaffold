#!/usr/bin/env python3
"""플러그인 사본(plugins/<묶음>/skills/)을 skills.yaml 그룹에서 만들고 드리프트를 검사한다.

스킬 원본은 LeeYudok/skills 의 skills/<이름>/ 이고 이 리포의 skills/ 는 그 동기화 사본이다(#183).
그룹은 skills.yaml 에 있다(skills#272). 아래 두 플러그인의 skills/와 세 패키지의 OpenCode 진입점을 생성한다.
매니페스트와 review 스킬은 agents-scaffold에서 관리한다.

  skills  ← common 그룹
  toolbox ← personal 그룹

사용:
  python3 scripts/dev/build-plugins.py --check   # 차이가 있으면 1
  python3 scripts/dev/build-plugins.py           # 다시 만든다
"""

from __future__ import annotations

import argparse
import filecmp
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PLUGINS = {"skills": "common", "toolbox": "personal"}
OPENCODE_ENTRY = Path(__file__).with_name("opencode-plugin-entry.js")
ALL_PLUGINS = ("skills", "review", "toolbox")
FORBIDDEN_DUPES = (
    ROOT / ".claude" / "skills",
    ROOT / "presets" / "skills" / "personal" / ".claude" / "skills",
)
IGNORE = shutil.ignore_patterns("__pycache__", "*.pyc", ".DS_Store", "node_modules")


def load_groups(path: Path) -> dict[str, list[str]]:
    groups: dict[str, list[str]] = {}
    cur = None
    for ln in path.read_text(encoding="utf-8").splitlines():
        ln = ln.split("#", 1)[0].rstrip()
        if not ln:
            continue
        if not ln.startswith(" ") and ln.endswith(":"):
            cur = ln[:-1].strip()
            groups[cur] = []
        elif ln.lstrip().startswith("- ") and cur:
            groups[cur].append(ln.lstrip()[2:].strip())
    return groups


def build(dest_root: Path, groups: dict[str, list[str]]) -> None:
    for plugin, group in PLUGINS.items():
        out = dest_root / plugin / "skills"
        if out.exists():
            shutil.rmtree(out)
        out.mkdir(parents=True)
        for name in groups.get(group, []):
            shutil.copytree(ROOT / "skills" / name, out / name, ignore=IGNORE, symlinks=False)
    for plugin in ALL_PLUGINS:
        package = dest_root / plugin
        package.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(OPENCODE_ENTRY, package / "index.js")


def diff_tree(a: Path, b: Path) -> list[str]:
    cmp = filecmp.dircmp(a, b, ignore=["__pycache__", ".DS_Store", "node_modules"])
    out = [f"+ {a / n}" for n in cmp.left_only] + [f"- {b / n}" for n in cmp.right_only]
    out += [f"~ {a / n}" for n in cmp.diff_files]
    for sub in cmp.common_dirs:
        out += diff_tree(a / sub, b / sub)
    return out


def check(groups: dict[str, list[str]]) -> list[str]:
    errors = [f"[DUPLICATE] 중복 디렉터리/링크가 남아 있다: {d.relative_to(ROOT)}"
              for d in FORBIDDEN_DUPES if d.exists() or d.is_symlink()]
    folders = {p.parent.name for p in (ROOT / "skills").glob("*/SKILL.md")}
    listed = [n for names in groups.values() for n in names]
    if set(listed) != folders or len(listed) != len(set(listed)):
        errors.append(f"[MANIFEST] skills.yaml 과 skills/ 가 다르다: "
                      f"목록에만 {sorted(set(listed) - folders)}, 폴더에만 {sorted(folders - set(listed))}")
    import tempfile
    with tempfile.TemporaryDirectory() as tmp:
        build(Path(tmp), groups)
        for plugin in PLUGINS:
            want, have = Path(tmp) / plugin / "skills", ROOT / "plugins" / plugin / "skills"
            if not have.is_dir():
                errors.append(f"[MISSING] {have.relative_to(ROOT)} 가 없다 — build-plugins.py 를 돌린다")
                continue
            for p in have.rglob("*"):
                if p.is_symlink():
                    errors.append(f"[SYMLINK] 플러그인 안에 심링크 금지: {p.relative_to(ROOT)}")
            d = diff_tree(want, have)
            if d:
                errors.append(f"[DRIFT] {have.relative_to(ROOT)} 가 원본과 다르다 ({len(d)}건) — build-plugins.py 를 돌린다")
        for plugin in ALL_PLUGINS:
            have = ROOT / "plugins" / plugin / "index.js"
            if not have.is_file() or not filecmp.cmp(Path(tmp) / plugin / "index.js", have, shallow=False):
                errors.append(f"[DRIFT] {have.relative_to(ROOT)} — build-plugins.py 를 돌린다")
    return errors


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n", 1)[0])
    ap.add_argument("--check", action="store_true")
    args = ap.parse_args(argv)
    groups = load_groups(ROOT / "skills.yaml")
    if not args.check:
        build(ROOT / "plugins", groups)
    errors = check(groups)
    if errors:
        for e in errors:
            print(e, file=sys.stderr)
        return 1
    total = sum(len(groups.get(g, [])) for g in PLUGINS.values())
    print(f"OK: 플러그인 사본 {total}개 스킬 (common·personal) 원본과 같음")
    return 0


if __name__ == "__main__":
    sys.exit(main())
