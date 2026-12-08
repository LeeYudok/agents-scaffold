#!/usr/bin/env bun
/**
 * 플러그인 사본과 스킬 목록을 skills.yaml 그룹에서 만들고 드리프트를 검사한다.
 *
 * 스킬 원본은 LeeYudok/skills 의 skills/<이름>/ 이고 이 리포의 skills/·skills.yaml 은 그 동기화 사본이다(#183).
 * 그룹은 skills.yaml 에 있다(skills#272). 스킬 목록의 단일 원본은 skills.yaml 이다(#234).
 * 아래를 생성한다.
 *
 *   plugins/{skills,toolbox}/skills/        ← common·personal 그룹의 스킬 사본
 *   plugins/{skills,review,toolbox}/index.js ← OpenCode 진입점(opencode-plugin-entry.js)
 *   스킬 목록이 들어가는 설명             ← marketplace.json, 각 플러그인의 .claude-plugin·.antigravity-plugin
 *                                            plugin.json 의 description, README.md 의 생성 블록
 *
 * 설명의 머리말과 그 밖의 매니페스트 필드, review 스킬은 agents-scaffold 에서 관리한다.
 *
 * 사용:
 *   bun scripts/dev/build-plugins.ts --check   # 차이가 있으면 1
 *   bun scripts/dev/build-plugins.ts           # 다시 만든다
 */

