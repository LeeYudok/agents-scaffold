#!/usr/bin/env bun
/**
 * Stop hook 본체 (#239) — 세션당 1회, 비자명한 학습을 .claude/memory/ 에 저장했는지 리마인드한다.
 * stop-memory-remind.sh 가 bun 이 있으면 이 파일을 부른다.
 *
 *   bun stop-memory-remind.ts < payload.json
 *
 * 이미 이 세션에 알렸으면 아무것도 내지 않는다. 알릴 때는 {"decision": "block", "reason": ...} 를 낸다.
 */

import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { head, pyDumps } from "./pyjson.ts";

const BASE =
  "세션 종료 전 점검(세션당 1회): 이번 세션에서 새로 알게 된 비자명한 학습 — 인프라 함정·반복될 디버깅 근본원인·사용자 선호·외부 리소스 포인터 — 을 .claude/memory/ 에 파일로 저장하고 MEMORY.md 인덱스에 1줄 추가했는지 확인하라. 코드·git 이력·AGENTS.md 가 이미 기록하는 것은 제외. 이미 저장했거나 저장할 새 학습이 없으면 그대로 종료해도 된다.";
const INSTINCT = (obs: string) =>
  `\n\n추가(instinct-lite): 관찰 로그 ${obs} 를 훑어 반복 패턴 — 같은 에러의 반복 해결, 사용자 교정 후 정착된 방식, 반복 워크플로 — 이 있으면 instinct_<slug>.md 로 저장하라(frontmatter 에 trigger/confidence 0.3~0.9/evidence, 본문에 행동 1개). 이미 있는 instinct 와 겹치면 confidence 만 갱신. 반복 패턴이 없으면 생략.`;
const MIN_OBSERVATIONS = 20;

/** 입력의 session_id(Python print(d.get('session_id','')) 와 같은 표기). 비었거나 JSON 객체가 아니면 "nosession". */
export function sessionId(raw: string): string {
  let sid = "";
  try {
    const d = JSON.parse(raw);
    if (d && typeof d === "object" && !Array.isArray(d) && "session_id" in d) {
      const v = d.session_id;
      sid = v === null ? "None" : typeof v === "string" ? v : typeof v === "boolean" ? (v ? "True" : "False") : String(v);
    }
  } catch {
    sid = "";
  }
  sid = sid.replace(/\n+$/, ""); // $(...) 는 끝 줄바꿈만 지운다
  return sid === "" ? "nosession" : sid;
}

/** wc -l 처럼 줄바꿈 수를 센다. */
function lineCount(path: string): number {
  try {
    return (readFileSync(path, "utf8").match(/\n/g) ?? []).length;
  } catch {
    return 0;
  }
}

/** 리마인드 문구. 관찰 로그(observe-lite.sh 가 session_id 를 32자로 잘라 기록)가 충분하면 instinct 추출도 유도한다. */
export function reason(sid: string, projectDir: string): string {
  const obs = `${projectDir}/.claude/memory/observations/${head(sid, 32)}.jsonl`;
  return existsSync(obs) && lineCount(obs) >= MIN_OBSERVATIONS ? BASE + INSTINCT(obs) : BASE;
}

export function main(raw: string, env: NodeJS.ProcessEnv, marker = (sid: string) => join("/tmp", `claude_memsync_${sid}`)): string {
  const sid = sessionId(raw);
  const flag = marker(sid);
  if (existsSync(flag)) return "";
  writeFileSync(flag, "");
  return pyDumps({ decision: "block", reason: reason(sid, env.CLAUDE_PROJECT_DIR || ".") }, true) + "\n";
}

if (import.meta.main) {
  let raw = "";
  try {
    raw = readFileSync(0, "utf8");
  } catch {
    raw = "";
  }
  process.stdout.write(main(raw, process.env));
}
