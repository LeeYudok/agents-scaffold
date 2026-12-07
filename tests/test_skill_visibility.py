"""npx skills(vercel-labs/skills) 노출 범위(#102).

skills CLI 는 레포의 .claude/skills/ 와 .claude-plugin/marketplace.json 플러그인을 탐색하고,
frontmatter metadata.internal: true 인 스킬은 INSTALL_INTERNAL_SKILLS=1 일 때만 보인다(skills 1.7.6 실측).
스캐폴드 에이전트가 있어야 도는 스킬·템플릿·개인 스킬만 숨기고 나머지는 노출한다.
"""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
import sys as _sys
_sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts" / "dev"))
from skill_groups import skill_dirs  # noqa: E402
SCAFFOLD = {d.name: d for d in skill_dirs(ROOT, "scaffold", templates=True)}
COMMON = skill_dirs(ROOT, "common")
EN = ROOT / "presets" / "lang" / "en" / "base" / ".claude" / "skills"
PERSONAL = skill_dirs(ROOT, "personal")
# 템플릿, 그리고 code-reviewer·security-audit·sdlc-* 에이전트가 있어야 도는 스킬
SCAFFOLD_ONLY = {"example-skill", "dok3-review", "dok3-security-precheck"}
INTERNAL = re.compile(r"^metadata:\n(?:  [^\n]*\n)*?  internal: true$", re.M)


def frontmatter(path: Path) -> str:
    text = path.read_text(encoding="utf-8")
    return text.split("---\n", 2)[1]


def is_internal(path: Path) -> bool:
    return bool(INTERNAL.search(frontmatter(path)))


class SkillVisibilityTests(unittest.TestCase):
    def test_scaffold_only_and_personal_skills_are_internal(self):
        for name in SCAFFOLD_ONLY:
            self.assertTrue(is_internal(SCAFFOLD[name] / "SKILL.md"), f"scaffold/{name}")
            self.assertTrue(is_internal(EN / name / "SKILL.md"), f"en/{name}")
        for skill in (d / "SKILL.md" for d in PERSONAL):
            self.assertTrue(is_internal(skill), skill)

    def test_general_skills_stay_visible(self):
        visible = [
            p.parent.name
            for p in sorted(d / "SKILL.md" for d in [*SCAFFOLD.values(), *COMMON])
            if not is_internal(p)
        ]
        self.assertEqual(len(visible), 23, visible)  # workflow 6 + dok3-* 17
        self.assertEqual(sum(n.startswith("dok3-") and n not in ("dok3-handoff", "dok3-docs-sync", "dok3-memory-factcheck", "dok3-skill-evolve", "dok3-review", "dok3-status", "dok3-grill-me", "dok3-security-precheck") for n in visible), 17)
        for name in visible:
            self.assertNotIn(name, SCAFFOLD_ONLY)


if __name__ == "__main__":
    unittest.main()
