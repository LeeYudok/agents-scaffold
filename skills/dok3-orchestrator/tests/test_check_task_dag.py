"""check_task_dag.py 가 SKILL.md 의 작업 DAG 단언을 판정하는지 본다 (stdlib only)."""

import contextlib
import hashlib
import importlib.util
import io
import json
import sys
import tempfile
import unittest
from pathlib import Path

SKILL = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("check_task_dag",
                                              SKILL / "scripts" / "check_task_dag.py")
m = importlib.util.module_from_spec(spec)
sys.modules["check_task_dag"] = m
spec.loader.exec_module(m)

SHA = "a" * 64


def task(tid, owner="codex-glm", reviewer="claude", state="done", deps=None,
         artifact="out/x", sha=SHA, checks=None, attempts=1,
         worktree="/tmp/wt", branch=None):
    return {
        "id": tid,
        "owner": owner,
        "reviewer": reviewer,
        "repo": "dok3search",
        "branch": branch or f"batch/{owner}-20261122-ab12cd34",
        "worktree": worktree,
        "depends_on": deps or [],
        "state": state,
        "attempts": attempts,
        "artifact": artifact,
        "sha256": sha,
        "checks": checks if checks is not None else [
            {"command": "cargo test", "exit_code": 0},
            {"command": "gh pr view 12 --json state,mergeCommit", "exit_code": 0},
        ],
    }


def good():
    return {
        "coordinator": {"agent": "codex", "term": 7},
        "pool": ["codex-glm", "codex-deepseek"],
        "tasks": [
            task("t1"),
            task("t2", owner="codex-deepseek", reviewer="codex", deps=["t1"]),
        ],
    }


def run(argv, stdin=None):
    out, err = io.StringIO(), io.StringIO()
    old = sys.stdin
    if stdin is not None:
        sys.stdin = io.StringIO(stdin)
    try:
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = m.main(argv)
    finally:
        sys.stdin = old
    return code, out.getvalue(), err.getvalue()


