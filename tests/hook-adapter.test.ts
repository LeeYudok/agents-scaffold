// hook-adapter.ts 유닛테스트 (#65, #237).
// 입력 예시는 2026-10-04 실측 페이로드(codex-cli 0.160.0, agy 1.2.16)에서 가져왔다.
// 실행: bun test tests/hook-adapter.test.ts
import { describe, expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, relative } from "node:path";
import {
  NeutralError,
  claudeToNeutral,
  neutralToClaude,
  normalize,
  pyDumps,
  stopReply,
} from "../.claude/hooks/hook-adapter.ts";

const REPO_ROOT = join(import.meta.dir, "..");
const ADAPTER = join(REPO_ROOT, ".claude", "hooks", "hook-adapter.ts");

const SETTINGS = {
  hooks: {
    PreToolUse: [{ matcher: "Bash", hooks: [{ type: "command", command: "gate.sh" }] }],
    PostToolUse: [
      { matcher: "Edit|Write", hooks: [{ type: "command", command: "fmt.sh", timeout: 15 }] },
      { matcher: "Bash", hooks: [{ type: "command", command: "notify.sh" }] },
    ],
    PreCompact: [{ hooks: [{ type: "prompt", prompt: "save state" }] }],
    SessionStart: [{ matcher: "compact", hooks: [{ type: "command", command: "compact.sh" }] }],
    Stop: [{ hooks: [{ type: "command", command: "stop.sh" }] }],
  },
};

function tempDir(): string {
  return mkdtempSync(join(tmpdir(), "hook-adapter-"));
}

function runAdapter(args: string[], opts: { input?: string; cwd?: string } = {}) {
  const done = spawnSync("bun", [ADAPTER, ...args], { encoding: "utf8", input: opts.input ?? "", cwd: opts.cwd });
  return { code: done.status, stdout: done.stdout ?? "", stderr: done.stderr ?? "" };
}

