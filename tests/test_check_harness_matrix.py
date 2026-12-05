"""지원 매트릭스 검사기의 만료 처리(#107).

PR 검사(--no-expiry)는 만료를 경고로만 내고, 주간 워크플로(플래그 없음)는 만료에 실패한다.
--warn-days 는 만료가 다가오면 실패 없이 경고한다. 날짜는 실제 manifest 에서 계산한다 —
manifest 의 last_measured 가 갱신돼도 시험이 낡지 않는다.
"""

import json
import os
import subprocess
import sys
import unittest
from datetime import date, timedelta
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CHECK = ROOT / "scripts" / "dev" / "check-harness-matrix.py"
MANIFEST = json.loads(
    (ROOT / "docs" / "harness-matrix.json").read_text(encoding="utf-8")
)
MAX_AGE = MANIFEST["policy"]["full_max_age_days"]
FULL = [h for h in MANIFEST["harnesses"] if h["tier"] == "full"]


def run(*args, github=False):
    env = {k: v for k, v in os.environ.items() if k != "GITHUB_ACTIONS"}
    if github:
        env["GITHUB_ACTIONS"] = "true"
    return subprocess.run(
        [sys.executable, str(CHECK), *args], capture_output=True, text=True, env=env
    )


@unittest.skipUnless(FULL, "tier=full 하네스가 없으면 만료 검사 대상이 없다")
class ExpiryTests(unittest.TestCase):
    def setUp(self):
        # 가장 오래된 full 실측이 만료 시점을 정한다.
        oldest = min(date.fromisoformat(h["last_measured"]) for h in FULL)
        self.newest = max(
            date.fromisoformat(h["last_measured"]) for h in MANIFEST["harnesses"]
        )
        self.expires = oldest + timedelta(days=MAX_AGE)

    def day(self, offset):
        return (self.expires + timedelta(days=offset)).isoformat()

    def test_fresh_manifest_passes_without_warnings(self):
        proc = run("--today", self.newest.isoformat(), "--warn-days", "14")
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertNotIn("WARN", proc.stderr)

    def test_expired_full_tier_fails_by_default(self):
        proc = run("--today", self.day(1))
        self.assertEqual(proc.returncode, 1, proc.stdout + proc.stderr)
        self.assertIn("FAIL:", proc.stderr)
        self.assertIn("tier=full", proc.stderr)

    def test_last_valid_day_still_passes(self):
        proc = run("--today", self.day(0))
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)

    def test_no_expiry_downgrades_expiry_to_a_warning(self):
        proc = run("--today", self.day(30), "--no-expiry")
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertIn("WARN:", proc.stderr)
        self.assertNotIn("FAIL:", proc.stderr)

    def test_warn_days_warns_inside_the_window_only(self):
        inside = run("--today", self.day(-14), "--warn-days", "14")
        self.assertEqual(inside.returncode, 0, inside.stdout + inside.stderr)
        self.assertIn("WARN:", inside.stderr)
        self.assertIn("14", inside.stderr)

        outside = run("--today", self.day(-15), "--warn-days", "14")
        self.assertEqual(outside.returncode, 0, outside.stdout + outside.stderr)
        self.assertNotIn("WARN", outside.stderr)

    def test_warnings_become_annotations_on_github_actions(self):
        proc = run("--today", self.day(-3), "--warn-days", "14", github=True)
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        self.assertIn("::warning title=harness-matrix::", proc.stdout)

    def test_no_expiry_still_fails_on_consistency_errors(self):
        # 미래 날짜 실측은 만료가 아니라 정합성 오류다 — --no-expiry 로 가려지지 않는다.
        # 하루는 시간대 차이로 허용하므로(#219) 이틀 앞을 심는다.
        before = (self.newest - timedelta(days=2)).isoformat()
        proc = run("--today", before, "--no-expiry")
        self.assertEqual(proc.returncode, 1, proc.stdout + proc.stderr)
        self.assertIn("미래", proc.stderr)


    def test_one_day_ahead_is_timezone_skew_not_an_error(self):
        # 측정일은 KST, CI 러너는 UTC 다. 하루 앞선 측정일은 통과해야 한다 (#219).
        before = (self.newest - timedelta(days=1)).isoformat()
        proc = run("--today", before, "--no-expiry")
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)

# 네이티브 예산 검사 (이슈 #86) — 검사기를 모듈로 로드해 단위 테스트한다.
def load_checker():
    import importlib.util

    spec = importlib.util.spec_from_file_location("cm", str(CHECK))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


@unittest.skipUnless(
    any(h["id"] == "codex" and "native_budget_check" in h for h in MANIFEST["harnesses"]),
    "codex 네이티브 예산 검사 필드가 없으면 검사 대상이 없다",
)
class NativeBudgetCheckTests(unittest.TestCase):
    def setUp(self):
        self.cm = load_checker()
        self.today = date.fromisoformat("2026-11-29")
        self.max_age = MAX_AGE
        # 실제 codex 하네스를 기준 견본으로 쓴다.
        self.codex = next(h for h in MANIFEST["harnesses"] if h["id"] == "codex")

    def _check(self, h):
        errors, warnings = [], []
        self.cm.check_native_budget(h, self.today, self.max_age, errors, warnings)
        return errors, warnings

    def test_valid_codex_native_budget_passes(self):
        errors, warnings = self._check(self.codex)
        self.assertEqual(errors, [])
        self.assertEqual(warnings, [])  # last_measured 가 오늘 이라 경고 없음

    def test_missing_required_key_is_failure(self):
        import copy

        h = copy.deepcopy(self.codex)
        del h["native_budget_check"]["measurement"]
        errors, _ = self._check(h)
        self.assertTrue(any("필수 키 누락 'measurement'" in e for e in errors))

    def test_bad_last_measured_format_is_failure(self):
        import copy

        h = copy.deepcopy(self.codex)
        h["native_budget_check"]["last_measured"] = "2026/11/29"
        errors, _ = self._check(h)
        self.assertTrue(any("형식 오류" in e for e in errors))

    def test_empty_measurement_note_is_failure(self):
        import copy

        h = copy.deepcopy(self.codex)
        h["native_budget_check"]["measurement"]["note"] = ""
        errors, _ = self._check(h)
        self.assertTrue(any("note 가 비어 있다" in e for e in errors))

    def test_stale_measurement_warns_not_fails(self):
        import copy

        h = copy.deepcopy(self.codex)
        h["native_budget_check"]["last_measured"] = (
            date.fromisoformat("2026-11-29") - timedelta(days=MAX_AGE + 1)
        ).isoformat()
        errors, warnings = self._check(h)
        # 진단이라 오래된 측정은 경고만 — 실패 아님.
        self.assertEqual(errors, [])
        self.assertTrue(any("마지막 실측이" in w for w in warnings))

    def test_absent_native_budget_check_is_ignored(self):
        # 필드가 없으면(다른 하네스 등) 경고·오류 없이 조용히 지나간다.
        errors, warnings = self._check({})
        self.assertEqual(errors, [])
        self.assertEqual(warnings, [])


if __name__ == "__main__":
    unittest.main()
