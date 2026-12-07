"""플러그인 마켓플레이스 계약(#82). 플러그인 사본은 원본과 같고, 매니페스트끼리 이름이 맞고, 심링크가 없다."""

import json
import subprocess
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "scripts" / "dev" / "build-plugins.py"
MARKET = ROOT / ".claude-plugin" / "marketplace.json"


class PluginContractTests(unittest.TestCase):
    def test_plugin_copies_match_their_sources(self):
        proc = subprocess.run(
            [sys.executable, str(BUILD), "--check"], capture_output=True, text=True
        )
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)

    def test_marketplace_entries_match_plugin_manifests(self):
        market = json.loads(MARKET.read_text(encoding="utf-8"))
        names = [p["name"] for p in market["plugins"]]
        self.assertEqual(names, ["skills", "review", "toolbox"])
        self.assertEqual(market["renames"], {"yd-skills": "skills", "yd-skills-personal": "toolbox"})
        for entry in market["plugins"]:
            root = (ROOT / entry["source"]).resolve()
            claude = json.loads(
                (root / ".claude-plugin" / "plugin.json").read_text(encoding="utf-8")
            )
            self.assertEqual(claude["name"], entry["name"])
            if entry["name"] == "review":
                codex = json.loads((root / ".codex-plugin" / "plugin.json").read_text(encoding="utf-8"))
                self.assertEqual(codex["name"], entry["name"])
                self.assertEqual(codex["skills"], "./skills/")
                self.assertEqual(codex["mcpServers"], "./mcp-codex.json")
            else:
                agy = json.loads((root / ".antigravity-plugin" / "plugin.json").read_text(encoding="utf-8"))
                self.assertEqual(agy["name"], entry["name"])
                self.assertEqual(agy["skills"], "./skills/")
            # version 을 두지 않는다 — Claude 는 커밋 SHA 를 버전으로 써서 커밋마다 갱신을 받는다
            self.assertNotIn("version", claude)

    def test_no_symlinks_inside_plugins(self):
        # codex-cli 0.164.0 의 plugin add 는 심링크를 버린다(2026-10-24 실측)
        for name in ("skills", "review", "toolbox"):
            links = [p for p in (ROOT / "plugins" / name).rglob("*") if p.is_symlink()]
            self.assertEqual(links, [])

    def test_skills_and_toolbox_carry_skills_only(self):
        for name in ("skills", "toolbox"):
            plugin = ROOT / "plugins" / name
            tops = {p.name for p in plugin.iterdir()}
            self.assertLessEqual(
                tops,
                {".claude-plugin", ".antigravity-plugin", "skills", "README.md"},
                plugin,
            )
            self.assertFalse(
                (plugin / "bin").exists()
            )  # claude.ai 는 bin/ 이 있는 플러그인을 거부한다

    def test_review_uses_read_only_github_and_environment_credentials(self):
        root = ROOT / "plugins" / "review"
        claude = json.loads((root / ".mcp.json").read_text(encoding="utf-8"))["mcpServers"]
        codex = json.loads((root / "mcp-codex.json").read_text(encoding="utf-8"))["mcpServers"]
        self.assertEqual(list(claude), ["github-review"])
        self.assertEqual(list(codex), ["github-review"])
        self.assertEqual(claude["github-review"], {
            "type": "http",
            "url": "https://api.githubcopilot.com/mcp/readonly",
            "headers": {
                "Authorization": "Bearer ${GITHUB_MCP_TOKEN}",
                "X-MCP-Toolsets": "pull_requests,issues,actions",
            },
        })
        self.assertEqual(codex["github-review"], {
            "type": "http",
            "url": claude["github-review"]["url"],
            "bearer_token_env_var": "GITHUB_MCP_TOKEN",
            "http_headers": {"X-MCP-Toolsets": "pull_requests,issues,actions"},
        })
        self.assertEqual({p.parent.name for p in (root / "skills").glob("*/SKILL.md")}, {"pr-review", "ci-triage"})
        for skill in (root / "skills").glob("*/SKILL.md"):
            self.assertIn("disable-model-invocation: true", skill.read_text(encoding="utf-8").split("---", 2)[1])
        self.assertFalse((root / "hooks").exists())


if __name__ == "__main__":
    unittest.main()