class TaskDag(unittest.TestCase):
    def test_complete_dag_passes(self):
        self.assertEqual(m.check(good()), [])

    def test_duplicate_task_id_is_failure(self):
        d = good()
        d["tasks"][1]["id"] = "t1"
        self.assertTrue(any("유일하지 않다" in e for e in m.check(d)))

    def test_missing_dependency_is_failure(self):
        d = good()
        d["tasks"][1]["depends_on"] = ["nope"]
        self.assertTrue(any("의존 대상 nope" in e for e in m.check(d)))

    def test_dependency_cycle_is_failure(self):
        d = good()
        d["tasks"][0]["depends_on"] = ["t2"]
        self.assertTrue(any("순환" in e for e in m.check(d)))

    def test_owner_and_reviewer_must_differ(self):
        d = good()
        d["tasks"][0]["reviewer"] = d["tasks"][0]["owner"]
        self.assertTrue(any("담당과 리뷰어가 같다" in e for e in m.check(d)))

    def test_review_with_two_reviewers_passes(self):
        d = good()
        d["tasks"][0].update(kind="review", reviewer=["claude", "agy"])
        self.assertEqual(run(["-"], json.dumps(d))[0], 0)

    def test_reviewer_array_excludes_owner(self):
        d = good()
        d["tasks"][0]["reviewer"] = ["claude", f" {d['tasks'][0]['owner']} "]
        self.assertTrue(any("담당과 리뷰어가 같다" in e for e in m.check(d)))

    def test_reviewer_array_rejects_duplicates(self):
        d = good()
        d["tasks"][0]["reviewer"] = ["claude", " claude "]
        self.assertTrue(any("리뷰어 ID 가 중복" in e for e in m.check(d)))

    def test_reviewer_array_rejects_empty(self):
        d = good()
        d["tasks"][0]["reviewer"] = []
        self.assertTrue(any("비어 있지 않은" in e for e in m.check(d)))

    def test_reviewer_array_rejects_invalid_entries(self):
        d = good()
        for invalid in (" ", 42, ["agy"]):
            with self.subTest(invalid=invalid):
                d["tasks"][0]["reviewer"] = ["claude", invalid]
                self.assertTrue(any("에이전트 ID" in e for e in m.check(d)))

    def test_single_reviewer_is_compatible(self):
        d = good()
        for reviewer in ("claude", ["claude"]):
            with self.subTest(reviewer=reviewer):
                d["tasks"][0]["reviewer"] = reviewer
                self.assertEqual(m.check(d), [])

    def test_review_requires_at_least_two_reviewers(self):
        d = good()
        for reviewer in ("claude", ["claude"]):
            with self.subTest(reviewer=reviewer):
                d["tasks"][0].update(kind="review", reviewer=reviewer)
                self.assertTrue(any("리뷰어가 2명 이상" in e for e in m.check(d)))

    def test_reviewer_rejects_comma_separated_ids(self):
        d = good()
        for reviewer in ("claude,agy", ["claude,agy"]):
            with self.subTest(reviewer=reviewer):
                d["tasks"][0]["reviewer"] = reviewer
                self.assertTrue(any("에이전트 ID" in e for e in m.check(d)))

    def test_unknown_state_is_failure(self):
        d = good()
        d["tasks"][0]["state"] = "finished"
        self.assertTrue(any("state" in e for e in m.check(d)))

    def test_done_with_nonzero_exit_is_failure(self):
        d = good()
        d["tasks"][0]["checks"] = [{"command": "cargo test", "exit_code": 1}]
        self.assertTrue(any("exit_code 가 0 이 아닌" in e for e in m.check(d)))

    def test_done_without_merge_evidence_is_failure(self):
        d = good()
        d["tasks"][0]["checks"] = [{"command": "cargo test", "exit_code": 0}]
        self.assertTrue(any("MR/push 반영 확인" in e for e in m.check(d)))

    def test_done_without_checks_is_failure(self):
        d = good()
        d["tasks"][0]["checks"] = []
        self.assertTrue(any("검증 명령(checks)이 없다" in e for e in m.check(d)))

    def test_done_without_artifact_is_failure(self):
        d = good()
        d["tasks"][0]["artifact"] = ""
        self.assertTrue(any("산출물 artifact 경로가 없다" in e for e in m.check(d)))

    def test_done_with_bad_hash_is_failure(self):
        d = good()
        d["tasks"][0]["sha256"] = "xyz"
        self.assertTrue(any("sha256" in e for e in m.check(d)))

    def test_missing_coordinator_is_failure(self):
        d = good()
        del d["coordinator"]
        self.assertTrue(any("coordinator" in e for e in m.check(d)))

    def test_done_task_with_unfinished_dependency_is_failure(self):
        d = good()
        d["tasks"][0]["state"] = "working"
        d["tasks"][0]["artifact"] = ""
        d["tasks"][0]["sha256"] = ""
        d["tasks"][0]["checks"] = []
        d["pool"] = ["codex-deepseek"]
        self.assertTrue(any("선행 작업 t1 가 done 이 아니다" in e for e in m.check(d)))

    def test_missing_isolation_field_is_failure(self):
        d = good()
        del d["tasks"][0]["worktree"]
        self.assertTrue(any("worktree(작업 격리 정보)가 없다" in e for e in m.check(d)))

    def test_active_tasks_share_worktree_is_failure(self):
        d = good()
        for t in d["tasks"]:
            t["state"] = "working"
            t["artifact"] = ""
            t["sha256"] = ""
            t["checks"] = []
        d["pool"] = []
        d["tasks"][1]["worktree"] = d["tasks"][0]["worktree"]
        self.assertTrue(any("같은 worktree" in e for e in m.check(d)))

    def test_active_tasks_share_branch_is_failure(self):
        d = good()
        for t in d["tasks"]:
            t["state"] = "working"
            t["artifact"] = ""
            t["sha256"] = ""
            t["checks"] = []
        d["pool"] = []
        d["tasks"][1]["branch"] = d["tasks"][0]["branch"]
        self.assertTrue(any("같은 branch" in e for e in m.check(d)))

    def test_missing_pool_is_failure(self):
        d = good()
        del d["pool"]
        self.assertTrue(any("pool(에이전트 풀) 목록이 없다" in e for e in m.check(d)))

    def test_finished_agent_is_returned_to_pool(self):
        d = good()
        d["pool"] = ["codex-glm"]  # codex-deepseek 는 t2 를 끝냈는데 풀에 없다
        self.assertTrue(any("풀에 반환되지 않았다" in e for e in m.check(d)))

    def test_busy_agent_in_pool_is_failure(self):
        d = good()
        d["tasks"][1]["state"] = "working"
        d["tasks"][1]["artifact"] = ""
        d["tasks"][1]["sha256"] = ""
        d["tasks"][1]["checks"] = []
        self.assertTrue(any("풀에 있으면 안 된다" in e for e in m.check(d)))

    def test_duplicate_pool_entry_is_failure(self):
        d = good()
        d["pool"] = ["codex-glm", "codex-glm", "codex-deepseek"]
        self.assertTrue(any("중복" in e for e in m.check(d)))

    def test_retry_cap_is_failure(self):
        d = good()
        d["tasks"][0]["attempts"] = m.MAX_ATTEMPTS + 1
        self.assertTrue(any("최대 3회" in e for e in m.check(d)))

    def test_missing_attempts_is_failure(self):
        d = good()
        del d["tasks"][0]["attempts"]
        self.assertTrue(any("attempts(시도 횟수" in e for e in m.check(d)))

    def test_todo_marker_is_failure(self):
        d = good()
        d["tasks"][0]["checks"] = [{"command": "cargo test (추가 예정)", "exit_code": 0}]
        self.assertTrue(any("추가 예정" in e for e in m.check(d)))

    def test_unreadable_input_is_tool_error(self):
        code, _, err = run(["-"], stdin="{not json")
        self.assertEqual(code, 2)
        self.assertIn("읽지 못했다", err)
        self.assertEqual(run([str(SKILL / "no-such.json")])[0], 2)

    def test_cli_exit_codes(self):
        self.assertEqual(run(["-"], stdin=json.dumps(good()))[0], 0)
        bad = good()
        bad["tasks"][1]["state"] = "failed"
        code, out, _ = run(["-"], stdin=json.dumps(bad))
        self.assertEqual(code, 0)  # failed 작업 자체는 위반이 아니다
        bad["tasks"][1]["reviewer"] = bad["tasks"][1]["owner"]
        code, out, _ = run(["-"], stdin=json.dumps(bad))
        self.assertEqual(code, 1)
        self.assertIn("위반", out)

    def test_verify_files_detects_changed_artifact(self):
        with tempfile.TemporaryDirectory() as t:
            root = Path(t)
            d = good()
            for e in d["tasks"]:
                p = root / e["artifact"]
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_text("v1")
                e["sha256"] = m.hash_path(p)
            self.assertEqual(m.verify_files(d, root), [])
            (root / "out/x").write_text("v2")
            errs = m.verify_files(d, root)
            self.assertEqual(len(errs), 2)
            self.assertIn("sha256 과 다르다", errs[0])
            (root / "out/x").unlink()
            self.assertTrue(any("가 없다" in e for e in m.verify_files(d, root)))

    def test_directory_hash_covers_contents_and_names(self):
        with tempfile.TemporaryDirectory() as t:
            d = Path(t)
            (d / "a.txt").write_text("x")
            h1 = m.hash_path(d)
            (d / "a.txt").write_text("y")
            h2 = m.hash_path(d)
            (d / "a.txt").rename(d / "b.txt")
            self.assertEqual(len({h1, h2, m.hash_path(d)}), 3)

    def test_worktree_isolation_allows_parallel_tasks(self):
        """서로 의존하지 않는 두 작업은 각자 워크트리·브랜치로 동시에 돌 수 있다."""
        d = good()
        d["tasks"][1]["depends_on"] = []
        for t in d["tasks"]:
            t["state"] = "working"
            t["artifact"] = ""
            t["sha256"] = ""
            t["checks"] = []
        d["pool"] = []
        d["tasks"][1]["worktree"] = "/tmp/wt-2"
        d["tasks"][1]["branch"] = "batch/codex-deepseek-20261122-99887766"
        self.assertEqual(m.check(d), [])

    def test_hash_subcommand_matches_sha256(self):
        with tempfile.NamedTemporaryFile() as f:
            f.write(b"abc")
            f.flush()
            code, out, _ = run(["hash", f.name])
        self.assertEqual((code, out.strip()), (0, hashlib.sha256(b"abc").hexdigest()))
        self.assertEqual(run(["hash", "/no/such/path"])[0], 2)
    def test_availability_map_valid_passes(self):
        d = good()
        d["availability"] = {
            "claude": {"availability": "limited", "resume_at": "2099-01-01T00:00:00+09:00",
                        "status_reason": "한도 도달", "coordinator_capable": True},
        }
        self.assertEqual(m.check(d), [])

    def test_invalid_availability_value_is_failure(self):
        d = good()
        d["availability"] = {"claude": {"availability": "busy"}}
        self.assertTrue(any("가용성은" in e for e in m.check(d)))

    def test_limited_with_future_resume_in_pool_is_failure(self):
        d = good()
        d["availability"] = {
            "codex-glm": {"availability": "limited", "resume_at": "2099-01-01T00:00:00+09:00"},
        }
        self.assertTrue(any("풀(pool)에 있다" in e for e in m.check(d)))

    def test_past_resume_limited_in_pool_passes(self):
        # resume_at 이 지나면 자동 available 로 바꾸지 않고 확인 필요 — 풀에 있어도 위반 아님.
        d = good()
        d["availability"] = {
            "codex-glm": {"availability": "limited", "resume_at": "2020-01-01T00:00:00+09:00"},
        }
        self.assertEqual(m.check(d), [])

    def test_unavailable_coordinator_capable_false_is_failure(self):
        d = good()
        d["coordinator"] = {"agent": "claude", "term": 7}
        d["availability"] = {"claude": {"availability": "available", "coordinator_capable": False}}
        self.assertTrue(any("지휘자로 잡혔다" in e for e in m.check(d)))

    def test_unavailable_agent_in_pool_is_failure(self):
        d = good()
        d["availability"] = {
            "codex-glm": {"availability": "unavailable", "status_reason": "한도 도달"},
        }
        self.assertTrue(any("풀(pool)에 있다" in e for e in m.check(d)))


if __name__ == "__main__":
    unittest.main()
