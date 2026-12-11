#!/usr/bin/env bun
/**
 * context-guard hook (#242) — transcript 크기 기반 컨텍스트 임계치 감지 및 핸드오프 유도.
 *
 * - Antigravity(AGY): PreInvocation (invocationNum == 0 게이트) → injectSteps(systemMessage + metadata.user_markdown)
 * - Claude Code: UserPromptSubmit (경고 주입) / PreCompact (컴팩트 직전 상태 스냅샷 안내 + 상태 초기화)
 * - 상태 파일 기반 버킷당 1회 디바운싱, 모든 오류는 fail-open.
 */

import { mkdirSync, readFileSync, renameSync, statSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";

export const DEFAULT_MAX_TOKENS = 1_000_000;
export const DEFAULT_BYTES_PER_TOKEN = 4;
export const DEFAULT_WARN_PCT = 40;
export const DEFAULT_CRITICAL_PCT = 75;

const STATE_TTL_MS = 7 * 24 * 60 * 60 * 1000;
const MAX_SESSIONS = 200;

export type Harness = "agy" | "claude";
export type Bucket = "none" | "warn" | "critical";
export type ActiveBucket = Exclude<Bucket, "none">;

export interface GuardConfig {
  maxTokens: number;
  bytesPerToken: number;
  warnPct: number;
  criticalPct: number;
}

export interface Measurement {
  sizeBytes: number;
  estimatedTokens: number;
  rawPct: number;
  displayPct: number;
}

interface SessionState {
  notifiedBuckets: ActiveBucket[];
  lastSizeBytes: number;
  updatedAt: number;
}

interface HookStateFile {
  sessions: Record<string, SessionState>;
}

type Payload = Record<string, unknown>;

function positiveNumber(raw: string | undefined, fallback: number): number {
  if (!raw) return fallback;
  const n = Number(raw);
  return Number.isFinite(n) && n > 0 ? n : fallback;
}

export function readConfig(env: NodeJS.ProcessEnv = process.env): GuardConfig {
  const maxTokens = positiveNumber(env.CONTEXT_GUARD_MAX_TOKENS, DEFAULT_MAX_TOKENS);
  const bytesPerToken = positiveNumber(env.CONTEXT_GUARD_BYTES_PER_TOKEN, DEFAULT_BYTES_PER_TOKEN);
  const warnPct = positiveNumber(env.CONTEXT_GUARD_WARN_PCT, DEFAULT_WARN_PCT);
  const criticalPct = positiveNumber(env.CONTEXT_GUARD_CRITICAL_PCT, DEFAULT_CRITICAL_PCT);
  if (warnPct >= 100 || criticalPct > 100 || criticalPct <= warnPct) {
    return {
      maxTokens,
      bytesPerToken,
      warnPct: DEFAULT_WARN_PCT,
      criticalPct: DEFAULT_CRITICAL_PCT,
    };
  }
  return { maxTokens, bytesPerToken, warnPct, criticalPct };
}

function str(v: unknown): string {
  return typeof v === "string" ? v : "";
}

function harnessArg(argv: string[]): Harness | null {
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === "--harness" && (argv[i + 1] === "agy" || argv[i + 1] === "claude")) {
      return argv[i + 1] as Harness;
    }
    if (a === "--harness=agy") return "agy";
    if (a === "--harness=claude") return "claude";
  }
  return null;
}

export function detectHarness(argv: string[], payload: Payload): Harness {
  const explicit = harnessArg(argv);
  if (explicit) return explicit;
  if (
    "hookEventName" in payload ||
    "invocationNum" in payload ||
    "transcriptPath" in payload ||
    "conversationId" in payload
  ) {
    return "agy";
  }
  return "claude";
}

export function measureTranscript(transcriptPath: string, config: GuardConfig): Measurement | null {
  if (!transcriptPath) return null;
  let sizeBytes: number;
  try {
    sizeBytes = statSync(transcriptPath).size;
  } catch {
    return null;
  }
  const estimatedTokens = Math.floor(sizeBytes / config.bytesPerToken);
  const rawPct = (estimatedTokens / config.maxTokens) * 100;
  return { sizeBytes, estimatedTokens, rawPct, displayPct: Math.round(rawPct) };
}

export function classifyBucket(rawPct: number, warnPct: number, criticalPct: number): Bucket {
  if (rawPct >= criticalPct) return "critical";
  if (rawPct >= warnPct) return "warn";
  return "none";
}