function emit(harness: string): any {
  const dir = tempDir();
  try {
    const path = join(dir, "settings.json");
    writeFileSync(path, JSON.stringify(SETTINGS));
    const done = runAdapter(["emit", harness, path]);
    expect(done.code).toBe(0);
    return JSON.parse(done.stdout);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

const load = (path: string) => JSON.parse(readFileSync(path, "utf8"));
const real = (p: string) => realpathSync(p);

describe("emit", () => {
  test("non-tool event with matcher is not carried over", () => {
    // SessionStart "compact" 가 matcher 없이 옮겨지면 Codex 의 모든 세션 시작에 붙는다 (#72)
    for (const [harness, key] of [["codex", "hooks"], ["agy", "agents-scaffold"]] as const) {
      const doc = emit(harness);
      expect(doc[key]).not.toHaveProperty("SessionStart");
      expect(JSON.stringify(doc)).not.toContain("compact.sh");
    }
  });

  test("codex maps tools and skips gate and prompt hooks", () => {
    const hooks = emit("codex").hooks;
    expect(Object.keys(hooks).sort()).toEqual(["PostToolUse", "Stop"]);
    expect(hooks.PostToolUse.map((g: any) => g.matcher)).toEqual(["apply_patch", "Bash"]);
    expect(hooks.Stop[0]).not.toHaveProperty("matcher");
    const cmd = hooks.PostToolUse[0].hooks[0].command;
    expect(cmd.startsWith("bun ")).toBe(true);
    expect(cmd).toContain(`hook-adapter.ts" run codex PostToolUse 'Edit|Write' 'fmt.sh'`);
    expect(hooks.PostToolUse[0].hooks[0].timeout).toBe(20);
  });

  test("agy uses named definition and handler arrays", () => {
    const doc = emit("agy");
    expect(Object.keys(doc)).toEqual(["agents-scaffold"]);
    const hooks = doc["agents-scaffold"];
    expect(Object.keys(hooks).sort()).toEqual(["PostToolUse", "Stop"]);
    expect(hooks.PostToolUse[0].matcher).toContain("write_to_file");
    expect(hooks.PostToolUse[1].matcher).toBe("run_command");
    // Stop 은 matcher 없는 핸들러 배열
    expect(hooks.Stop[0].type).toBe("command");
    expect(hooks.Stop[0].command).toContain("|| echo ..)");
  });
});

describe("normalize", () => {
  test("codex apply_patch splits files", () => {
    const payload = {
      session_id: "s1",
      cwd: "/w",
      tool_name: "apply_patch",
      tool_input: {
        command: "*** Begin Patch\n*** Add File: /w/a.py\n+x\n*** Update File: b/c.ts\n*** Move to: b/d.ts\n*** End Patch",
      },
    };
    const calls = normalize("codex", "PostToolUse", payload, "/w") as any[];
    expect(calls.map((c) => c.tool_input.file_path)).toEqual(["/w/a.py", "/w/b/c.ts", "/w/b/d.ts"]);
    // a new file is a Write (Write-only hooks must see it), updates and moves are Edits
    expect(calls.map((c) => c.tool_name)).toEqual(["Write", "Edit", "Edit"]);
    expect(calls.every((c) => c.session_id === "s1")).toBe(true);
  });

  test("codex Bash passes through", () => {
    const payload = { session_id: "s1", tool_name: "Bash", tool_input: { command: "pytest" }, tool_response: "1 passed" };
    expect(normalize("codex", "PostToolUse", payload, "/w")).toEqual([payload]);
  });

  test("agy tools become Claude tools", () => {
    const call = (name: string, args: Record<string, string>) => ({
      conversationId: "c1",
      workspacePaths: ["/w"],
      toolCall: { name, args },
    });
    const write = normalize("agy", "PostToolUse", call("write_to_file", { TargetFile: "/w/x.py" }), "/w")[0] as any;
    expect([write.tool_name, write.tool_input.file_path, write.session_id]).toEqual(["Write", "/w/x.py", "c1"]);
    const edit = normalize("agy", "PostToolUse", call("replace_file_content", { TargetFile: "y.py" }), "/w")[0] as any;
    expect([edit.tool_name, edit.tool_input.file_path]).toEqual(["Edit", "/w/y.py"]);
    const bash = normalize("agy", "PostToolUse", call("run_command", { CommandLine: "go test ./..." }), "/w")[0] as any;
    expect([bash.tool_name, bash.tool_input.command]).toEqual(["Bash", "go test ./..."]);
    const stop = normalize("agy", "Stop", { conversationId: "c1" }, "/w")[0] as any;
    expect([stop.session_id, stop.stop_hook_active]).toEqual(["c1", false]);
  });

  test("hook input uses Python json.dumps separators", () => {
    expect(pyDumps({ a: [1, "é"], b: { c: null } })).toBe('{"a": [1, "é"], "b": {"c": null}}');
  });
});

describe("stopReply", () => {
  test("block is translated per harness", () => {
    const out = JSON.stringify({ decision: "block", reason: "save memory" });
    expect(stopReply("codex", out, "", 0)).toEqual({ decision: "block", reason: "save memory" });
    expect(stopReply("agy", out, "", 0)).toEqual({ decision: "continue", reason: "save memory" });
  });

  test("exit 2 with stderr and no request", () => {
    expect(stopReply("agy", "", "why\n", 2)).toEqual({ decision: "continue", reason: "why" });
    expect(stopReply("codex", "", "", 0)).toBeNull();
  });
});

describe("run", () => {
  test("runs Claude command with Claude payload in project root", () => {
    const root = tempDir();
    try {
      const dump = join(root, "dump.json");
      const cmd = `cat > "${dump}"; echo "$CLAUDE_PROJECT_DIR|$(pwd)" > "${dump}.env"`;
      const payload = {
        conversationId: "c9",
        workspacePaths: [root],
        toolCall: { name: "write_to_file", args: { TargetFile: join(root, "f.py") } },
      };
      const done = runAdapter(["run", "agy", "PostToolUse", "Edit|Write", cmd], { input: JSON.stringify(payload), cwd: "/" });
      expect(done.code).toBe(0);
      const seen = load(dump);
      expect([seen.tool_name, seen.session_id]).toEqual(["Write", "c9"]);
      const [projectDir, cwd] = readFileSync(`${dump}.env`, "utf8").trim().split("|");
      expect(projectDir).toBe(root);
      expect(real(cwd)).toBe(real(root));
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("codex project dir follows session cwd, not command workdir", () => {
    // codex 0.166.0: 툴 훅 입력의 cwd 는 명령 workdir(다른 레포일 수 있음), 훅 프로세스 cwd 는 세션 cwd (#90)
    const root = tempDir();
    const other = tempDir();
    try {
      for (const d of [root, other]) spawnSync("git", ["init", "-q", d]);
      const dump = join(root, "dir.txt");
      const payload = { session_id: "s1", cwd: other, tool_name: "Bash", tool_input: { command: "ls" }, tool_response: "" };
      const done = runAdapter(["run", "codex", "PostToolUse", "Bash", `echo "$CLAUDE_PROJECT_DIR" > "${dump}"`], {
        input: JSON.stringify(payload),
        cwd: root,
      });
      expect(done.code).toBe(0);
      expect(real(readFileSync(dump, "utf8").trim())).toBe(real(root));
    } finally {
      rmSync(root, { recursive: true, force: true });
      rmSync(other, { recursive: true, force: true });
    }
  });

  test("codex falls back to payload cwd outside a repo", () => {
    const root = tempDir();
    const outside = tempDir();
    try {
      spawnSync("git", ["init", "-q", root]);
      const dump = join(root, "dir.txt");
      const payload = { session_id: "s1", cwd: root, tool_name: "Bash", tool_input: { command: "ls" }, tool_response: "" };
      const done = runAdapter(["run", "codex", "PostToolUse", "Bash", `echo "$CLAUDE_PROJECT_DIR" > "${dump}"`], {
        input: JSON.stringify(payload),
        cwd: outside,
      });
      expect(done.code).toBe(0);
      expect(real(readFileSync(dump, "utf8").trim())).toBe(real(root));
    } finally {
      rmSync(root, { recursive: true, force: true });
      rmSync(outside, { recursive: true, force: true });
    }
  });

  test("matcher filters on Claude tool name", () => {
    const root = tempDir();
    try {
      const dump = join(root, "dump.json");
      const payload = { conversationId: "c9", workspacePaths: [root], toolCall: { name: "run_command", args: { CommandLine: "ls" } } };
      const done = runAdapter(["run", "agy", "PostToolUse", "Edit|Write", `cat > "${dump}"`], { input: JSON.stringify(payload) });
      expect(done.code).toBe(0);
      expect(existsSync(dump)).toBe(false);
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });

  test("codex forwards stdout and exit code for other events", () => {
    const cmd = `echo '{"decision":"block","reason":"no"}'; exit 2`;
    const done = runAdapter(["run", "codex", "UserPromptSubmit", "", cmd], { input: JSON.stringify({ session_id: "s", cwd: "/" }) });
    expect(done.code).toBe(2);
    expect(JSON.parse(done.stdout)).toEqual({ decision: "block", reason: "no" });
  });

  test("agy test run without output is not reported as passed", () => {
    const hook = join(REPO_ROOT, ".claude", "hooks", "post-test-notify.sh");
    const payload = { conversationId: "c", workspacePaths: ["/"], toolCall: { name: "run_command", args: { CommandLine: "pytest -q" } } };
    const done = runAdapter(["run", "agy", "PostToolUse", "Bash", `bash "${hook}"`], { input: JSON.stringify(payload) });
    expect(done.code).toBe(0);
    expect(done.stderr).not.toContain("passed");
  });

  test("Stop block becomes agy continue", () => {
    const root = tempDir();
    try {
      const cmd = `echo '{"decision":"block","reason":"remember"}'`;
      const done = runAdapter(["run", "agy", "Stop", "", cmd], {
        input: JSON.stringify({ conversationId: "c1", workspacePaths: [root] }),
      });
      expect(done.code).toBe(0);
      expect(JSON.parse(done.stdout)).toEqual({ decision: "continue", reason: "remember" });
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });
});

const NEUTRAL_SOURCE = join(REPO_ROOT, ".agents", "src", "hooks.json");
const CLAUDE_SETTINGS = [
  join(REPO_ROOT, ".claude", "settings.json"),
  join(REPO_ROOT, "presets", "lang", "en", "base", ".claude", "settings.json"),
];

describe("neutral source (#201)", () => {
  test("shipped settings match the neutral source", () => {
    // 원본과 생성물이 어긋나면 안 된다 — settings.json 의 hooks 는 원본에서 다시 만들 수 있어야 한다
    const want = neutralToClaude(load(NEUTRAL_SOURCE));
    for (const path of CLAUDE_SETTINGS) {
      expect({ path: relative(REPO_ROOT, path), hooks: load(path).hooks }).toEqual({ path: relative(REPO_ROOT, path), hooks: want });
      expect(runAdapter(["sync-claude", NEUTRAL_SOURCE, path, "--check"]).code).toBe(0);
    }
  });

  test("import round-trips the shipped settings", () => {
    expect(claudeToNeutral(load(CLAUDE_SETTINGS[0]).hooks)).toEqual(load(NEUTRAL_SOURCE));
  });

  test("codex and agy output is the same from either source", () => {
    for (const harness of ["codex", "agy"]) {
      const a = runAdapter(["emit", harness, NEUTRAL_SOURCE]);
      const b = runAdapter(["emit", harness, CLAUDE_SETTINGS[0]]);
      expect(a.code).toBe(0);
      expect(a.stdout).toBe(b.stdout);
    }
  });

  test("entry fields map to Claude", () => {
    const doc = {
      version: 1,
      hooks: [
        { event: "pre_tool", tools: ["shell"], when: "git commit*", run: "g.sh", timeout: 120, on_failure: "block" },
        { event: "post_tool", matcher: "mcp__.*", command: "/abs/x.sh", claude: { async: true } },
        { event: "session_start", matcher: "compact", run: "c.sh" },
        { event: "PreCompact", claude: { type: "prompt", prompt: "save" }, harnesses: ["claude"] },
        { event: "stop", run: "s.sh", harnesses: ["codex"] },
      ],
    };
    const out: any = neutralToClaude(doc);
    expect(out.PreToolUse).toEqual([
      {
        matcher: "Bash",
        hooks: [
          { type: "command", command: "${CLAUDE_PROJECT_DIR}/g.sh", if: "Bash(git commit*)", timeout: 120, onFailure: "block" },
        ],
      },
    ]);
    expect(out.PostToolUse[0].hooks[0]).toEqual({ type: "command", command: "/abs/x.sh", async: true });
    expect(out.SessionStart[0].matcher).toBe("compact");
    expect(out.PreCompact).toEqual([{ hooks: [{ type: "prompt", prompt: "save" }] }]);
    expect(out).not.toHaveProperty("Stop"); // harnesses 필터
    expect(neutralToClaude(doc, "codex")).toHaveProperty("Stop");
    // 역변환하면 같은 Claude 값이 나온다
    expect(neutralToClaude(claudeToNeutral(out))).toEqual(out);
  });

  test("invalid entries are rejected", () => {
    const bad = [
      { version: 2, hooks: [] },
      { version: 1, hooks: [{ run: "x.sh" }] },
      { version: 1, hooks: [{ event: "stop" }] },
      { version: 1, hooks: [{ event: "stop", run: "a", command: "b" }] },
      { version: 1, hooks: [{ event: "post_tool", tools: ["nope"], run: "a" }] },
      { version: 1, hooks: [{ event: "post_tool", tools: ["edit", "write"], when: "*", run: "a" }] },
    ];
    for (const doc of bad) expect(() => neutralToClaude(doc as any)).toThrow(NeutralError);
  });

  test("sync-claude rewrites only the hooks key", () => {
    const dir = tempDir();
    try {
      const settings = join(dir, "settings.json");
      writeFileSync(settings, JSON.stringify({ permissions: { deny: ["X"] }, hooks: {} }));
      expect(runAdapter(["sync-claude", NEUTRAL_SOURCE, settings, "--check"]).code).toBe(1);
      expect(runAdapter(["sync-claude", NEUTRAL_SOURCE, settings]).code).toBe(0);
      const got = load(settings);
      expect(got.permissions).toEqual({ deny: ["X"] });
      expect(got.hooks).toEqual(neutralToClaude(load(NEUTRAL_SOURCE)));
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("bad source exits 2", () => {
    const dir = tempDir();
    try {
      const path = join(dir, "bad.json");
      writeFileSync(path, JSON.stringify({ version: 1, hooks: [{ event: "stop" }] }));
      const done = runAdapter(["emit", "codex", path]);
      expect(done.code).toBe(2);
      expect(done.stderr).toContain("run or command");
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
