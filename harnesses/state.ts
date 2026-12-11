#!/usr/bin/env bun
/**
 * 설치 선택 기록(.claude/.scaffold.json) 도우미 (#104, #240). bin/agents-scaffold.sh 가 부른다.
 *
 *   bun state.ts escape < text          JSON 문자열 본문(따옴표 제외)으로 이스케이프
 *   bun state.ts get <state.json> <key> 검증한 기록에서 key 값을 출력(없으면 빈 문자열)
 *
 * get 은 평면 형식과 예전 #104 schema_version 1 형식(stacks 배열·with_personal_skills)을 모두 읽는다.
 * 기록이 깨졌으면 "Invalid scaffold state: ..." 를 stderr 에 쓰고 1 로 끝난다.
 */

import { readFileSync } from "node:fs";

type Json = null | boolean | number | string | Json[] | { [k: string]: Json };
type Obj = { [k: string]: Json };

const CHOICES: [string, string[]][] = [
  ["forge", ["github", "gitlab"]],
  ["lang", ["ko", "en"]],
  ["harness", ["claude", "codex", "agy", "pi", "opencode", "hermes", "all"]],
];
const STACK = /^[A-Za-z0-9_-]+$/;

class StateError extends Error {}

/** JSON.stringify(s) 의 바깥 따옴표를 뗀 값 — json.dumps(ensure_ascii=False)[1:-1] 과 같다. */
export function escape(s: string): string {
  return JSON.stringify(s).slice(1, -1);
}

/** Python str() 표기 — 셸이 받는 값이 예전 구현과 같도록. */
function pyStr(v: Json | undefined): string {
  if (v === undefined || v === null) return "None";
  if (typeof v === "string") return v;
  if (typeof v === "boolean") return v ? "True" : "False";
  return typeof v === "number" ? String(v) : JSON.stringify(v);
}

/** Python truthiness. */
function truthy(v: Json | undefined): boolean {
  if (Array.isArray(v)) return v.length > 0;
  if (v !== null && typeof v === "object") return Object.keys(v).length > 0;
  return Boolean(v);
}

function normalizeStacks(raw: Json | undefined): string {
  const stacks = raw === undefined ? [] : typeof raw === "string" ? raw.split(",").filter(Boolean) : raw;
  if (!Array.isArray(stacks) || !stacks.every((s) => typeof s === "string" && STACK.test(s))) {
    throw new StateError("invalid stacks");
  }
  return stacks.join(",");
}

/** 기록을 검증하고 셸이 읽을 값으로 정규화한다. */
export function normalize(data: Json): Obj {
  if (data === null || typeof data !== "object" || Array.isArray(data)) throw new StateError("state must be an object");
  if ("schema_version" in data && data.schema_version !== 1) throw new StateError("unsupported schema_version");
  for (const [key, choices] of CHOICES) {
    const v = data[key];
    if (typeof v !== "string" || !choices.includes(v)) throw new StateError(`invalid ${key}`);
  }
  const name = "name" in data ? data.name : "";
  if (typeof name !== "string" || name.includes("\0")) throw new StateError("invalid name");
  const values: Obj = { ...data, stacks: normalizeStacks(data.stacks) };
  if (!("yd_skills" in values)) values.yd_skills = "1";
  if (!("personal_skills" in values)) values.personal_skills = truthy(data.with_personal_skills) ? "1" : "0";
  for (const key of ["yd_skills", "personal_skills"]) {
    if (!["0", "1"].includes(pyStr(values[key]))) throw new StateError(`invalid ${key}`);
  }
  return values;
}

/** 기록 파일에서 key 값. 키가 없으면 빈 문자열. */
export function get(path: string, key: string): string {
  let data: Json;
  try {
    data = JSON.parse(readFileSync(path, "utf8")) as Json;
  } catch (e) {
    throw new StateError((e as Error).message);
  }
  const values = normalize(data);
  return key in values ? pyStr(values[key]) : "";
}

function main(argv: string[]): number {
  const [cmd, ...rest] = argv;
  if (cmd === "escape" && rest.length === 0) {
    process.stdout.write(escape(readFileSync(0, "utf8")));
    return 0;
  }
  if (cmd === "get" && rest.length === 2) {
    try {
      process.stdout.write(get(rest[0], rest[1]));
      return 0;
    } catch (e) {
      if (!(e instanceof StateError)) throw e;
      process.stderr.write(`Invalid scaffold state: ${e.message}\n`);
      return 1;
    }
  }
  process.stderr.write("usage: state.ts escape < text | state.ts get <state.json> <key>\n");
  return 2;
}

if (import.meta.main) process.exit(main(process.argv.slice(2)));