export function resolveStatePath(
  harness: Harness,
  payload: Payload,
  env: NodeJS.ProcessEnv = process.env,
): string {
  if (env.CONTEXT_GUARD_STATE_FILE) return env.CONTEXT_GUARD_STATE_FILE;
  if (harness === "agy") {
    const artifactDir = str(payload.artifactDirectoryPath);
    if (artifactDir) return join(artifactDir, "scratch", ".hook_state.json");
  }
  const base = env.XDG_STATE_HOME || join(homedir(), ".local", "state");
  return join(base, "context-guard", "hook_state.json");
}

function loadState(statePath: string): HookStateFile {
  try {
    const parsed = JSON.parse(readFileSync(statePath, "utf8")) as unknown;
    if (typeof parsed === "object" && parsed !== null && !Array.isArray(parsed)) {
      const sessions = (parsed as { sessions?: unknown }).sessions;
      if (typeof sessions === "object" && sessions !== null && !Array.isArray(sessions)) {
        return { sessions: sessions as Record<string, SessionState> };
      }
    }
  } catch {
    // 없거나 손상된 상태 파일은 빈 상태로 fail-open
  }
  return { sessions: {} };
}

function saveState(statePath: string, state: HookStateFile, now: number): void {
  const entries = Object.entries(state.sessions)
    .filter(([, s]) => now - (s.updatedAt ?? 0) <= STATE_TTL_MS)
    .sort((a, b) => (b[1].updatedAt ?? 0) - (a[1].updatedAt ?? 0))
    .slice(0, MAX_SESSIONS);
  const pruned: HookStateFile = { sessions: Object.fromEntries(entries) };
  try {
    mkdirSync(dirname(statePath), { recursive: true });
    const tmp = `${statePath}.tmp.${process.pid}`;
    writeFileSync(tmp, JSON.stringify(pruned, null, 2) + "\n", "utf8");
    renameSync(tmp, statePath);
  } catch {
    // 상태 저장 실패 시에도 훅 실행은 fail-open
  }
}

export function updateDebounceState(
  statePath: string,
  sessionKey: string,
  bucket: Bucket,
  sizeBytes: number,
  now: number = Date.now(),
): boolean {
  const state = loadState(statePath);
  const prev = state.sessions[sessionKey];

  if (bucket === "none") {
    if (prev) {
      delete state.sessions[sessionKey];
      saveState(statePath, state, now);
    }
    return false;
  }

  const notified = new Set<ActiveBucket>(prev?.notifiedBuckets ?? []);
  if (bucket === "warn") {
    const shrank = notified.delete("critical");
    if (notified.has("warn")) {
      if (shrank) {
        state.sessions[sessionKey] = { notifiedBuckets: [...notified], lastSizeBytes: sizeBytes, updatedAt: now };
        saveState(statePath, state, now);
      }
      return false;
    }
    notified.add("warn");
  } else {
    if (notified.has("critical")) return false;
    notified.add("warn");
    notified.add("critical");
  }

  state.sessions[sessionKey] = { notifiedBuckets: [...notified], lastSizeBytes: sizeBytes, updatedAt: now };
  saveState(statePath, state, now);
  return true;
}

export function resetSessionState(statePath: string, sessionKey: string, now: number = Date.now()): void {
  const state = loadState(statePath);
  if (state.sessions[sessionKey]) {
    delete state.sessions[sessionKey];
    saveState(statePath, state, now);
  }
}

function formatTokens(n: number): string {
  return n >= 1000 ? `${Math.round(n / 1000)}k` : String(n);
}

function buildMessages(
  harness: Harness,
  bucket: ActiveBucket,
  m: Measurement,
  config: GuardConfig,
): { model: string; user: string } {
  const usage = `~${m.displayPct}% (~${formatTokens(m.estimatedTokens)} / ${formatTokens(config.maxTokens)} tokens)`;
  const resetCmd = harness === "agy" ? "/compact 또는 /new" : "/compact 또는 /clear";
  if (bucket === "critical") {
    return {
      model:
        `[context-guard] 컨텍스트 추정 사용량이 ${usage}에 도달했습니다(강력 권고 임계치 ${config.criticalPct}%). ` +
        `새 작업이나 대규모 탐색을 시작하지 말고 현재 경계에서 멈춘 뒤 /dok3-handoff 로 재개 상태를 남기고 ${resetCmd} 전환을 우선 권고하세요.`,
      user:
        `**[context-guard] 컨텍스트 사용량 경고 (${usage})** — 한계에 가까워졌습니다. ` +
        `현재 작업 경계에서 \`/dok3-handoff\`로 상태를 남기고 \`${resetCmd}\`로 전환하세요.`,
    };
  }
  return {
    model:
      `[context-guard] 컨텍스트 추정 사용량이 ${usage}입니다(주의 임계치 ${config.warnPct}%). ` +
      `현재 작은 작업 단위를 마무리한 뒤 다음 큰 작업 전에 /dok3-handoff 로 재개 상태를 남기고 ${resetCmd} 전환을 제안하세요.`,
    user:
      `**[context-guard] 컨텍스트 사용량 주의 (${usage})** — 현재 단위 작업 후 ` +
      `\`/dok3-handoff\`로 재개 상태를 남기고 \`${resetCmd}\` 전환을 권장합니다.`,
  };
}

