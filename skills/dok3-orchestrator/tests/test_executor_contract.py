"""실행기 모델(Hermes ACP·Pi·공통 위임) 계약이 스킬 문서·계약 문서에 남아 있는지 본다.

agents-scaffold#165 에 따라 브리지가 구현한 새 실행기 모델(Hermes ACP, Pi 멀티턴·재개,
`a2a_delegate_to_agent` 공통 위임)을 스킬 계약이 반영했는지 단언한다. 브리지 코드가 아니라
스킬 문서가 이슈에 맞게 갱신됐는지가 목표다.
"""

import unittest
from pathlib import Path

SKILL = Path(__file__).resolve().parents[1]


class ExecutorContract(unittest.TestCase):
    def setUp(self):
        self.skill = (SKILL / "SKILL.md").read_text(encoding="utf-8")
        self.contract = (SKILL / "references" / "a2a-acp-contract.md").read_text(
            encoding="utf-8"
        )
        self.repo_map = (SKILL / "references" / "repo-map.md").read_text(
            encoding="utf-8"
        )

    def test_common_delegation_path_documented(self):
        for text in (self.skill, self.contract):
            for phrase in (
                "a2a_delegate_to_agent",
                "ask-agent",
                "executor",
            ):
                with self.subTest(phrase=phrase):
                    self.assertIn(phrase, text)

    def test_pi_multiturn_session_resume(self):
        for text in (self.skill, self.contract):
            for phrase in (
                "session_name",
                "세션을 이어",
                "recovered",
            ):
                with self.subTest(phrase=phrase):
                    self.assertIn(phrase, text)

    def test_pi_command_env_and_sandbox(self):
        for phrase in (
            "A2A_PI_COMMAND",
            "read-only",
            "workspace-write",
            "read,grep,find,ls",
        ):
            with self.subTest(phrase=phrase):
                self.assertIn(phrase, self.contract)

    def test_hermes_acp_resident_pool(self):
        for text in (self.skill, self.contract):
            for phrase in ("hermes acp --accept-hooks", "acp"):
                with self.subTest(phrase=phrase):
                    self.assertIn(phrase, text)

    def test_bridge_rename_reflected(self):
        # 옛 이름(a2a-acp-bridge → dok3-orchestrator)이 새 이름(dok3orchestrator, #63)으로 리네임됐는지.
        for text in (self.skill, self.contract, self.repo_map):
            self.assertIn("dok3orchestrator", text)
        # 빌드 경로는 계약 문서와 repo-map 에만 있다(SKILL.md 는 실행 경로를 안 쓴다).
        for text in (self.contract, self.repo_map):
            self.assertIn("./cmd/dok3orchestrator", text)
            self.assertNotIn("cmd/dok3-orchestrator", text)

    def test_pi_sandbox_mutation_needs_workspace_write(self):
        for text in (self.skill, self.contract):
            for phrase in ("workspace-write", "acceptEdits"):
                with self.subTest(phrase=phrase):
                    self.assertIn(phrase, text)


if __name__ == "__main__":
    unittest.main()