import {
  cpSync,
  existsSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readdirSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { basename, dirname, join, relative, resolve } from "node:path";

export const ROOT = resolve(import.meta.dir, "..", "..");

/** 스킬 사본을 담는 플러그인 → skills.yaml 그룹, 설명 머리말. */
export const PLUGINS: Record<string, { group: string; intro: string }> = {
  skills: { group: "common", intro: "agents-scaffold 의 범용 스킬" },
  toolbox: { group: "personal", intro: "agents-scaffold 의 옵트인 스킬(메인테이너 환경 전용)" },
};
export const ALL_PLUGINS = ["skills", "review", "toolbox"] as const;
const MANIFESTS = [".claude-plugin/plugin.json", ".antigravity-plugin/plugin.json"];
const MARKETPLACE = ".claude-plugin/marketplace.json";
export const README_START = "<!-- skills:start — scripts/dev/build-plugins.ts 가 skills.yaml 에서 생성한다 -->";
export const README_END = "<!-- skills:end -->";
const FORBIDDEN_DUPES = [".claude/skills", "presets/skills/personal/.claude/skills"];
const IGNORED_NAMES = new Set(["__pycache__", ".DS_Store", "node_modules"]);

export type Groups = Map<string, string[]>;

function ignored(name: string): boolean {
  return IGNORED_NAMES.has(name) || name.endsWith(".pyc");
}

/** skills.yaml 의 `그룹:` 과 `  - 이름` 줄만 읽는다. 주석과 빈 줄은 건너뛴다. */
export function parseGroups(text: string): Groups {
  const groups: Groups = new Map();
  let cur: string | undefined;
  for (const raw of text.split("\n")) {
    const ln = raw.split("#", 1)[0].trimEnd();
    if (ln === "") continue;
    if (!ln.startsWith(" ") && ln.endsWith(":")) {
      cur = ln.slice(0, -1).trim();
      groups.set(cur, []);
    } else if (ln.trimStart().startsWith("- ") && cur !== undefined) {
      groups.get(cur)!.push(ln.trimStart().slice(2).trim());
    }
  }
  return groups;
}

export function loadGroups(root: string = ROOT): Groups {
  return parseGroups(readFileSync(join(root, "skills.yaml"), "utf8"));
}

function names(groups: Groups, plugin: string): string[] {
  return groups.get(PLUGINS[plugin].group) ?? [];
}

/** 플러그인 description. 스킬 이름은 skills.yaml 순서 그대로 쓴다. */
export function description(groups: Groups, plugin: string): string {
  const list = names(groups, plugin);
  return `${PLUGINS[plugin].intro} ${list.length}개 — ${list.join("·")}. 한국어 전용.`;
}

/** README 의 생성 블록(표식 포함). */
export function readmeBlock(groups: Groups, plugin: string): string {
  const { group } = PLUGINS[plugin];
  const list = names(groups, plugin);
  const lines = [
    README_START,
    `스킬 ${list.length}개(skills.yaml 그룹 \`${group}\`):`,
    "",
    ...list.map((n) => `- \`${n}\``),
    README_END,
  ];
  return lines.join("\n");
}

function jsonText(value: unknown): string {
  return JSON.stringify(value, null, 2) + "\n";
}

/** 설명이 들어가는 파일의 기대 내용. 경로(ROOT 기준) → 텍스트. */
export function expectedTexts(groups: Groups, root: string = ROOT): Map<string, string> {
  const out = new Map<string, string>();
  const market = JSON.parse(readFileSync(join(root, MARKETPLACE), "utf8"));
  for (const entry of market.plugins as { name: string; description: string }[]) {
    if (entry.name in PLUGINS) entry.description = description(groups, entry.name);
  }
  out.set(MARKETPLACE, jsonText(market));
  for (const plugin of Object.keys(PLUGINS)) {
    for (const m of MANIFESTS) {
      const path = join("plugins", plugin, m);
      const manifest = JSON.parse(readFileSync(join(root, path), "utf8"));
      manifest.description = description(groups, plugin);
      out.set(path, jsonText(manifest));
    }
    const readme = join("plugins", plugin, "README.md");
    const text = readFileSync(join(root, readme), "utf8");
    const start = text.indexOf(README_START);
    const end = text.indexOf(README_END);
    if (start < 0 || end < start) {
      throw new Error(`${readme} 에 생성 블록 표식(${README_START} … ${README_END})이 없다`);
    }
    out.set(readme, text.slice(0, start) + readmeBlock(groups, plugin) + text.slice(end + README_END.length));
  }
  return out;
}

/** 스킬 사본과 OpenCode 진입점을 destRoot(plugins/ 에 해당) 아래에 만든다. */
export function build(destRoot: string, groups: Groups, root: string = ROOT): void {
  for (const plugin of Object.keys(PLUGINS)) {
    const out = join(destRoot, plugin, "skills");
    rmSync(out, { recursive: true, force: true });
    mkdirSync(out, { recursive: true });
    for (const name of names(groups, plugin)) {
      // 폴더 없는 이름은 건너뛴다 — check 가 [MANIFEST] 로 보고한다.
      if (!existsSync(join(root, "skills", name, "SKILL.md"))) continue;
      cpSync(join(root, "skills", name), join(out, name), {
        recursive: true,
        dereference: true,
        filter: (src) => !ignored(basename(src)),
      });
    }
  }
  const entry = readFileSync(join(root, "scripts", "dev", "opencode-plugin-entry.js"));
  for (const plugin of ALL_PLUGINS) {
    mkdirSync(join(destRoot, plugin), { recursive: true });
    writeFileSync(join(destRoot, plugin, "index.js"), entry);
  }
}

function sameFile(a: string, b: string): boolean {
  return readFileSync(a).equals(readFileSync(b));
}

/** 두 트리의 차이: `+` a 에만, `-` b 에만, `~` 내용이 다름. */
export function diffTree(a: string, b: string): string[] {
  const list = (d: string) => new Set(readdirSync(d).filter((n) => !ignored(n)));
  const left = list(a);
  const right = list(b);
  const out: string[] = [];
  for (const n of [...left].sort()) {
    if (!right.has(n)) {
      out.push(`+ ${join(a, n)}`);
      continue;
    }
    const la = lstatSync(join(a, n));
    const lb = lstatSync(join(b, n));
    if (la.isDirectory() && lb.isDirectory()) out.push(...diffTree(join(a, n), join(b, n)));
    else if (la.isDirectory() !== lb.isDirectory() || !sameFile(join(a, n), join(b, n))) out.push(`~ ${join(a, n)}`);
  }
  for (const n of [...right].sort()) if (!left.has(n)) out.push(`- ${join(b, n)}`);
  return out;
}

function symlinksUnder(dir: string): string[] {
  const out: string[] = [];
  for (const n of readdirSync(dir)) {
    const p = join(dir, n);
    const st = lstatSync(p);
    if (st.isSymbolicLink()) out.push(p);
    else if (st.isDirectory()) out.push(...symlinksUnder(p));
  }
  return out;
}

export function check(groups: Groups, root: string = ROOT): string[] {
  const errors: string[] = [];
  for (const d of FORBIDDEN_DUPES) {
    if (existsSync(join(root, d)) || isSymlink(join(root, d))) {
      errors.push(`[DUPLICATE] 중복 디렉터리/링크가 남아 있다: ${d}`);
    }
  }
  const folders = new Set(
    readdirSync(join(root, "skills")).filter((n) => existsSync(join(root, "skills", n, "SKILL.md"))),
  );
  const listed = [...groups.values()].flat();
  const listedSet = new Set(listed);
  const onlyListed = [...listedSet].filter((n) => !folders.has(n)).sort();
  const onlyFolder = [...folders].filter((n) => !listedSet.has(n)).sort();
  if (onlyListed.length || onlyFolder.length || listed.length !== listedSet.size) {
    errors.push(
      `[MANIFEST] skills.yaml 과 skills/ 가 다르다: 목록에만 ${JSON.stringify(onlyListed)}, 폴더에만 ${JSON.stringify(onlyFolder)}`,
    );
  }

  const tmp = mkdtempSync(join(tmpdir(), "build-plugins-"));
  try {
    build(tmp, groups, root);
    for (const plugin of Object.keys(PLUGINS)) {
      const want = join(tmp, plugin, "skills");
      const have = join(root, "plugins", plugin, "skills");
      if (!existsSync(have)) {
        errors.push(`[MISSING] ${relative(root, have)} 가 없다 — build-plugins.ts 를 돌린다`);
        continue;
      }
      for (const p of symlinksUnder(have)) errors.push(`[SYMLINK] 플러그인 안에 심링크 금지: ${relative(root, p)}`);
      const d = diffTree(want, have);
      if (d.length) {
        errors.push(`[DRIFT] ${relative(root, have)} 가 원본과 다르다 (${d.length}건) — build-plugins.ts 를 돌린다`);
      }
    }
    for (const plugin of ALL_PLUGINS) {
      const have = join(root, "plugins", plugin, "index.js");
      if (!existsSync(have) || !sameFile(join(tmp, plugin, "index.js"), have)) {
        errors.push(`[DRIFT] ${relative(root, have)} — build-plugins.ts 를 돌린다`);
      }
    }
  } finally {
    rmSync(tmp, { recursive: true, force: true });
  }

  let texts: Map<string, string>;
  try {
    texts = expectedTexts(groups, root);
  } catch (e) {
    errors.push(`[LIST] ${(e as Error).message}`);
    return errors;
  }
  for (const [path, want] of texts) {
    if (readFileSync(join(root, path), "utf8") !== want) {
      errors.push(`[LIST] ${path} 의 스킬 목록이 skills.yaml 과 다르다 — build-plugins.ts 를 돌린다`);
    }
  }
  return errors;
}

function isSymlink(p: string): boolean {
  try {
    return lstatSync(p).isSymbolicLink();
  } catch {
    return false;
  }
}

export function main(argv: string[], root: string = ROOT): number {
  const unknown = argv.filter((a) => a !== "--check");
  if (unknown.length) {
    console.error(`오류: 알 수 없는 인자 ${unknown.join(" ")}\n사용: bun scripts/dev/build-plugins.ts [--check]`);
    return 2;
  }
  const groups = loadGroups(root);
  if (!argv.includes("--check")) {
    build(join(root, "plugins"), groups, root);
    for (const [path, text] of expectedTexts(groups, root)) {
      mkdirSync(dirname(join(root, path)), { recursive: true });
      writeFileSync(join(root, path), text);
    }
  }
  const errors = check(groups, root);
  if (errors.length) {
    for (const e of errors) console.error(e);
    return 1;
  }
  const total = Object.keys(PLUGINS).reduce((n, p) => n + names(groups, p).length, 0);
  console.log(`OK: 플러그인 사본·스킬 목록 ${total}개 스킬 (common·personal) skills.yaml 과 같음`);
  return 0;
}

if (import.meta.main) process.exit(main(process.argv.slice(2)));
