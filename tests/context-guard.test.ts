// context-guard 독립 플러그인 유닛·계약 테스트 (#242).
// 실행: bun test tests/context-guard.test.ts
import { afterEach, describe, expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import {
  DEFAULT_BYTES_PER_TOKEN,
  DEFAULT_CRITICAL_PCT,
  DEFAULT_MAX_TOKENS,
  DEFAULT_WARN_PCT,
  classifyBucket,
  measureTranscript,
  readConfig,
  resetSessionState,
  resolveStatePath,
  run,
  updateDebounceState,
} from "../plugins/context-guard/scripts/context-guard.ts";

const REPO_ROOT = join(import.meta.dir, "..");
const PLUGIN_ROOT = join(REPO_ROOT, "plugins", "context-guard");
const SCRIPT = join(PLUGIN_ROOT, "scripts", "context-guard.ts");

const dirs: string[] = [];
const tempDir = () => {
  const d = mkdtempSync(join(tmpdir(), "context-guard-"));
  dirs.push(d);
  return d;
};

afterEach(() => {
  for (const d of dirs.splice(0)) rmSync(d, { recursive: true, force: true });
});

function writeSizedFile(path: string, bytes: number): void {
  writeFileSync(path, Buffer.alloc(bytes, 0x61));
}

describe("threshold classification and config", () => {
  test("classifies boundary percentages accurately without premature rounding", () => {
    expect(classifyBucket(0, 40, 75)).toBe("none");
    expect(classifyBucket(39.9, 40, 75)).toBe("none");
    expect(classifyBucket(40.0, 40, 75)).toBe("warn");
    expect(classifyBucket(74.9, 40, 75)).toBe("warn");
    expect(classifyBucket(75.0, 40, 75)).toBe("critical");
    expect(classifyBucket(105, 40, 75)).toBe("critical");
  });

  test("reads config from env and falls back on invalid overrides", () => {
    expect(readConfig({})).toEqual({
      maxTokens: DEFAULT_MAX_TOKENS,
      bytesPerToken: DEFAULT_BYTES_PER_TOKEN,
      warnPct: DEFAULT_WARN_PCT,
      criticalPct: DEFAULT_CRITICAL_PCT,
    });
    expect(
      readConfig({
        CONTEXT_GUARD_MAX_TOKENS: "200000",
        CONTEXT_GUARD_BYTES_PER_TOKEN: "2",
        CONTEXT_GUARD_WARN_PCT: "50",
        CONTEXT_GUARD_CRITICAL_PCT: "80",
      }),
    ).toEqual({ maxTokens: 200000, bytesPerToken: 2, warnPct: 50, criticalPct: 80 });
    // criticalPct <= warnPct 이면 기본 임계치로 폴백
    const invalid = readConfig({ CONTEXT_GUARD_WARN_PCT: "80", CONTEXT_GUARD_CRITICAL_PCT: "70" });
    expect(invalid.warnPct).toBe(DEFAULT_WARN_PCT);
    expect(invalid.criticalPct).toBe(DEFAULT_CRITICAL_PCT);
  });

  test("measureTranscript computes tokens and percentage from file size", () => {
    const d = tempDir();
    const transcript = join(d, "transcript.jsonl");
    writeSizedFile(transcript, 4000);
    const m = measureTranscript(transcript, { maxTokens: 2000, bytesPerToken: 4, warnPct: 40, criticalPct: 75 });
    expect(m).toEqual({ sizeBytes: 4000, estimatedTokens: 1000, rawPct: 50, displayPct: 50 });
    expect(measureTranscript(join(d, "missing.jsonl"), readConfig({}))).toBeNull();
  });
});

describe("debounce state file", () => {
  test("notifies once per bucket, upgrades to critical, and resets when size drops", () => {
    const d = tempDir();
    const statePath = join(d, "scratch", ".hook_state.json");

    expect(updateDebounceState(statePath, "s1", "warn", 1000, 100)).toBe(true);
    expect(updateDebounceState(statePath, "s1", "warn", 1200, 200)).toBe(false);
    expect(updateDebounceState(statePath, "s1", "critical", 2000, 300)).toBe(true);
    expect(updateDebounceState(statePath, "s1", "critical", 2200, 400)).toBe(false);
    // 다른 세션은 독립 추적
    expect(updateDebounceState(statePath, "s2", "warn", 1000, 450)).toBe(true);

    // 컴팩트 후 40% 미만으로 축소되면 상태가 초기화되어 재상승 시 다시 알림
    expect(updateDebounceState(statePath, "s1", "none", 200, 500)).toBe(false);
    expect(updateDebounceState(statePath, "s1", "warn", 1000, 600)).toBe(true);
  });

  test("recovers fail-open from corrupted state file", () => {
    const d = tempDir();
    const statePath = join(d, "broken.json");
    writeFileSync(statePath, "{not valid json");
    expect(updateDebounceState(statePath, "s1", "warn", 1000, 100)).toBe(true);
    const saved = JSON.parse(readFileSync(statePath, "utf8"));
    expect(saved.sessions.s1.notifiedBuckets).toEqual(["warn"]);
  });

  test("resetSessionState clears only target session", () => {
    const d = tempDir();
    const statePath = join(d, "state.json");
    updateDebounceState(statePath, "s1", "warn", 1000, 100);
    updateDebounceState(statePath, "s2", "warn", 1000, 100);
    resetSessionState(statePath, "s1", 200);
    expect(updateDebounceState(statePath, "s1", "warn", 1000, 300)).toBe(true);
    expect(updateDebounceState(statePath, "s2", "warn", 1000, 300)).toBe(false);
  });
});

describe("AGY PreInvocation adapter", () => {
  test("gates on invocationNum == 0 (including protojson omitted 0) and emits strict injectSteps", () => {
    const d = tempDir();
    const transcript = join(d, "transcript.jsonl");
    const artifactDir = join(d, "artifacts");
    mkdirSync(artifactDir, { recursive: true });
    // maxTokens=1000, bytesPerToken=4 → 1600B = 40% (warn)
    const env = { CONTEXT_GUARD_MAX_TOKENS: "1000", CONTEXT_GUARD_BYTES_PER_TOKEN: "4" };
    writeSizedFile(transcript, 1600);

    // invocationNum >= 1 은 즉시 {} 반환하고 상태를 소비하지 않는다
    const skipped = run(
      JSON.stringify({
        conversationId: "conv-1",
        transcriptPath: transcript,
        artifactDirectoryPath: artifactDir,
        hookEventName: "PreInvocation",
        invocationNum: 2,
      }),
      ["--harness", "agy"],
      env,
    );
    expect(skipped).toBe("{}");
    expect(existsSync(join(artifactDir, "scratch", ".hook_state.json"))).toBe(false);

    // invocationNum == 0 → strict PreInvocationHookResult 출력
    const first = JSON.parse(
      run(
        JSON.stringify({
          conversationId: "conv-1",
          transcriptPath: transcript,
          artifactDirectoryPath: artifactDir,
          hookEventName: "PreInvocation",
          invocationNum: 0,
        }),
        ["--harness", "agy"],
        env,
      ),
    );
    expect(Object.keys(first)).toEqual(["injectSteps"]);
    expect(first.injectSteps.length).toBe(1);
    expect(first.injectSteps[0].systemMessage.systemMessage).toContain("/dok3-handoff");
    expect(first.injectSteps[0].systemMessage.metadata.user_markdown).toContain("40%");
    expect(existsSync(join(artifactDir, "scratch", ".hook_state.json"))).toBe(true);

    // 같은 버킷 재호출은 디바운싱
    const second = run(
      JSON.stringify({
        conversationId: "conv-1",
        transcriptPath: transcript,
        artifactDirectoryPath: artifactDir,
        hookEventName: "PreInvocation",
        invocationNum: 0,
      }),
      ["--harness", "agy"],
      env,
    );
    expect(second).toBe("{}");

    // protojson 에서 invocationNum=0 생략된 경우에도 0으로 취급되어 critical 승급 발동
    writeSizedFile(transcript, 3200); // 80%
    const critical = JSON.parse(
      run(
        JSON.stringify({
          conversationId: "conv-1",
          transcriptPath: transcript,
          artifactDirectoryPath: artifactDir,
          hookEventName: "PreInvocation",
        }),
        ["--harness", "agy"],
        env,
      ),
    );
    expect(Object.keys(critical)).toEqual(["injectSteps"]);
    expect(critical.injectSteps[0].systemMessage.systemMessage).toContain("80%");
    expect(critical.injectSteps[0].systemMessage.metadata.user_markdown).toContain("/dok3-handoff");
  });

  test("executes via CLI with --harness agy", () => {
    const d = tempDir();
    const transcript = join(d, "t.jsonl");
    writeSizedFile(transcript, 2000);
    const res = spawnSync("bun", [SCRIPT, "--harness", "agy"], {
      input: JSON.stringify({
        conversationId: "cli-agy",
        transcriptPath: transcript,
        artifactDirectoryPath: d,
        invocationNum: 0,
      }),
      encoding: "utf8",
      env: { ...process.env, CONTEXT_GUARD_MAX_TOKENS: "1000", CONTEXT_GUARD_BYTES_PER_TOKEN: "4" },
    });
    expect(res.status).toBe(0);
    const out = JSON.parse(res.stdout);
    expect(Object.keys(out)).toEqual(["injectSteps"]);
  });
});

describe("Claude Code UserPromptSubmit and PreCompact adapters", () => {
  test("UserPromptSubmit injects additionalContext + systemMessage and debounces", () => {
    const d = tempDir();
    const transcript = join(d, "session.jsonl");
    const stateFile = join(d, "state.json");
    const env = {
      CONTEXT_GUARD_MAX_TOKENS: "1000",
      CONTEXT_GUARD_BYTES_PER_TOKEN: "4",
      CONTEXT_GUARD_STATE_FILE: stateFile,
    };
    writeSizedFile(transcript, 1800); // 45%

    const payload = JSON.stringify({
      session_id: "cc-1",
      transcript_path: transcript,
      hook_event_name: "UserPromptSubmit",
    });
    const first = JSON.parse(run(payload, ["--harness", "claude"], env));
    expect(first.systemMessage).toContain("45%");
    expect(first.hookSpecificOutput.hookEventName).toBe("UserPromptSubmit");
    expect(first.hookSpecificOutput.additionalContext).toContain("/dok3-handoff");

    // 같은 버킷 재호출은 빈 문자열
    expect(run(payload, ["--harness", "claude"], env)).toBe("");
  });

  test("PreCompact resets debounce state and emits snapshot notice", () => {
    const d = tempDir();
    const transcript = join(d, "session.jsonl");
    const stateFile = join(d, "state.json");
    const env = {
      CONTEXT_GUARD_MAX_TOKENS: "1000",
      CONTEXT_GUARD_BYTES_PER_TOKEN: "4",
      CONTEXT_GUARD_STATE_FILE: stateFile,
    };
    writeSizedFile(transcript, 3200); // 80%

    // 먼저 critical 발동
    const promptPayload = JSON.stringify({
      session_id: "cc-2",
      transcript_path: transcript,
      hook_event_name: "UserPromptSubmit",
    });
    expect(run(promptPayload, ["--harness", "claude"], env)).not.toBe("");
    expect(run(promptPayload, ["--harness", "claude"], env)).toBe("");

    // PreCompact(auto) 가 상태를 초기화하고 스냅샷 안내를 출력
    const compactOut = JSON.parse(
      run(
        JSON.stringify({
          session_id: "cc-2",
          transcript_path: transcript,
          hook_event_name: "PreCompact",
          trigger: "auto",
        }),
        ["--harness", "claude"],
        env,
      ),
    );
    expect(compactOut.systemMessage).toContain("자동 컴팩트(PreCompact)");
    expect(compactOut.systemMessage).toContain("/dok3-handoff");

    // 상태가 초기화되어 다시 알림 가능
    expect(run(promptPayload, ["--harness", "claude"], env)).not.toBe("");
  });

  test("executes via CLI with --harness claude and fails open on bad input", () => {
    const res = spawnSync("bun", [SCRIPT, "--harness", "claude"], {
      input: "{invalid json",
      encoding: "utf8",
    });
    expect(res.status).toBe(0);
    expect(res.stdout).toBe("");

    const agyRes = spawnSync("bun", [SCRIPT, "--harness", "agy"], {
      input: "",
      encoding: "utf8",
    });
    expect(agyRes.status).toBe(0);
    expect(agyRes.stdout.trim()).toBe("{}");
  });
});

describe("plugin structure, rules, and compact-remind non-overlap", () => {
  test("state path resolves to artifactDirectoryPath/scratch/.hook_state.json for AGY", () => {
    const p = resolveStatePath("agy", { artifactDirectoryPath: "/tmp/art" }, {});
    expect(p).toBe(join("/tmp/art", "scratch", ".hook_state.json"));
  });

  test("does not overlap with .agents/src/hooks.json compact-remind.sh", () => {
    const neutral = JSON.parse(readFileSync(join(REPO_ROOT, ".agents", "src", "hooks.json"), "utf8"));
    const compactHooks = neutral.hooks.filter((h: { run?: string }) => h.run?.includes("compact-remind.sh"));
    expect(compactHooks.length).toBe(1);
    expect(compactHooks[0].event).toBe("session_start");
    expect(compactHooks[0].matcher).toBe("compact");

    // context-guard 는 컴팩트 전(PreInvocation/UserPromptSubmit)과 직전(PreCompact)만 맡는다
    const agyHooks = JSON.parse(readFileSync(join(PLUGIN_ROOT, "hooks.json"), "utf8"));
    expect(Object.keys(agyHooks["context-guard"])).toEqual(["PreInvocation"]);
    const claudeHooks = JSON.parse(readFileSync(join(PLUGIN_ROOT, "hooks", "hooks.json"), "utf8"));
    expect(Object.keys(claudeHooks.hooks).sort()).toEqual(["PreCompact", "UserPromptSubmit"]);
  });

  test("rules/AGENTS.md stays concise and covers handoff + session switch commands", () => {
    const rules = readFileSync(join(PLUGIN_ROOT, "rules", "AGENTS.md"), "utf8").trim();
    expect(rules.split("\n").length).toBeLessThanOrEqual(15);
    expect(rules).toContain("dok3-handoff");
    expect(rules).toContain("/compact");
    expect(rules).toContain("/new");
    expect(rules).toContain("/clear");
  });
});
