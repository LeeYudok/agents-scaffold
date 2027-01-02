#!/usr/bin/env bun
/**
 * agents-scaffold 공식 100점 평가 루브릭 자동 채점기 (Bun/TypeScript).
 *
 * 기준 문서: docs/EVALUATION.md / docs/EVALUATION.en.md
 * 외부 패키지 없이 Bun / Node 내장 모듈만 사용한다.
 *
 * 사용:
 *   bun ./scripts/bun [--root <dir>] [--json] [--min-score <int>]
 */

import { spawnSync } from "node:child_process";
import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import { dirname, join, resolve } from "node:path";

export interface CheckResult {
  id: string;
  label: string;
  score: number;
  max_score: number;
  status: "pass" | "partial" | "fail";
  detail: string;
}

export interface CategoryResult {
  id: string;
  title: string;
  score: number;
  max_score: number;
  checks: CheckResult[];
}

export interface Report {
  version: string;
  total: number;
  max_total: number;
  grade: "A" | "B" | "C" | "D";
  categories: CategoryResult[];
  findings: string[];
}

function isFile(p: string): boolean {
  try {
    return statSync(p).isFile();
  } catch {
    return false;
  }
}

function isDir(p: string): boolean {
  try {
    return statSync(p).isDirectory();
  } catch {
    return false;
  }
}

function readText(p: string): string {
  try {
    return readFileSync(p, "utf8");
  } catch {
    return "";
  }
}

function countFiles(dir: string, matcher: (name: string) => boolean): number {
  try {
    return readdirSync(dir).filter(matcher).length;
  } catch {
    return 0;
  }
}

function findRepoRoot(): string {
  let dir = process.cwd();
  while (true) {
    if (isFile(join(dir, "bin", "agents-scaffold.sh")) && isFile(join(dir, "docs", "harness-matrix.json"))) {
      return dir;
    }
    const parent = dirname(dir);
    if (parent === dir) {
      throw new Error("could not locate agents-scaffold repository root; pass --root <dir>");
    }
    dir = parent;
  }
}

function hasCommand(name: string): boolean {
  const res = spawnSync(name, ["--version"], { stdio: "ignore" });
  return !res.error;
}

function runCmd(cwd: string, cmd: string, args: string[]): [boolean, string] {
  const res = spawnSync(cmd, args, { cwd, encoding: "utf8", timeout: 30_000 });
  if (res.error) return [false, res.error.message];
  const raw = (res.stdout || res.stderr || "").trim();
  const lines = raw ? raw.split(/\r?\n/) : [];
  const summary = lines.length > 0 ? lines[lines.length - 1] : `exit ${res.status ?? 1}`;
  return [res.status === 0, summary];
}

function roundHalfUp(num: number, den: number): number {
  if (den <= 0) return 0;
  return Math.floor(num / den + 0.5);
}

function gradeFor(score: number): "A" | "B" | "C" | "D" {
  if (score >= 90) return "A";
  if (score >= 80) return "B";
  if (score >= 70) return "C";
  return "D";
}

function makeCheck(id: string, label: string, score: number, maxScore: number, detail: string): CheckResult {
  const clamped = Math.max(0, Math.min(score, maxScore));
  const status: "pass" | "partial" | "fail" = clamped === maxScore ? "pass" : clamped > 0 ? "partial" : "fail";
  return { id, label, score: clamped, max_score: maxScore, status, detail };
}

const boolStr = (v: boolean) => (v ? "True" : "False");
const okStr = (v: boolean) => (v ? "OK" : "FAIL");
const yesStr = (v: boolean) => (v ? "yes" : "no");

function parseCliHarnesses(root: string): string[] {
  const text = readText(join(root, "harnesses", "addons.ts"));
  const m = text.match(/export const HARNESSES\s*=\s*\[([^\]]+)\]/);
  if (!m) return [];
  return [...m[1].matchAll(/"([a-z0-9_-]+)"/g)].map((x) => x[1]);
}

function parseScaffoldVersion(root: string): string {
  const text = readText(join(root, "bin", "agents-scaffold.sh"));
  const m = text.match(/^SCAFFOLD_VERSION="([^"]+)"/m);
  return m ? m[1] : "";
}

