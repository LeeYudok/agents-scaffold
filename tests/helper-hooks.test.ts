// 보조 훅(cc-check·observe-lite·stop-memory-remind) 유닛테스트 (#37, #239).
// 실행: bun test tests/helper-hooks.test.ts
import { afterEach, describe, expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { THRESHOLD, checkFile } from "../.claude/hooks/cc-check.ts";
import { record, redact } from "../.claude/hooks/observe-lite.ts";
import { pyDumps } from "../.claude/hooks/pyjson.ts";
import { main as stopMain, sessionId } from "../.claude/hooks/stop-memory-remind.ts";

const REPO_ROOT = join(import.meta.dir, "..");
const HOOKS = join(REPO_ROOT, ".claude", "hooks");
const dirs: string[] = [];
const tempDir = () => {
  const d = mkdtempSync(join(tmpdir(), "helper-hooks-"));
  dirs.push(d);
  return d;
};
afterEach(() => {
  for (const d of dirs.splice(0)) rmSync(d, { recursive: true, force: true });
});

/** CLAUDE_PROJECT_DIR 를 d 로 두고 f 를 실행한다. */
function inProject<T>(d: string, f: () => T): T {
  const saved = process.env.CLAUDE_PROJECT_DIR;
  process.env.CLAUDE_PROJECT_DIR = d;
  try {
    return f();
  } finally {
    if (saved === undefined) delete process.env.CLAUDE_PROJECT_DIR;
    else process.env.CLAUDE_PROJECT_DIR = saved;
  }
}

function checkSource(source: string, suffix = ".py"): string[] {
  const d = tempDir();
  const path = `target${suffix}`;
  writeFileSync(join(d, path), source);
  return inProject(d, () => checkFile(path));
}

function pyFuncWithBranches(name: string, n: number): string {
  const body = Array.from({ length: n }, (_, i) => `    if x > ${i}:\n        x += 1`).join("\n");
  return `def ${name}(x):\n${body}\n    return x\n`;
}

describe("cc-check", () => {
  test("at threshold, no warning", () => {
    expect(checkSource(pyFuncWithBranches("ok", THRESHOLD))).toEqual([]);
  });

  test("over threshold warns with name and CC", () => {
    const w = checkSource(pyFuncWithBranches("busy", THRESHOLD + 1));
    expect(w.length).toBe(1);
    expect(w[0]).toContain("busy()");
    expect(w[0]).toContain(`CC~${THRESHOLD + 1}`);
  });

  test("branches inside strings are not counted", () => {
    const lines = Array.from({ length: 30 }, () => '    s = "if while for && || case"');
    expect(checkSource(`def quiet():\n${lines.join("\n")}\n    return s\n`)).toEqual([]);
  });

  test("function boundaries scope the count", () => {
    // 두 함수에 임계값 절반씩 — 합치면 초과지만 각각은 미만이어야 경고 없음
    const half = Math.floor(THRESHOLD / 2) + 1;
    expect(checkSource(pyFuncWithBranches("first", half) + pyFuncWithBranches("second", half))).toEqual([]);
  });

  test("unsupported extension returns empty", () => {
    expect(checkSource("if if if", ".md")).toEqual([]);
  });

  test("missing file returns empty", () => {
    expect(inProject(tmpdir(), () => checkFile("no-such-file.py"))).toEqual([]);
  });

  test("TS function over threshold warns", () => {
    const cond = Array.from({ length: THRESHOLD + 2 }, (_, i) => String(i)).join(" && x");
    const w = checkSource(`function tsBusy(x) {\n  if (${cond}) { return 1; }\n}\n`, ".ts");
    expect(w.length).toBe(1);
    expect(w[0]).toContain("tsBusy()");
  });

  test("Go function over threshold warns", () => {
    const body = Array.from({ length: THRESHOLD + 1 }, (_, i) => `\tif x > ${i} { x++ }`).join("\n");
    const w = checkSource(`func goBusy(x int) int {\n${body}\n\treturn x\n}\n`, ".go");
    expect(w.length).toBe(1);
    expect(w[0]).toContain("goBusy()");
  });

  test("non-ASCII names are word characters, like Python re", () => {
    // `const 화 = ...` 는 새 함수 경계다 — 앞 함수의 분기 수에 ?? 가 더해지면 안 된다
    const cond = Array.from({ length: THRESHOLD + 1 }, (_, i) => String(i)).join(" && x");
    const src = `function a(x) {\n  if (${cond}) { return 1; }\n}\nconst 화 = async (y) => { return y ?? 1 };\n`;
    expect(checkSource(src, ".ts")).toEqual([`  a() CC~${THRESHOLD + 1} (L1)`]);
    // 한글 바로 뒤의 if 는 단어 경계가 아니다
    expect(checkSource(`function b() {\n${"  한if(x);\n".repeat(THRESHOLD + 1)}}\n`, ".ts")).toEqual([]);
  });

  test("hook files pass their own threshold", () => {
    // 자기 자신의 함수가 전부 임계값 이하 — 아니라면 이 훅부터 리팩토링 대상
    for (const name of ["cc-check.ts", "observe-lite.ts", "stop-memory-remind.ts", "pyjson.ts"]) {
      const d = tempDir();
      copyFileSync(join(HOOKS, name), join(d, name));
      expect({ name, warnings: inProject(d, () => checkFile(name)) }).toEqual({ name, warnings: [] });
    }
  });

  test("only fires on git commit and reports staged files", () => {
    const d = tempDir();
    spawnSync("git", ["init", "-q", d]);
    writeFileSync(join(d, "busy.py"), pyFuncWithBranches("busy", THRESHOLD + 1));
    spawnSync("git", ["-C", d, "add", "busy.py"]);
    const run = (input: string) =>
      spawnSync("bun", [join(HOOKS, "cc-check.ts")], { input, encoding: "utf8", env: { ...process.env, CLAUDE_PROJECT_DIR: d } });
    expect(run('{"tool_input": {"command": "git status"}}').stdout).toBe("");
    const out = JSON.parse(run('{"tool_input": {"command": "git commit -m x"}}').stdout);
    expect(out.hookSpecificOutput.hookEventName).toBe("PostToolUse");
    expect(out.hookSpecificOutput.additionalContext).toContain("[busy.py]");
  });
});

describe("observe-lite", () => {
  test("redacts URL credentials and key=value secrets", () => {
    expect(redact("psql postgres://user:pw@db/x")).toBe("psql postgres://[REDACTED]@db/x");
    expect(redact("api_key=SECRETSECRET123 ok")).toBe("api_key=[REDACTED] ok");
    expect(redact('-H "Authorization: Bearer abcdefgh12345678"')).toBe('-H "Authorization: Bearer [REDACTED]"');
    expect(redact("TOKEN: short")).toBe("TOKEN: short"); // 8자 미만은 남긴다
  });

  test("records a compact line per call", () => {
    const now = new Date(2026, 11, 8, 9, 5, 7);
    const bash = record('{"session_id": "s1", "tool_name": "Bash", "tool_input": {"command": "ls 한글"}}', now);
    expect(bash).toEqual({ sid: "s1", line: '{"ts": "2026-12-08 09:05:07", "tool": "Bash", "summary": "ls 한글", "err": false}' });
    const edit = record('{"tool_name": "Edit", "tool_input": {"file_path": "/w/a.py"}, "tool_response": {"is_error": true}}', now);
    expect(edit?.sid).toBe("nosession");
    expect(edit?.line).toContain('"summary": "/w/a.py", "err": true');
    expect(record("not json", now)).toBeNull();
  });

  test("truncates session id and summary by code point", () => {
    const sid = "가".repeat(40);
    const cmd = "나".repeat(250);
    const rec = record(JSON.stringify({ session_id: sid, tool_name: "Bash", tool_input: { command: cmd } }));
    expect(rec?.sid).toBe("가".repeat(32));
    expect(JSON.parse(rec!.line).summary).toBe("나".repeat(200));
  });

  test("the shell hook appends to the session log", () => {
    const d = tempDir();
    const input = '{"session_id": "s9", "tool_name": "Bash", "tool_input": {"command": "go test ./..."}}';
    for (let i = 0; i < 2; i++) {
      spawnSync("bash", [join(HOOKS, "observe-lite.sh")], { input, env: { ...process.env, CLAUDE_PROJECT_DIR: d } });
    }
    const log = readFileSync(join(d, ".claude", "memory", "observations", "s9.jsonl"), "utf8").trim().split("\n");
    expect(log.length).toBe(2);
    expect(JSON.parse(log[0]).summary).toBe("go test ./...");
  });
});

describe("stop-memory-remind", () => {
  test("session id follows the Python extraction", () => {
    expect(sessionId('{"session_id": "abc"}')).toBe("abc");
    expect(sessionId('{"session_id": ""}')).toBe("nosession");
    expect(sessionId("{}")).toBe("nosession");
    expect(sessionId("not json")).toBe("nosession");
    expect(sessionId('{"session_id": null}')).toBe("None");
  });

  test("reminds once per session, ASCII-escaped like json.dumps", () => {
    const d = tempDir();
    const marker = (sid: string) => join(d, `memsync_${sid}`);
    const first = stopMain('{"session_id": "s1"}', { CLAUDE_PROJECT_DIR: d }, marker);
    expect(first.startsWith('{"decision": "block", "reason": "\\uc138\\uc158')).toBe(true);
    expect(JSON.parse(first).reason).not.toContain("instinct-lite");
    expect(stopMain('{"session_id": "s1"}', { CLAUDE_PROJECT_DIR: d }, marker)).toBe("");
  });

  test("asks for instinct extraction when the observation log is long", () => {
    const d = tempDir();
    const obs = join(d, ".claude", "memory", "observations");
    mkdirSync(obs, { recursive: true });
    writeFileSync(join(obs, "s2.jsonl"), "x\n".repeat(20));
    const out = stopMain('{"session_id": "s2"}', { CLAUDE_PROJECT_DIR: d }, (sid) => join(d, `m_${sid}`));
    expect(JSON.parse(out).reason).toContain(`관찰 로그 ${d}/.claude/memory/observations/s2.jsonl`);
  });

  test("the shell hook runs the TS body", () => {
    const sid = `t-${process.pid}-${Date.now()}`;
    const flag = join("/tmp", `claude_memsync_${sid}`);
    try {
      const run = () =>
        spawnSync("bash", [join(HOOKS, "stop-memory-remind.sh")], { input: `{"session_id": "${sid}"}`, encoding: "utf8" });
      expect(JSON.parse(run().stdout).decision).toBe("block");
      expect(existsSync(flag)).toBe(true);
      expect(run().stdout).toBe("");
    } finally {
      rmSync(flag, { force: true });
    }
  });
});

describe("pyjson", () => {
  test("matches json.dumps separators and ensure_ascii", () => {
    expect(pyDumps({ a: [1, "é"], b: { c: null, d: true } })).toBe('{"a": [1, "é"], "b": {"c": null, "d": true}}');
    expect(pyDumps({ k: "한—" }, true)).toBe('{"k": "\\ud55c\\u2014"}');
  });
});
