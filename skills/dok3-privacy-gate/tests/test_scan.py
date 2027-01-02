"""공개 전 검사 범위와 출력의 값 가림을 임시 Git 저장소에서 검증한다."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


SCAN = Path(__file__).resolve().parents[1] / "scripts" / "scan.ts"
SYNTHETIC_VALUE = "gh" + "p_" + "SyntheticGateValue" * 2
HOME_PATH = "/Users/" + "fictional-account/private"
HOST = "fake-build-box." + "localdomain"


@unittest.skipUnless(shutil.which("bun") and shutil.which("git"), "Bun과 Git 필요")
class PrivacyGate(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.repo = Path(temp.name)
        self.env = dict(os.environ, GIT_CONFIG_NOSYSTEM="1",
                        GIT_CONFIG_GLOBAL=os.devnull)
        self.git("init", "-q")
        self.git("config", "user.name", "Privacy fixture")
        self.git("config", "user.email", "fixture@example.test")

    def git(self, *args):
        return subprocess.run(["git", *args], cwd=self.repo, env=self.env,
                              check=True, capture_output=True, text=True).stdout.strip()

    def scan(self, expected, *args):
        result = subprocess.run(["bun", str(SCAN), *args], cwd=self.repo,
                                env=self.env, capture_output=True, text=True)
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, expected, output)
        return output

    def test_default_allowance(self):
        (self.repo / "example.txt").write_text(
            "fixture@example.test localhost.localdomain 127.0.0.1\n", encoding="utf-8"
        )
        self.git("add", "example.txt")
        self.scan(0, "--staged")
        self.git("commit", "-qm", "Fixture <fixture@localhost.localdomain>")
        self.scan(0, "--history")

    def test_go_xml_name_is_not_a_host(self):
        target = self.repo / "render.go"
        target.write_text("switch t.Name.Local {\nif a.Name.Local == \"id\" {\n", encoding="utf-8")
        self.scan(0, "--files", target.name)
        for host in ("build.name." + "local", "Build-Box." + "Local"):
            target.write_text(host + "\n", encoding="utf-8")
            self.assertIn("내부 호스트", self.scan(1, "--files", target.name))

    def test_staged_contents_and_redaction(self):
        target = self.repo / (SYNTHETIC_VALUE + ".txt")
        target.write_text("\n".join((SYNTHETIC_VALUE, HOME_PATH, HOST)), encoding="utf-8")
        self.git("add", "--", target.name)
        target.write_text("clean working copy\n", encoding="utf-8")
        output = self.scan(1, "--staged")
        for location in ("서비스 토큰", "개인 홈 경로", "내부 호스트", "파일명", "[가림]"):
            self.assertIn(location, output)
        for value in (SYNTHETIC_VALUE, HOME_PATH, HOST):
            self.assertNotIn(value, output)

    def test_removed_secret_in_new_commits(self):
        self.git("commit", "-qm", "Base", "--allow-empty")
        base = self.git("rev-parse", "HEAD")
        (self.repo / "fixture.txt").write_text(SYNTHETIC_VALUE, encoding="utf-8")
        self.git("add", "fixture.txt")
        self.git("commit", "-qm", "Add fixture")
        self.git("rm", "fixture.txt")
        self.git("commit", "-qm", "Remove fixture")
        self.scan(0, "--worktree")
        self.assertIn("서비스 토큰", self.scan(1, "--range", f"{base}..HEAD"))
        self.assertIn("서비스 토큰", self.scan(1, "--history"))

    def test_file_modes_and_incomplete_scan(self):
        (self.repo / "fixture.txt").write_bytes(b"\xff\xfe" + SYNTHETIC_VALUE.encode("utf-16le"))
        self.assertIn("서비스 토큰", self.scan(1, "--files", "fixture.txt"))
        (self.repo / "fixture.bin").write_bytes(b"\x00\xff")
        self.assertIn("미검사", self.scan(2, "--files", "fixture.bin"))
        self.assertIn("파일 읽기 실패", self.scan(2, "--files", "missing.txt"))
