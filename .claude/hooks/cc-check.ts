#!/usr/bin/env bun
/**
 * PostToolUse(Bash) hook — 커밋된 .ts/.go/.py 파일의 Cognitive Complexity 추정 경고 (#37, #239).
 * 함수당 CC > THRESHOLD 이면 hookSpecificOutput.additionalContext 로 경고를 주입한다.
 * 정확한 CC 산출이 아니라 임계값 초과 함수를 놓치지 않는 것이 목적이다.
 *
 *   bun cc-check.ts < payload.json
 */

import { spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { pyDumps } from "./pyjson.ts";

export const THRESHOLD = 15;
const EXTENSIONS = [".ts", ".tsx", ".go", ".py"];

// Python re 의 \w·\b 는 유니코드 글자(한글 등)도 단어 문자로 본다 — JS 기본은 ASCII 라 직접 적는다.
const W = String.raw`[\p{L}\p{N}_]`;
const B = (s: string) => String.raw`(?<!${W})${s}(?!${W})`;
const CC_BRANCH = new RegExp(String.raw`${B(String.raw`(?:if|else\s+if|for|while|switch|case|catch|select)`)}|\?\?|&&|\|\||\?(?=[^?])`, "gu");
const FUNC_TS = new RegExp(String.raw`(?:export\s+)?(?:async\s+)?function\s+(${W}+)|(?:const|let)\s+(${W}+)\s*=\s*(?:async\s*)?\(`, "u");
const FUNC_GO = new RegExp(String.raw`^func\s+(?:\([^)]+\)\s+)?(${W}+)`, "u");
const FUNC_PY = new RegExp(String.raw`^(?:async\s+)?def\s+(${W}+)`, "u");

const projectDir = () => process.env.CLAUDE_PROJECT_DIR || ".";

function stagedFiles(): string[] {
  const r = spawnSync("git", ["diff", "--cached", "--name-only"], { encoding: "utf8", cwd: projectDir() });
  if (r.error) return [];
  return (r.stdout ?? "")
    .trim()
    .split("\n")
    .filter((f) => f && EXTENSIONS.some((e) => f.endsWith(e)))
    .filter((f) => !f.includes("node_modules") && !f.includes("__pycache__"));
}

function stripStrings(code: string): string {
  return code.replace(/`[^`]*`|"[^"]*"|'[^']*'/g, '""');
}

type Func = [name: string, start: number];

function calcCc(funcs: Func[], lines: string[]): string[] {
  const warnings: string[] = [];
  funcs.forEach(([name, start], idx) => {
    const end = idx + 1 < funcs.length ? funcs[idx + 1][1] : lines.length;
    const body = stripStrings(lines.slice(start, end).join("\n"));
    const cc = (body.match(CC_BRANCH) ?? []).length;
    if (cc > THRESHOLD) warnings.push(`  ${name}() CC~${cc} (L${start + 1})`);
  });
  return warnings;
}

function findFuncs(path: string, lines: string[]): Func[] | null {
  const pick = (re: RegExp, name: (m: RegExpExecArray) => string): Func[] =>
    lines.flatMap((l, i) => {
      const m = re.exec(l);
      return m ? [[name(m), i] as Func] : [];
    });
  if (path.endsWith(".ts") || path.endsWith(".tsx")) return pick(FUNC_TS, (m) => m[1] ?? m[2]);
  if (path.endsWith(".go")) return pick(FUNC_GO, (m) => m[1]);
  if (path.endsWith(".py")) return pick(FUNC_PY, (m) => m[1]);
  return null;
}

/** 프로젝트 기준 경로의 파일에서 임계값을 넘는 함수 경고 목록. 파일이 없으면 빈 목록. */
export function checkFile(path: string): string[] {
  let content: string;
  try {
    content = readFileSync(join(projectDir(), path), "utf8");
  } catch (e) {
    if ((e as NodeJS.ErrnoException).code === "ENOENT") return [];
    throw e;
  }
  const lines = content.split("\n");
  const funcs = findFuncs(path, lines);
  return funcs ? calcCc(funcs, lines) : [];
}

/** stdin 원문 → 출력할 JSON 줄. git commit 이 아니거나 경고가 없으면 빈 문자열. */
export function main(raw: string): string {
  if (!raw.includes("git commit")) return "";
  const warnings = stagedFiles().flatMap((f) => {
    const w = checkFile(f);
    return w.length ? [`  [${f}]`, ...w] : [];
  });
  if (!warnings.length) return "";
  const msg = "[CC Check] High-complexity functions — refactoring recommended:\n" + warnings.join("\n");
  return pyDumps({ hookSpecificOutput: { hookEventName: "PostToolUse", additionalContext: msg } }, true) + "\n";
}

if (import.meta.main) process.stdout.write(main(readFileSync(0, "utf8")));