export function evaluate(root: string): Report {
  const categories: CategoryResult[] = [];
  const findings: string[] = [];

  const addCat = (id: string, title: string, checks: CheckResult[]) => {
    const score = checks.reduce((a, c) => a + c.score, 0);
    const maxScore = checks.reduce((a, c) => a + c.max_score, 0);
    for (const c of checks) {
      if (c.score < c.max_score) {
        findings.push(`[${id}] ${c.label} (${c.score}/${c.max_score}): ${c.detail}`);
      }
    }
    categories.push({ id, title, score, max_score: maxScore, checks });
  };

  const python = hasCommand("python3") ? "python3" : "python";
  const [docNumOK, docNumMsg] = runCmd(root, python, [join(root, "scripts", "dev", "check-doc-numbers.py"), "--root", root]);
  const [relOK, relMsg] = runCmd(root, python, [join(root, "scripts", "dev", "check-related-repos.py")]);
  const [kgOK, kgMsg] = runCmd(root, python, [join(root, ".claude", "scripts", "knowledge_graph.py"), "--check"]);
  const [hmNoExpOK, hmNoExpMsg] = runCmd(root, python, [join(root, "scripts", "dev", "check-harness-matrix.py"), "--no-expiry"]);
  const [hmExpOK, hmExpMsg] = runCmd(root, python, [join(root, "scripts", "dev", "check-harness-matrix.py")]);

  const bunPath = process.execPath;
  const [bpOK] = runCmd(root, bunPath, [join(root, "scripts", "dev", "build-plugins.ts"), "--check"]);

  // 1. Architecture & Enforcement (20)
  const preCommit = readText(join(root, ".claude", "hooks", "pre-commit.sh"));
  const cOOB = makeCheck(
    "oob_gate",
    "OOB git pre-commit gate",
    preCommit && preCommit.includes(".env") ? 6 : 0,
    6,
    preCommit.includes(".env") ? ".claude/hooks/pre-commit.sh blocks staged .env" : "missing .env block in pre-commit.sh",
  );
  const adapters = ["claude", "codex", "agy", "pi", "omp"].filter((a) => isFile(join(root, "harnesses", a, "adapter.sh")));
  const srcDir = isDir(join(root, ".agents", "src"));
  const cArch = makeCheck(
    "neutral_adapters",
    "Neutral source and harness adapters",
    srcDir && adapters.length === 5 ? 5 : srcDir ? 3 : 0,
    5,
    `.agents/src=${yesStr(srcDir)}, adapters=${adapters.join(",")}`,
  );
  const installer = readText(join(root, "bin", "agents-scaffold.sh"));
  const lifeTokens = ["--dry-run", "--update", "--uninstall", ".scaffold.json"].filter((t) => installer.includes(t));
  const cLife = makeCheck(
    "lifecycle",
    "Reversible, idempotent lifecycle",
    roundHalfUp(5 * lifeTokens.length, 4),
    5,
    `present: ${lifeTokens.join(", ")}`,
  );
  const offCount = [
    join(root, "bin", "agents-scaffold.cmd"),
    join(root, "scripts", "make-offline-bundle.sh"),
    join(root, "docs", "OFFLINE_INSTALL.md"),
    join(root, "docs", "OFFLINE_INSTALL.en.md"),
  ].filter(isFile).length;
  const cOff = makeCheck("offline_windows", "Air-gapped and Windows readiness", offCount, 4, `${offCount}/4 artifacts present`);
  addCat("architecture", "Architecture & Enforcement", [cOOB, cArch, cLife, cOff]);

  // 2. Testing, CI & Automated Checks (20)
  const testsDir = join(root, "tests");
  const batsN = countFiles(testsDir, (n) => n.endsWith(".bats"));
  const pyN = countFiles(testsDir, (n) => n.startsWith("test_") && n.endsWith(".py"));
  const tsN = countFiles(testsDir, (n) => n.endsWith(".test.ts"));
  const smokeOK = isFile(join(testsDir, "smoke-install.sh"));
  const suiteHits = [batsN > 0, pyN > 0, tsN > 0, smokeOK].filter(Boolean).length;
  const cSuites = makeCheck(
    "test_suites",
    "Core test suites",
    suiteHits === 4 ? 6 : roundHalfUp(6 * suiteHits, 4),
    6,
    `bats=${batsN}, py=${pyN}, bun_ts=${tsN}, smoke=${boolStr(smokeOK)}`,
  );
  const testYML = readText(join(root, ".github", "workflows", "test.yml"));
  const platforms = ["ubuntu-latest", "macos-latest", "windows-latest"].filter((p) => testYML.includes(p));
  const cXplat = makeCheck(
    "cross_platform_ci",
    "Cross-platform CI",
    platforms.length === 3 ? 5 : roundHalfUp(5 * platforms.length, 3),
    5,
    `runners: ${platforms.join(", ")}`,
  );
  const linters = ["shellcheck", "ruff", "actionlint"].filter((l) => testYML.includes(l));
  const cLint = makeCheck(
    "static_analysis_ci",
    "Static analysis CI",
    linters.length === 3 ? 5 : roundHalfUp(5 * linters.length, 3),
    5,
    `tools: ${linters.join(", ")}`,
  );
  const driftCount = [docNumOK, relOK, kgOK, bpOK].filter(Boolean).length;
  const cDrift = makeCheck(
    "drift_gates",
    "Automated drift gates",
    driftCount,
    4,
    `doc-numbers=${okStr(docNumOK)}; related-repos=${okStr(relOK)}; knowledge-graph=${okStr(kgOK)}; build-plugins=${okStr(bpOK)}`,
  );
  addCat("testing", "Testing, CI & Automated Checks", [cSuites, cXplat, cLint, cDrift]);

  // 3. Evidence-Based Trust (15)
  const cHM = makeCheck("matrix_check", "Harness matrix consistency", hmNoExpOK ? 5 : 0, 5, hmNoExpMsg);
  const cliH = parseCliHarnesses(root);
  const matrixPath = join(root, "docs", "harness-matrix.json");
  let matrixData: { policy?: { full_max_age_days?: number }; harnesses?: { id: string }[] } = {};
  if (existsSync(matrixPath)) {
    try {
      matrixData = JSON.parse(readText(matrixPath));
    } catch {
      matrixData = {};
    }
  }
  const matrixIDs = (matrixData.harnesses ?? []).map((h) => h.id);
  const missingH = cliH.filter((h) => !matrixIDs.includes(h));
  const covPts = cliH.length > 0 ? roundHalfUp(6 * (cliH.length - missingH.length), cliH.length) : 0;
  const covDetail =
    `${cliH.length - missingH.length}/${cliH.length} covered` + (missingH.length > 0 ? ` (missing: ${missingH.join(", ")})` : "");
  const cCov = makeCheck("harness_coverage", "Harness matrix coverage", covPts, 6, covDetail);
  const policyOK = Boolean(matrixData.policy?.full_max_age_days);
  const wfOK = isFile(join(root, ".github", "workflows", "harness-matrix.yml"));
  const expPts = (policyOK && wfOK ? 2 : 0) + (hmExpOK ? 2 : 0);
  const cExp = makeCheck(
    "expiry_policy",
    "Full-tier expiry policy",
    expPts,
    4,
    `policy=${boolStr(policyOK)}, workflow=${boolStr(wfOK)}, check=${hmExpOK ? "OK" : hmExpMsg}`,
  );
  addCat("evidence", "Evidence-Based Trust", [cHM, cCov, cExp]);

  // 4. Documentation, Consistency & Onboarding (20)
  const reqDocs = [
    "README.md",
    "README.ko.md",
    "README.zh.md",
    "README.ja.md",
    "docs/OPTIONS.md",
    "docs/OPTIONS.en.md",
    "docs/INTERNALS.md",
    "docs/INTERNALS.en.md",
    "docs/TROUBLESHOOTING.md",
    "docs/TROUBLESHOOTING.en.md",
    "docs/SKILLS.md",
    "docs/SKILLS.en.md",
    "docs/OFFLINE_INSTALL.md",
    "docs/OFFLINE_INSTALL.en.md",
    "docs/PRESET_SPEC.md",
  ];
  const presentDocs = reqDocs.filter((p) => isFile(join(root, p))).length;
  const cDocs = makeCheck(
    "core_docs",
    "Multilingual README & core docs",
    roundHalfUp(6 * presentDocs, reqDocs.length),
    6,
    `${presentDocs}/${reqDocs.length} present`,
  );
  const linkPts = (docNumOK ? 2 : 0) + (kgOK ? 2 : 0) + (relOK ? 2 : 0);
  const cLinks = makeCheck("doc_integrity", "Doc numbers & link integrity", linkPts, 6, `doc-numbers=${docNumMsg}; kg=${kgMsg}; related=${relMsg}`);
  const agentsYAML = readText(join(root, "AGENTS.yaml"));
  const contrib = readText(join(root, "CONTRIBUTING.md"));
  const staleYD = ["docs/INTERNALS.md", "docs/INTERNALS.en.md", "docs/INTERNALS.ja.md", "docs/INTERNALS.zh.md", "docs/index.html"].filter((p) =>
    /\byd-\*/.test(readText(join(root, p))),
  );
  let hygienePts = 4;
  const hygieneIssues: string[] = [];
  if (!agentsYAML.includes("path: harnesses")) {
    hygienePts -= 2;
    hygieneIssues.push("AGENTS.yaml missing harnesses node");
  }
  if (staleYD.length > 0) {
    hygienePts -= 1;
    hygieneIssues.push(`stale yd-* in ${staleYD.join(", ")}`);
  }
  if (contrib.includes(".claude/skills/dok3-writer-kr")) {
    hygienePts -= 1;
    hygieneIssues.push("stale path in CONTRIBUTING.md");
  }
  const cHygiene = makeCheck(
    "metadata_hygiene",
    "Metadata & drift hygiene",
    hygienePts,
    4,
    hygieneIssues.length === 0 ? "clean" : hygieneIssues.join("; "),
  );
  const llmsTxt = readText(join(root, "docs", "llms.txt"));
  const indexHTML = readText(join(root, "docs", "index.html"));
  const allMentioned = cliH.length > 0 && cliH.every((h) => llmsTxt.includes(h) && indexHTML.includes(h));
  const discPts = (llmsTxt ? 1 : 0) + (indexHTML ? 1 : 0) + (allMentioned ? 2 : 0);
  const cDisc = makeCheck(
    "discoverability",
    "External & LLM discoverability",
    discPts,
    4,
    `llms.txt=${yesStr(Boolean(llmsTxt))}, index.html=${yesStr(Boolean(indexHTML))}, all_harnesses=${boolStr(allMentioned)}`,
  );
  addCat("documentation", "Documentation, Consistency & Onboarding", [cDocs, cLinks, cHygiene, cDisc]);

  // 5. Security, Safety & Governance (15)
  const govCount = ["LICENSE", "SECURITY.md", "CONTRIBUTING.md", "CODE_OF_CONDUCT.md"].filter((p) => isFile(join(root, p))).length;
  const cGov = makeCheck("governance", "Open-source governance", govCount, 4, `${govCount}/4 present`);
  const secMD = readText(join(root, "SECURITY.md"));
  const pinOK =
    installer.includes("AGENTS_SCAFFOLD_REF") &&
    installer.includes("AGENTS_SCAFFOLD_SHA256") &&
    secMD.includes("AGENTS_SCAFFOLD_REF") &&
    secMD.includes("AGENTS_SCAFFOLD_SHA256");
  const cPin = makeCheck("pinned_install", "Pinned & verified install", pinOK ? 4 : 0, 4, pinOK ? "REF+SHA256 supported" : "missing pin/verify support");
  const persistOK = testYML.includes("persist-credentials: false");
  const roOK = testYML.includes("contents: read");
  const cCISec = makeCheck(
    "ci_security",
    "CI security hygiene",
    (persistOK ? 2 : 0) + (roOK ? 2 : 0),
    4,
    `persist-credentials=${boolStr(persistOK)}, read-only=${boolStr(roOK)}`,
  );
  const settingsTxt = readText(join(root, ".claude", "settings.json"));
  const denyOK = settingsTxt.includes('"deny"') && preCommit.includes(".env");
  const cSafe = makeCheck(
    "agent_defaults",
    "Safe agent defaults",
    denyOK ? 3 : 0,
    3,
    denyOK ? "settings deny + pre-commit .env block" : "missing deny or .env block",
  );
  addCat("security", "Security, Safety & Governance", [cGov, cPin, cCISec, cSafe]);

  // 6. Release & Operational Maturity (10)
  const tplOK = isDir(join(root, ".github", "ISSUE_TEMPLATE")) && isFile(join(root, ".github", "PULL_REQUEST_TEMPLATE.md"));
  const cTpl = makeCheck("templates", "Issue & PR templates", tplOK ? 3 : 0, 3, tplOK ? "present" : "missing issue/PR templates");
  const relFilesOK = isFile(join(root, "CHANGELOG.md")) && isFile(join(root, ".github", "workflows", "release.yml"));
  const cRel = makeCheck("release_wf", "Changelog & release workflow", relFilesOK ? 3 : 0, 3, relFilesOK ? "present" : "missing CHANGELOG or release.yml");
  const version = parseScaffoldVersion(root);
  const tagName = version ? `v${version}` : "";
  let tagExists = false;
  if (tagName) {
    const [okGit, outGit] = runCmd(root, "git", ["tag", "--list", tagName]);
    tagExists = okGit && outGit.trim() === tagName;
  }
  const cTag = makeCheck(
    "release_tag",
    "Tagged release matching SCAFFOLD_VERSION",
    tagExists ? 4 : 1,
    4,
    tagExists ? `tag ${tagName} exists` : `tag ${tagName || "<unknown>"} not released yet`,
  );
  addCat("release", "Release & Operational Maturity", [cTpl, cRel, cTag]);

  const total = categories.reduce((a, c) => a + c.score, 0);
  const maxTotal = categories.reduce((a, c) => a + c.max_score, 0);
  return {
    version,
    total,
    max_total: maxTotal,
    grade: gradeFor(total),
    categories,
    findings,
  };
}

