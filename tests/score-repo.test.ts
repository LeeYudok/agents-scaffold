// scripts/bun 채점기 계약 테스트 및 Go(scripts/go) 동치성 검증.
import { describe, expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import { join } from "node:path";
import type { Report } from "../scripts/bun/score-repo.ts";

const ROOT = join(import.meta.dir, "..");
const BUN_ENTRY = join(ROOT, "scripts", "bun");

function runBun(...args: string[]) {
  return spawnSync("bun", [BUN_ENTRY, ...args], { cwd: ROOT, encoding: "utf8" });
}

describe("score-repo (bun & go)", () => {
  test("JSON report structure and bounds", () => {
    const res = runBun("--json");
    expect(res.status).toBe(0);
    const data = JSON.parse(res.stdout) as Report;
    expect(data.max_total).toBe(100);
    expect(data.total).toBeGreaterThanOrEqual(0);
    expect(data.total).toBeLessThanOrEqual(100);
    expect(["A", "B", "C", "D"]).toContain(data.grade);
    expect(data.categories.length).toBe(6);
    expect(data.categories.reduce((a, c) => a + c.score, 0)).toBe(data.total);
    expect(Array.isArray(data.findings)).toBe(true);
  });

  test("--min-score exit codes", () => {
    expect(runBun("--min-score", "80").status).toBe(0);
    expect(runBun("--min-score", "999").status).toBe(1);
  });

  test("Go and Bun scorers produce identical scores", () => {
    const goCheck = spawnSync("go", ["version"], { stdio: "ignore" });
    if (goCheck.error || goCheck.status !== 0) return;

    const bunRes = runBun("--json");
    const goRes = spawnSync("go", ["run", "-C", "scripts/go", ".", "--json"], { cwd: ROOT, encoding: "utf8" });
    expect(bunRes.status).toBe(0);
    expect(goRes.status).toBe(0);

    const bunReport = JSON.parse(bunRes.stdout) as Report;
    const goReport = JSON.parse(goRes.stdout) as Report;
    expect(goReport.total).toBe(bunReport.total);
    expect(goReport.grade).toBe(bunReport.grade);
    expect(goReport.categories.length).toBe(bunReport.categories.length);

    for (let i = 0; i < bunReport.categories.length; i++) {
      const bc = bunReport.categories[i];
      const gc = goReport.categories[i];
      expect(gc.id).toBe(bc.id);
      expect(gc.score).toBe(bc.score);
      expect(gc.max_score).toBe(bc.max_score);
      expect(gc.checks.length).toBe(bc.checks.length);
      for (let j = 0; j < bc.checks.length; j++) {
        expect(gc.checks[j].id).toBe(bc.checks[j].id);
        expect(gc.checks[j].score).toBe(bc.checks[j].score);
        expect(gc.checks[j].max_score).toBe(bc.checks[j].max_score);
        expect(gc.checks[j].status).toBe(bc.checks[j].status);
      }
    }
  }, 30_000);
});
