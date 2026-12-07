"""public-leak-guard.py 가 공개 GitHub 로 나가는 금지어를 막고, 그 밖의 경우는 통과시키는지 확인한다.

네트워크를 쓰지 않도록 저장소 공개 여부는 캐시 파일(DOK3_LEAK_CACHE)에 미리 넣어 둔다.
금지어는 임시 패턴 파일(DOK3_LEAK_PATTERNS)의 가짜 단어 `secretcorp` 다.
"""
import json
import os
import subprocess
import tempfile
import time
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"
GUARD = SCRIPTS / "public-leak-guard.py"
INSTALL = SCRIPTS / "install-leak-guard.sh"
WORD = "secretcorp"
PUBLIC_URL = "https://github.com/acme/public-repo.git"
PRIVATE_URL = "https://github.com/acme/private-repo.git"


def git(repo, *args):
    subprocess.run(["git", "-C", str(repo), "-c", "user.name=t", "-c", "user.email=t@t", *args],
                   check=True, capture_output=True)


class GuardTestBase(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)
        self.patterns = self.tmp / "patterns.txt"
        self.patterns.write_text(f"# test\n\\b{WORD}\\b\n")
        cache = self.tmp / "cache.json"
        now = time.time()
        cache.write_text(json.dumps({"acme/public-repo": {"v": "PUBLIC", "t": now},
                                     "acme/private-repo": {"v": "PRIVATE", "t": now}}))
        self.env = dict(os.environ, DOK3_LEAK_PATTERNS=str(self.patterns), DOK3_LEAK_CACHE=str(cache))
        self.repo = self.tmp / "repo"
        subprocess.run(["git", "init", "-q", "-b", "main", str(self.repo)], check=True)
        git(self.repo, "remote", "add", "origin", PUBLIC_URL)
        (self.repo / "a.txt").write_text("base\n")
        git(self.repo, "add", "a.txt")
        git(self.repo, "commit", "-q", "-m", "base")

    def hook(self, command, tool="Bash", tool_input=None):
        data = {"tool_name": tool, "cwd": str(self.repo), "tool_input": tool_input or {"command": command}}
        r = subprocess.run(["python3", str(GUARD)], input=json.dumps(data), env=self.env,
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        if not r.stdout.strip():
            return "allow"
        return json.loads(r.stdout)["hookSpecificOutput"]["permissionDecision"]

    def pre_push(self, url, local_sha, remote_sha="0" * 40):
        line = f"refs/heads/x {local_sha} refs/heads/x {remote_sha}\n"
        return subprocess.run(["python3", str(GUARD), "--pre-push", "origin", url], cwd=self.repo,
                              input=line, env=self.env, capture_output=True, text=True)

    def head(self):
        return subprocess.run(["git", "-C", str(self.repo), "rev-parse", "HEAD"],
                              capture_output=True, text=True, check=True).stdout.strip()


class HookModeTest(GuardTestBase):
    def test_denies_leak_in_pr_body(self):
        self.assertEqual(self.hook(f"gh pr create --title t --body '{WORD} 연동'"), "deny")

    def test_allows_clean_pr_body(self):
        self.assertEqual(self.hook("gh pr create --title t --body '외부 연동'"), "allow")

    def test_denies_leak_in_body_file(self):
        body = self.tmp / "body.md"
        body.write_text(f"see {WORD}\n")
        self.assertEqual(self.hook(f"gh issue create --title t --body-file {body}"), "deny")

    def test_denies_gh_api_write(self):
        self.assertEqual(self.hook(f"gh api repos/acme/public-repo/issues/1 -X PATCH -f body='{WORD}'"), "deny")

    def test_allows_read_only_commands(self):
        self.assertEqual(self.hook(f"gh issue list --search {WORD}"), "allow")
        self.assertEqual(self.hook(f"gh api repos/acme/public-repo/issues -q '.[]|.body|test(\"{WORD}\")'"), "allow")

    def test_allows_private_repo(self):
        self.assertEqual(self.hook(f"gh issue create -R acme/private-repo --title t --body '{WORD}'"), "allow")

    def test_ignores_text_inside_heredoc_and_quotes(self):
        self.assertEqual(self.hook(f"cat > /tmp/x <<'EOF'\ngit commit, gh pr create {WORD}\nEOF"), "allow")
        self.assertEqual(self.hook(f"echo 'gh pr create --body {WORD}'"), "allow")

    def test_detects_chained_and_subshell_commands(self):
        self.assertEqual(self.hook(f"cd {self.repo} && gh pr comment 1 --body '{WORD}'"), "deny")
        self.assertEqual(self.hook(f"x=$(gh issue create --title t --body '{WORD}')"), "deny")

    def test_denies_staged_leak_on_commit(self):
        (self.repo / "a.txt").write_text(f"base\n{WORD}\n")
        git(self.repo, "add", "a.txt")
        self.assertEqual(self.hook("git -c user.name=a -c user.email=a@b commit -m t"), "deny")

    def test_allows_commit_that_removes_leak(self):
        (self.repo / "a.txt").write_text(f"{WORD}\n")
        git(self.repo, "commit", "-q", "-am", "add")
        (self.repo / "a.txt").write_text("clean\n")
        git(self.repo, "add", "a.txt")
        self.assertEqual(self.hook("git commit -m remove"), "allow")

    def test_denies_push_of_unpushed_leak(self):
        (self.repo / "a.txt").write_text(f"{WORD}\n")
        git(self.repo, "commit", "-q", "-am", "add")
        self.assertEqual(self.hook("git push -u origin main"), "deny")

    def test_denies_gitlab_mcp_write_to_github(self):
        r = self.hook("", tool="mcp__gitlab__create_issue",
                      tool_input={"target": "github", "title": f"{WORD} 연동"})
        self.assertEqual(r, "deny")

    def test_no_pattern_file_allows_everything(self):
        self.patterns.unlink()
        self.assertEqual(self.hook(f"gh pr create --title t --body '{WORD}'"), "allow")


class PrePushModeTest(GuardTestBase):
    def test_blocks_leak_to_public_repo(self):
        (self.repo / "a.txt").write_text(f"{WORD}\n")
        git(self.repo, "commit", "-q", "-am", "add")
        r = self.pre_push(PUBLIC_URL, self.head())
        self.assertEqual(r.returncode, 1)
        self.assertNotIn(f"{WORD}\n", r.stderr.replace(f"\\b{WORD}\\b", ""))

    def test_blocks_leak_in_commit_message(self):
        git(self.repo, "commit", "-q", "--allow-empty", "-m", f"chore: {WORD} 연동")
        self.assertEqual(self.pre_push(PUBLIC_URL, self.head()).returncode, 1)

    def test_allows_private_repo(self):
        (self.repo / "a.txt").write_text(f"{WORD}\n")
        git(self.repo, "commit", "-q", "-am", "add")
        self.assertEqual(self.pre_push(PRIVATE_URL, self.head()).returncode, 0)

    def test_allows_removal_only_range(self):
        (self.repo / "a.txt").write_text(f"{WORD}\n")
        git(self.repo, "commit", "-q", "-am", "add")
        before = self.head()
        (self.repo / "a.txt").write_text("clean\n")
        git(self.repo, "commit", "-q", "-am", "remove")
        self.assertEqual(self.pre_push(PUBLIC_URL, self.head(), before).returncode, 0)

    def test_allows_branch_deletion(self):
        self.assertEqual(self.pre_push(PUBLIC_URL, "0" * 40, self.head()).returncode, 0)


class InstallLeakGuardTest(GuardTestBase):
    def install(self, *args, cwd=None):
        return subprocess.run(["sh", str(INSTALL), *args], cwd=cwd or self.repo, capture_output=True, text=True)

    def test_install_and_check(self):
        self.assertEqual(self.install("--check").returncode, 1)
        r = self.install()
        self.assertEqual(r.returncode, 0, r.stderr)
        hook = self.repo / ".git" / "hooks" / "pre-push"
        self.assertTrue(os.access(hook, os.X_OK))
        self.assertIn(str(GUARD), hook.read_text())
        self.assertEqual(self.install("--check").returncode, 0)
        self.assertEqual(self.install().returncode, 0)  # idempotent

    def test_refuses_foreign_hook(self):
        hook = self.repo / ".git" / "hooks" / "pre-push"
        hook.write_text("#!/bin/sh\nexit 0\n")
        self.assertEqual(self.install().returncode, 1)
        self.assertEqual(hook.read_text(), "#!/bin/sh\nexit 0\n")

    def test_all_installs_only_github_clones(self):
        github = self.repo.rename(self.tmp / "GitHub clone")
        other = self.tmp / "other"
        subprocess.run(["git", "init", "-q", str(other)], check=True)
        git(other, "remote", "add", "origin", "ssh://git@gitlab.example.com/x/y.git")
        r = self.install("--all", str(self.tmp), cwd=self.tmp)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue((github / ".git" / "hooks" / "pre-push").exists())
        self.assertFalse((other / ".git" / "hooks" / "pre-push").exists())


if __name__ == "__main__":
    unittest.main()
