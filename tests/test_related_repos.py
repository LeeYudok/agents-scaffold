"""scripts/dev/check-related-repos.py 검사 (#195).

레포 자체에서 통과하는지, 옛 주소·제거된 경로 링크를 넣은 사본에서 잡아내는지 본다.
"""

import json
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts" / "dev" / "check-related-repos.py"


def run_check(root: Path) -> subprocess.CompletedProcess:
    return subprocess.run(
        [sys.executable, str(SCRIPT), "--root", str(root)],
        capture_output=True,
        text=True,
        check=False,
    )


class RelatedReposTest(unittest.TestCase):
    def test_repo_passes(self):
        r = run_check(ROOT)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def _tmp(self, body: str) -> Path:
        d = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, d)
        (d / "docs").mkdir()
        reg = json.loads((ROOT / "docs" / "related-repos.json").read_text(encoding="utf-8"))
        reg["repos"][0]["previous_urls"] = ["https://github.com/old-owner/dotfiles"]
        (d / "docs" / "related-repos.json").write_text(json.dumps(reg), encoding="utf-8")
        (d / "README.md").write_text(body, encoding="utf-8")
        return d

    def test_previous_url_is_caught(self):
        d = self._tmp("see [x](https://github.com/old-owner/dotfiles)\n")
        r = run_check(d)
        self.assertEqual(r.returncode, 1)
        self.assertIn("README.md:1", r.stdout)

    def test_retired_path_is_caught(self):
        d = self._tmp("see [x](dotfiles/README.md)\n")
        r = run_check(d)
        self.assertEqual(r.returncode, 1)
        self.assertIn("제거된 경로", r.stdout)

    def test_registered_url_passes(self):
        url = json.loads((ROOT / "docs" / "related-repos.json").read_text())["repos"][0]["url"]
        d = self._tmp(f"see [x]({url}) and [y]({url}/tree/main/windows) and https://github.com/old-owner/dotfiles2\n")
        self.assertEqual(run_check(d).returncode, 0)

    def test_agents_yaml_mismatch_is_caught(self):
        d = self._tmp("ok\n")
        (d / "AGENTS.yaml").write_text("x-related_repos:\n  repos:\n  - {name: skills, url: 'https://github.com/x/skills'}\n", encoding="utf-8")
        r = run_check(d)
        self.assertEqual(r.returncode, 1)
        self.assertIn("AGENTS.yaml", r.stdout)


if __name__ == "__main__":
    unittest.main()