export function renderText(r: Report): string {
  const lines: string[] = [`agents-scaffold evaluation: ${r.total}/${r.max_total} (Grade ${r.grade})`];
  if (r.version) lines.push(`version: ${r.version}`);
  lines.push("");
  for (const cat of r.categories) {
    lines.push(`- ${cat.title}: ${cat.score}/${cat.max_score}`);
    for (const chk of cat.checks) {
      const mark = chk.status === "pass" ? "PASS" : chk.status === "partial" ? "PART" : "FAIL";
      lines.push(`    [${mark}] ${chk.label}: ${chk.score}/${chk.max_score} — ${chk.detail}`);
    }
  }
  if (r.findings.length > 0) {
    lines.push("");
    lines.push("Deductions:");
    for (const item of r.findings) lines.push(`  - ${item}`);
  }
  return lines.join("\n");
}

export function main(argv: string[]): number {
  let rootArg = "";
  let asJson = false;
  let minScore: number | null = null;

  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === "--json") {
      asJson = true;
    } else if (a === "--root") {
      rootArg = argv[++i] ?? "";
    } else if (a === "--min-score") {
      const parsed = Number.parseInt(argv[++i] ?? "", 10);
      if (Number.isNaN(parsed)) {
        process.stderr.write("Error: --min-score requires an integer\n");
        return 2;
      }
      minScore = parsed;
    } else {
      process.stderr.write(`Error: unknown option '${a}'\n`);
      return 2;
    }
  }

  let root: string;
  try {
    root = rootArg ? resolve(rootArg) : findRepoRoot();
  } catch (err) {
    process.stderr.write(`Error: ${(err as Error).message}\n`);
    return 2;
  }

  const report = evaluate(root);
  if (asJson) {
    process.stdout.write(JSON.stringify(report, null, 2) + "\n");
  } else {
    process.stdout.write(renderText(report) + "\n");
  }

  if (minScore !== null && report.total < minScore) {
    return 1;
  }
  return 0;
}

if (import.meta.main) {
  process.exit(main(process.argv.slice(2)));
}
