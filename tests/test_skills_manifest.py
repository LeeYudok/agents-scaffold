"""skills.yaml 그룹 목록과 skills/ 폴더가 1:1 인지 검사한다 (#272)."""
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def load_groups(path):
    groups, cur = {}, None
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


class SkillsManifest(unittest.TestCase):
    def test_groups_match_folders(self):
        groups = load_groups(ROOT / "skills.yaml")
        self.assertEqual(set(groups), {"common", "personal", "scaffold"})
        listed = [n for names in groups.values() for n in names]
        self.assertEqual(len(listed), len(set(listed)), "한 스킬이 두 그룹에 있다")
        folders = {p.parent.name for p in (ROOT / "skills").glob("*/SKILL.md")}
        self.assertEqual(set(listed), folders)

    def test_no_nested_skill_dirs(self):
        nested = [str(p.relative_to(ROOT)) for p in (ROOT / "skills").glob("*/*/SKILL.md")]
        self.assertEqual(nested, [])


if __name__ == "__main__":
    unittest.main()
