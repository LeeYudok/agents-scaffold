"""플러그인 마켓플레이스 계약(#82). 플러그인 사본은 원본과 같고, 매니페스트끼리 이름이 맞고, 심링크가 없다."""

import json
import shutil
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
            agy = json.loads((root / ".antigravity-plugin" / "plugin.json").read_text(encoding="utf-8"))
            self.assertEqual(agy["name"], entry["name"])
            self.assertEqual(agy["skills"], "./skills/")
            self.assertRegex(agy["version"], r"^\d+\.\d+\.\d+$")
            package = json.loads((root / "package.json").read_text(encoding="utf-8"))
            self.assertEqual(package["name"], f"@agents-scaffold/{entry['name']}")
            self.assertEqual(package["main"], "index.js")
            self.assertEqual(package["pi"]["skills"], ["./skills"])
            if entry["name"] == "review":
                codex = json.loads((root / ".codex-plugin" / "plugin.json").read_text(encoding="utf-8"))
                self.assertEqual(codex["name"], entry["name"])
                self.assertEqual(codex["skills"], "./skills/")
                self.assertEqual(codex["mcpServers"], "./mcp-codex.json")
                self.assertEqual(package["pi"]["extensions"], ["./extensions/review.js"])
            else:
                self.assertNotIn("extensions", package["pi"])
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
                {".claude-plugin", ".antigravity-plugin", "skills", "README.md", "index.js", "package.json"},
                plugin,
            )
            self.assertFalse(
                (plugin / "bin").exists()
            )  # claude.ai 는 bin/ 이 있는 플러그인을 거부한다

    def test_review_uses_read_only_github_and_environment_credentials(self):
        root = ROOT / "plugins" / "review"
        claude = json.loads((root / ".mcp.json").read_text(encoding="utf-8"))["mcpServers"]
        codex = json.loads((root / "mcp-codex.json").read_text(encoding="utf-8"))["mcpServers"]
        agy = json.loads((root / "mcp_config.json").read_text(encoding="utf-8"))["mcpServers"]
        self.assertEqual(list(claude), ["github-review"])
        self.assertEqual(list(codex), ["github-review"])
        self.assertEqual(list(agy), ["github-review"])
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
        self.assertEqual(agy["github-review"]["url"], claude["github-review"]["url"])
        self.assertEqual(agy["github-review"]["headers"], claude["github-review"]["headers"])
        self.assertEqual([variable["name"] for variable in agy["github-review"]["variables"]], ["GITHUB_MCP_TOKEN"])
        self.assertEqual({p.parent.name for p in (root / "skills").glob("*/SKILL.md")}, {"pr-review", "ci-triage"})
        for skill in (root / "skills").glob("*/SKILL.md"):
            self.assertIn("disable-model-invocation: true", skill.read_text(encoding="utf-8").split("---", 2)[1])
        self.assertFalse((root / "hooks").exists())

    @unittest.skipUnless(shutil.which("bun"), "Bun is not installed")
    def test_opencode_entrypoints_register_package_skills_and_review_mcp(self):
        script = """
        const counts = {};
        const servers = {};
        const commands = [];
        const prompts = [];
        delete process.env.GITHUB_MCP_TOKEN;
        for (const name of ["skills", "review", "toolbox"]) {
          const { default: entry } = await import(`./plugins/${name}/index.js`);
          const skills = [];
          await entry.setup({
            skill: { transform: fn => fn({ list: () => [], add: skill => skills.push(skill) }) },
            mcp: { transform: fn => fn({ get: () => undefined, set: (key, value) => servers[key] = value }) },
            command: { transform: fn => fn({ add: command => commands.push(command) }) },
            session: { prompt: request => prompts.push(request) },
          });
          counts[name] = skills.map(({ name, autoinvoke }) => ({ name, autoinvoke }));
        }
        await commands.find(item => item.name === "agents-scaffold-pr-review").execute({
          sessionID: "test", delivery: "queue", prompt: { text: "owner/repo#42" },
        });
        const { default: piReview } = await import("./plugins/review/extensions/review.js");
        const piServers = {};
        const pi = { registerMcpServer: (name, value) => piServers[name] = value };
        piReview(pi);
        const piDisabled = piServers["github-review"];
        process.env.GITHUB_MCP_TOKEN = "test-fixture";
        piReview(pi);
        console.log(JSON.stringify({
          counts, servers, commands: commands.map(item => item.name), prompts, piServers, piDisabled,
        }));
        """
        proc = subprocess.run(["bun", "-e", script], cwd=ROOT, capture_output=True, text=True)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        result = json.loads(proc.stdout)
        for name, actual in result["counts"].items():
            expected = {p.parent.name for p in (ROOT / "plugins" / name / "skills").glob("*/SKILL.md")}
            self.assertEqual({skill["name"] for skill in actual}, expected)
            if name == "review":
                self.assertTrue(all(not skill["autoinvoke"] for skill in actual))
        self.assertEqual(list(result["servers"]), ["github-review"])
        self.assertEqual(set(result["commands"]), {"agents-scaffold-pr-review", "agents-scaffold-ci-triage"})
        server = result["servers"]["github-review"]
        self.assertTrue(server["disabled"])
        self.assertNotIn("Authorization", server["headers"])
        self.assertEqual(result["prompts"][0]["delivery"], "queue")
        self.assertTrue(result["prompts"][0]["text"].endswith("owner/repo#42"))
        self.assertFalse(result["piDisabled"]["enabled"])
        self.assertTrue(result["piServers"]["github-review"]["enabled"])
        self.assertEqual(result["piServers"]["github-review"]["headers"]["Authorization"], "Bearer test-fixture")


if __name__ == "__main__":
    unittest.main()
