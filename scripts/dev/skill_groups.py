"""skills.yaml 그룹을 읽는 공용 도우미 (LeeYudok/skills#272).

스킬은 skills/<이름>/ 로 평탄하고 그룹(common·personal·scaffold)은 skills.yaml 에만 있다.
예전 skills/core 는 scaffold 그룹 + templates/example-skill 이다.
"""

from __future__ import annotations

from pathlib import Path


def load_groups(root: Path) -> dict[str, list[str]]:
    groups: dict[str, list[str]] = {}
    cur = None
    for ln in (root / "skills.yaml").read_text(encoding="utf-8").splitlines():
        ln = ln.split("#", 1)[0].rstrip()
        if not ln:
            continue
        if not ln.startswith(" ") and ln.endswith(":"):
            cur = ln[:-1].strip()
            groups[cur] = []
        elif ln.lstrip().startswith("- ") and cur:
            groups[cur].append(ln.lstrip()[2:].strip())
    return groups


def skill_dirs(root: Path, *groups: str, templates: bool = False) -> list[Path]:
    """그룹에 속한 스킬 폴더(SKILL.md 가 있는 것만). templates=True 면 templates/* 도."""
    g = load_groups(root)
    out = [root / "skills" / n for grp in groups for n in g.get(grp, [])]
    if templates:
        out += sorted(p.parent for p in (root / "templates").glob("*/SKILL.md"))
    return [d for d in out if (d / "SKILL.md").is_file()]
