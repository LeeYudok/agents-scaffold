"""가용성 축 계약이 스킬 문서·계약 문서·DAG 검사기에 남아 있는지 본다 (agents-scaffold#163).

브리지(브리지 레포 #34)가 모니터에 가용성·재개 시각·제한 사유를 추가했다. 이 스킬은 그 축을
작업 `state` 와 분리해 계약에 반영하고, `check_task_dag.py` 가 풀·지휘자와 대조해 판정한다.
"""

import unittest
from pathlib import Path

SKILL = Path(__file__).resolve().parents[1]


class AvailabilityContract(unittest.TestCase):
    def setUp(self):
        self.skill = (SKILL / "SKILL.md").read_text(encoding="utf-8")
        self.contract = (SKILL / "references" / "a2a-acp-contract.md").read_text(
            encoding="utf-8"
        )

    def test_availability_axis_documented_in_skill(self):
        for phrase in (
            "가용성 축",
            "available",
            "limited",
            "unavailable",
            "unknown",
            "확인 필요",
            "coordinator_capable",
        ):
            with self.subTest(phrase=phrase):
                self.assertIn(phrase, self.skill)

    def test_no_auto_flip_to_available(self):
        for text in (self.skill, self.contract):
            self.assertIn("자동", text)
            self.assertIn("available", text)

    def test_resume_at_semantics_documented(self):
        for text in (self.skill, self.contract):
            for phrase in ("resume_at", "미래"):
                with self.subTest(phrase=phrase):
                    self.assertIn(phrase, text)

    def test_checker_cross_checks_pool_and_coordinator(self):
        checker = (SKILL / "scripts" / "check_task_dag.py").read_text(encoding="utf-8")
        for phrase in ("check_availability", "coordinator_capable", "resume_at"):
            with self.subTest(phrase=phrase):
                self.assertIn(phrase, checker)


if __name__ == "__main__":
    unittest.main()