function handleAgy(payload: Payload, env: NodeJS.ProcessEnv, now: number): string {
  // protojson 은 정수 0 기본값을 생략할 수 있으므로 undefined 도 0으로 본다.
  const invocationNum = typeof payload.invocationNum === "number" ? payload.invocationNum : 0;
  if (invocationNum !== 0) return "{}";

  const transcriptPath = str(payload.transcriptPath);
  const config = readConfig(env);
  const m = measureTranscript(transcriptPath, config);
  if (!m) return "{}";

  const bucket = classifyBucket(m.rawPct, config.warnPct, config.criticalPct);
  const sessionKey = str(payload.conversationId) || transcriptPath;
  const statePath = resolveStatePath("agy", payload, env);
  if (!updateDebounceState(statePath, sessionKey, bucket, m.sizeBytes, now) || bucket === "none") {
    return "{}";
  }

  const msg = buildMessages("agy", bucket, m, config);
  return JSON.stringify({
    injectSteps: [
      {
        systemMessage: {
          systemMessage: msg.model,
          metadata: { user_markdown: msg.user },
        },
      },
    ],
  });
}

function handleClaude(payload: Payload, env: NodeJS.ProcessEnv, now: number): string {
  const event = str(payload.hook_event_name) || "UserPromptSubmit";
  const transcriptPath = str(payload.transcript_path);
  const sessionKey = str(payload.session_id) || transcriptPath || "default";
  const statePath = resolveStatePath("claude", payload, env);
  const config = readConfig(env);

  if (event === "PreCompact") {
    resetSessionState(statePath, sessionKey, now);
    const kind = payload.trigger === "manual" ? "수동" : "자동";
    const m = measureTranscript(transcriptPath, config);
    const stat = m ? ` (추정 ~${m.displayPct}%, ~${formatTokens(m.estimatedTokens)} tokens)` : "";
    return JSON.stringify({
      systemMessage:
        `[context-guard] ${kind} 컴팩트(PreCompact) 직전입니다${stat}. ` +
        `핵심 결정·미완료 작업이 요약에서 빠지지 않도록 확인하고, 장기 작업이면 /dok3-handoff 로 재개 스냅샷을 남기세요.`,
    });
  }

  const m = measureTranscript(transcriptPath, config);
  if (!m) return "";
  const bucket = classifyBucket(m.rawPct, config.warnPct, config.criticalPct);
  if (!updateDebounceState(statePath, sessionKey, bucket, m.sizeBytes, now) || bucket === "none") {
    return "";
  }

  const msg = buildMessages("claude", bucket, m, config);
  return JSON.stringify({
    systemMessage: msg.model,
    hookSpecificOutput: {
      hookEventName: "UserPromptSubmit",
      additionalContext: msg.model,
    },
  });
}

export function run(
  raw: string,
  argv: string[] = [],
  env: NodeJS.ProcessEnv = process.env,
  now: number = Date.now(),
): string {
  const explicit = harnessArg(argv);
  let parsed: unknown;
  try {
    parsed = raw.trim() ? JSON.parse(raw) : {};
  } catch {
    return explicit === "agy" ? "{}" : "";
  }
  if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) {
    return explicit === "agy" ? "{}" : "";
  }
  const payload = parsed as Payload;
  const harness = detectHarness(argv, payload);
  return harness === "agy" ? handleAgy(payload, env, now) : handleClaude(payload, env, now);
}

if (import.meta.main) {
  const argv = process.argv.slice(2);
  try {
    const out = run(readFileSync(0, "utf8"), argv, process.env);
    if (out) process.stdout.write(out + "\n");
  } catch {
    if (harnessArg(argv) === "agy") process.stdout.write("{}\n");
  }
}
