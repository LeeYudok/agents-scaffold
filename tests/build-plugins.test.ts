// 플러그인 마켓플레이스 계약(#82). 플러그인 사본과 스킬 목록은 skills.yaml 과 같고(#234),
// 매니페스트끼리 이름이 맞고, 심링크가 없다.
import { describe, expect, test } from "bun:test";
import { existsSync, lstatSync, readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import {
  ROOT,
  README_END,
  README_START,
  check,
  description,
  loadGroups,
  parseGroups,
  readmeBlock,
} from "../scripts/dev/build-plugins.ts";

const MARKET = join(ROOT, ".claude-plugin", "marketplace.json");
const readJson = (p: string) => JSON.parse(readFileSync(p, "utf8"));

function skillNames(dir: string): Set<string> {
  return new Set(readdirSync(dir).filter((n) => existsSync(join(dir, n, "SKILL.md"))));
}

function symlinksUnder(dir: string): string[] {
  const out: string[] = [];
  for (const n of readdirSync(dir)) {
    const p = join(dir, n);
    const st = lstatSync(p);
    if (st.isSymbolicLink()) out.push(p);
    else if (st.isDirectory()) out.push(...symlinksUnder(p));
  }
  return out;
}

describe("build-plugins", () => {
  test("plugin copies and skill lists match skills.yaml", () => {
    expect(check(loadGroups())).toEqual([]);
  });

  test("a skill added to skills.yaml shows up as list drift", () => {
    const groups = loadGroups();
    groups.set("personal", [...(groups.get("personal") ?? []), "dok3-not-yet-listed"]);
    const errors = check(groups);
    expect(errors.some((e) => e.startsWith("[MANIFEST]"))).toBe(true);
    for (const path of [
      ".claude-plugin/marketplace.json",
      "plugins/toolbox/.claude-plugin/plugin.json",
      "plugins/toolbox/.antigravity-plugin/plugin.json",
      "plugins/toolbox/README.md",
    ]) {
      expect(errors).toContain(`[LIST] ${path} 의 스킬 목록이 skills.yaml 과 다르다 — build-plugins.ts 를 돌린다`);
    }
  });

  test("parseGroups reads groups and skips comments", () => {
    const groups = parseGroups("# head\ncommon:\n  - a  # note\n  - b\n\npersonal:\n  - c\n");
    expect([...groups.entries()]).toEqual([
      ["common", ["a", "b"]],
      ["personal", ["c"]],
    ]);
  });

  test("descriptions and README blocks list every skill in order", () => {
    const groups = parseGroups("common:\n  - x\n  - y\npersonal:\n  - z\n");
    expect(description(groups, "skills")).toBe("agents-scaffold 의 범용 스킬 2개 — x·y. 한국어 전용.");
    expect(readmeBlock(groups, "toolbox")).toBe(
      `${README_START}\n스킬 1개(skills.yaml 그룹 \`personal\`):\n\n- \`z\`\n${README_END}`,
    );
  });

  test("marketplace entries match plugin manifests", () => {
    const market = readJson(MARKET);
    expect(market.plugins.map((p: { name: string }) => p.name)).toEqual(["skills", "review", "toolbox", "context-guard"]);
    expect(market.renames).toEqual({ "yd-skills": "skills", "yd-skills-personal": "toolbox" });
    for (const entry of market.plugins) {
      const root = join(ROOT, entry.source);
      const claude = readJson(join(root, ".claude-plugin", "plugin.json"));
      expect(claude.name).toBe(entry.name);
      // version 을 두지 않는다 — Claude 는 커밋 SHA 를 버전으로 써서 커밋마다 갱신을 받는다
      expect(claude).not.toHaveProperty("version");
      if (entry.name === "context-guard") {
        const agy = readJson(join(root, "plugin.json"));
        expect(agy.name).toBe(entry.name);
        expect(agy.version).toMatch(/^\d+\.\d+\.\d+$/);
        for (const rel of ["hooks.json", "hooks/hooks.json", "rules/AGENTS.md", "scripts/context-guard.ts"]) {
          expect(existsSync(join(root, rel))).toBe(true);
        }
        continue;
      }
      const agy = readJson(join(root, ".antigravity-plugin", "plugin.json"));
      expect(agy.name).toBe(entry.name);
      expect(agy.skills).toBe("./skills/");
      expect(agy.version).toMatch(/^\d+\.\d+\.\d+$/);
      const pkg = readJson(join(root, "package.json"));
      expect(pkg.name).toBe(`@agents-scaffold/${entry.name}`);
      expect(pkg.main).toBe("index.js");
      expect(pkg.pi.skills).toEqual(["./skills"]);
      if (entry.name === "review") {
        const codex = readJson(join(root, ".codex-plugin", "plugin.json"));
        expect(codex.name).toBe(entry.name);
        expect(codex.skills).toBe("./skills/");
        expect(codex.mcpServers).toBe("./mcp-codex.json");
        expect(pkg.pi.extensions).toEqual(["./extensions/review.js"]);
      } else {
        expect(pkg.pi).not.toHaveProperty("extensions");
      }
    }
  });

  test("no symlinks inside plugins", () => {
    // codex-cli 0.164.0 의 plugin add 는 심링크를 버린다(2026-10-24 실측)
    for (const name of ["skills", "review", "toolbox", "context-guard"]) {
      expect(symlinksUnder(join(ROOT, "plugins", name))).toEqual([]);
    }
  });

  test("skills and toolbox carry skills only", () => {
    const allowed = new Set([".claude-plugin", ".antigravity-plugin", "skills", "README.md", "index.js", "package.json"]);
    for (const name of ["skills", "toolbox"]) {
      const plugin = join(ROOT, "plugins", name);
      for (const top of readdirSync(plugin)) expect(allowed.has(top) ? top : `${name}/${top}`).toBe(top);
      // claude.ai 는 bin/ 이 있는 플러그인을 거부한다
      expect(existsSync(join(plugin, "bin"))).toBe(false);
    }
  });

  test("review uses read-only GitHub and environment credentials", () => {
    const root = join(ROOT, "plugins", "review");
    const claude = readJson(join(root, ".mcp.json")).mcpServers;
    const codex = readJson(join(root, "mcp-codex.json")).mcpServers;
    const agy = readJson(join(root, "mcp_config.json")).mcpServers;
    expect(Object.keys(claude)).toEqual(["github-review"]);
    expect(Object.keys(codex)).toEqual(["github-review"]);
    expect(Object.keys(agy)).toEqual(["github-review"]);
    expect(claude["github-review"]).toEqual({
      type: "http",
      url: "https://api.githubcopilot.com/mcp/readonly",
      headers: {
        Authorization: "Bearer ${GITHUB_MCP_TOKEN}",
        "X-MCP-Toolsets": "pull_requests,issues,actions",
      },
    });
    expect(codex["github-review"]).toEqual({
      type: "http",
      url: claude["github-review"].url,
      bearer_token_env_var: "GITHUB_MCP_TOKEN",
      http_headers: { "X-MCP-Toolsets": "pull_requests,issues,actions" },
    });
    expect(agy["github-review"].url).toBe(claude["github-review"].url);
    expect(agy["github-review"].headers).toEqual(claude["github-review"].headers);
    expect(agy["github-review"].variables.map((v: { name: string }) => v.name)).toEqual(["GITHUB_MCP_TOKEN"]);
    const skills = join(root, "skills");
    expect(skillNames(skills)).toEqual(new Set(["pr-review", "ci-triage"]));
    for (const n of skillNames(skills)) {
      const front = readFileSync(join(skills, n, "SKILL.md"), "utf8").split("---", 3)[1];
      expect(front).toContain("disable-model-invocation: true");
    }
    expect(existsSync(join(root, "hooks"))).toBe(false);
  });

  test("OpenCode entrypoints register package skills and review MCP", async () => {
    const counts: Record<string, { name: string; autoinvoke: boolean }[]> = {};
    const servers: Record<string, any> = {};
    const commands: any[] = [];
    const prompts: any[] = [];
    const saved = process.env.GITHUB_MCP_TOKEN;
    delete process.env.GITHUB_MCP_TOKEN;
    try {
      for (const name of ["skills", "review", "toolbox"]) {
        const { default: entry } = await import(join(ROOT, "plugins", name, "index.js"));
        const skills: any[] = [];
        await entry.setup({
          skill: { transform: (fn: any) => fn({ list: () => [], add: (s: any) => skills.push(s) }) },
          mcp: { transform: (fn: any) => fn({ get: () => undefined, set: (k: string, v: any) => (servers[k] = v) }) },
          command: { transform: (fn: any) => fn({ add: (c: any) => commands.push(c) }) },
          session: { prompt: (r: any) => prompts.push(r) },
        });
        counts[name] = skills.map(({ name, autoinvoke }) => ({ name, autoinvoke }));
      }
      await commands
        .find((c) => c.name === "agents-scaffold-pr-review")
        .execute({ sessionID: "test", delivery: "queue", prompt: { text: "owner/repo#42" } });
      const { default: piReview } = await import(join(ROOT, "plugins", "review", "extensions", "review.js"));
      const piServers: Record<string, any> = {};
      const pi = { registerMcpServer: (n: string, v: any) => (piServers[n] = v) };
      piReview(pi);
      const piDisabled = piServers["github-review"];
      process.env.GITHUB_MCP_TOKEN = "test-fixture";
      piReview(pi);

      for (const [name, actual] of Object.entries(counts)) {
        expect(new Set(actual.map((s) => s.name))).toEqual(skillNames(join(ROOT, "plugins", name, "skills")));
        if (name === "review") expect(actual.every((s) => !s.autoinvoke)).toBe(true);
      }
      expect(Object.keys(servers)).toEqual(["github-review"]);
      expect(new Set(commands.map((c) => c.name))).toEqual(
        new Set(["agents-scaffold-pr-review", "agents-scaffold-ci-triage"]),
      );
      const server = servers["github-review"];
      expect(server.disabled).toBe(true);
      expect(server.headers).not.toHaveProperty("Authorization");
      expect(prompts[0].delivery).toBe("queue");
      expect(prompts[0].text.endsWith("owner/repo#42")).toBe(true);
      expect(piDisabled.enabled).toBe(false);
      expect(piServers["github-review"].enabled).toBe(true);
      expect(piServers["github-review"].headers.Authorization).toBe("Bearer test-fixture");
    } finally {
      if (saved === undefined) delete process.env.GITHUB_MCP_TOKEN;
      else process.env.GITHUB_MCP_TOKEN = saved;
    }
  });
});
