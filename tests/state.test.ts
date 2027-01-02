// 설치 선택 기록 도우미(harnesses/state.ts) 유닛테스트 (#104, #240).
// 실행: bun test tests/state.test.ts
import { afterEach, describe, expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { escape, get } from "../harnesses/state.ts";

const STATE_TS = join(import.meta.dir, "..", "harnesses", "state.ts");
const BASE = { forge: "gitlab", lang: "en", harness: "all" };
const dirs: string[] = [];
afterEach(() => {
  for (const d of dirs.splice(0)) rmSync(d, { recursive: true, force: true });
});

function stateFile(content: unknown): string {
  const d = mkdtempSync(join(tmpdir(), "state-"));
  dirs.push(d);
  const f = join(d, "state.json");
  writeFileSync(f, typeof content === "string" ? content : JSON.stringify(content));
  return f;
}

describe("escape", () => {
  test("matches json.dumps(ensure_ascii=False) without quotes", () => {
    expect(escape('a"b\\c')).toBe('a\\"b\\\\c');
    expect(escape("x\ny\tz\r")).toBe("x\\ny\\tz\\r");
    expect(escape("한글 — ok")).toBe("한글 — ok");
    expect(escape("\x01")).toBe("\\u0001");
  });
});

describe("get", () => {
  test("reads the flat format", () => {
    const f = stateFile({ ...BASE, stacks: ",go,,ts,", name: 'a"b', scaffold_version: "1.2" });
    expect(get(f, "stacks")).toBe("go,ts");
    expect(get(f, "name")).toBe('a"b');
    expect(get(f, "yd_skills")).toBe("1");
    expect(get(f, "personal_skills")).toBe("0");
    expect(get(f, "missing")).toBe("");
  });

  test("migrates the schema-1 format", () => {
    const f = stateFile({ schema_version: 1, ...BASE, stacks: ["python"], with_personal_skills: true });
    expect(get(f, "stacks")).toBe("python");
    expect(get(f, "personal_skills")).toBe("1");
  });

  test("numeric 0/1 flags are accepted like Python str()", () => {
    expect(get(stateFile({ ...BASE, yd_skills: 1 }), "yd_skills")).toBe("1");
  });

  test("accepts omp harness", () => {
    expect(get(stateFile({ ...BASE, harness: "omp" }), "harness")).toBe("omp");
  });

  test.each([
    ["broken json", "{broken"],
    ["not an object", "[1]"],
    ["unknown schema", { ...BASE, schema_version: 2 }],
    ["bad harness", { ...BASE, harness: "x" }],
    ["removed hermes harness", { ...BASE, harness: "hermes" }],
    ["bad stack name", { ...BASE, stacks: ["a b"] }],
    ["null stacks", { ...BASE, stacks: null }],
    ["non-string name", { ...BASE, name: 5 }],
    ["null name", { ...BASE, name: null }],
    ["boolean flag", { ...BASE, yd_skills: true }],
  ])("rejects %s", (_, content) => {
    expect(() => get(stateFile(content), "forge")).toThrow();
  });

  test("CLI reports invalid state on stderr with exit 1", () => {
    const r = spawnSync("bun", [STATE_TS, "get", stateFile("{broken"), "forge"], { encoding: "utf8" });
    expect(r.status).toBe(1);
    expect(r.stderr).toStartWith("Invalid scaffold state:");
    expect(r.stdout).toBe("");
  });
});
