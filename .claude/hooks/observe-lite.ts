#!/usr/bin/env bun
/**
 * observe-lite.sh 의 기록 단계 (#239). stdin 의 Claude 형식 PostToolUse 입력을 요약해
 * <dir>/<session>.jsonl 에 한 줄 덧붙인다. 원문 전체는 저장하지 않고 시크릿은 가린다.
 *
 *   bun observe-lite.ts <observations-dir> < payload.json
 *
 * 실패는 조용히 넘긴다(관찰은 best-effort). 종료 코드는 항상 0 이다.
 */

import { appendFileSync, existsSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { type Json, head, pyDumps } from "./pyjson.ts";

type Obj = { [k: string]: Json };
const LIMIT = 2 * 1024 * 1024; // 세션당 2MB 상한 — 초과 시 조용히 중단

const isObj = (v: unknown): v is Obj => typeof v === "object" && v !== null && !Array.isArray(v);
/** Python 의 `x or default` — 빈 값이면 default. */
function or<T>(v: Json | undefined, d: T): Json | T {
  if (v === undefined || v === null || v === false || v === 0 || v === "") return d;
  if (Array.isArray(v) && v.length === 0) return d;
  if (isObj(v) && Object.keys(v).length === 0) return d;
  return v;
}
/** Python str(x) 에 가까운 표기. 문자열은 그대로, None 은 "None". */
function pyStr(v: Json | undefined): string {
  if (v === undefined || v === null) return "None";
  if (typeof v === "string") return v;
  if (v === true) return "True";
  if (v === false) return "False";
  return typeof v === "number" ? String(v) : JSON.stringify(v);
}

/** 툴 입력 요약: Bash 는 command 앞부분, 파일 툴은 경로만. */
export function summarize(tool: string, input: Obj): string {
  if (tool === "Bash") return head(pyStr("command" in input ? input.command : ""), 200);
  const value = "file_path" in input ? input.file_path : "pattern" in input ? input.pattern : "";
  return head(pyStr(value), 200);
}

/** URL 인라인 자격증명과 key=value 형태의 시크릿을 가린다. 수량자는 상한을 둔다. */
export function redact(summary: string): string {
  // postgres://user:pw@host 형태 — 키 이름이 앞에 없어 아래 정규식이 못 잡으므로 먼저 지운다.
  const url = /([a-zA-Z][a-zA-Z0-9+.\-]{1,15}:\/\/)[^:/@\s]{1,64}:[^@/\s]{1,128}@/g;
  const secret =
    /(api[_-]?key|token|secret|password|authorization|auth)(["'\s:=]{1,8})((?:bearer|basic|token|bot)\s+)?[A-Za-z0-9_\-/.+=]{8,256}/gi;
  return summary.replace(url, "$1[REDACTED]@").replace(secret, "$1$2$3[REDACTED]");
}

function timestamp(d = new Date()): string {
  const p = (n: number) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`;
}

/** 입력 한 건 → 기록할 줄. 입력이 JSON 객체가 아니면 null. */
export function record(raw: string, now = new Date()): { sid: string; line: string } | null {
  let d: Json;
  try {
    d = JSON.parse(raw) as Json;
  } catch {
    return null;
  }
  if (!isObj(d)) return null;
  const sid = head(pyStr(or(d.session_id, "nosession") as Json), 32);
  const tool = pyStr(or(d.tool_name, "unknown") as Json);
  const input = or(d.tool_input, {}) as Obj;
  const summary = redact(summarize(tool, isObj(input) ? input : {}));
  const resp = d.tool_response;
  const err = isObj(resp) && Boolean(or(resp.is_error, "") || or(resp.error, ""));
  return { sid, line: pyDumps({ ts: timestamp(now), tool, summary, err }) };
}

export function main(argv: string[], raw: string): void {
  const rec = record(raw);
  if (!rec || !argv[0]) return;
  const path = join(argv[0], `${rec.sid}.jsonl`);
  if (existsSync(path) && statSync(path).size > LIMIT) return;
  appendFileSync(path, rec.line + "\n");
}

if (import.meta.main) {
  try {
    main(process.argv.slice(2), readFileSync(0, "utf8"));
  } catch {
    // best-effort
  }
}
