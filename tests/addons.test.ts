// Contracts for opt-in manifests and installer ownership receipts (#220, #240).
// Port of tests/test_addons.py. Run: bun test tests/addons.test.ts
import { afterEach, beforeEach, describe, expect, test } from "bun:test";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import {
  ADDON_IDS,
  CLAUDE_SETTINGS,
  HARNESSES,
  type Py,
  type PyDict,
  STATE_REL,
  digest,
  io,
  loadManifest,
  loadState,
  ouroborosMcp,
  plan,
  readJson,
  removeOwned,
  saveState,
  syncClaude,
  syncFiles,
  syncMcp,
} from "../harnesses/addons.ts";

const ROOT = join(import.meta.dir, "..");

/** Python model value → plain JS for assertions. */
function plain(v: Py | undefined): unknown {
  if (typeof v === "bigint") return Number(v);
  if (Array.isArray(v)) return v.map(plain);
  if (v instanceof Map) return Object.fromEntries([...v].map(([k, x]) => [k, plain(x)]));
  return v;
}

const readPlain = (path: string) => plain(readJson(path)) as Record<string, any>;

function capture(fn: () => void): string {
  const previous = io.out;
  let text = "";
  io.out = (s) => {
    text += s;
  };
  try {
    fn();
  } finally {
    io.out = previous;
  }
  return text;
}

let root: string;
let target: string;
let manifests: string;
let receipt: string;
const rel = ".agents/skills/fixture/SKILL.md";
let route: Record<string, any>;
let config: Record<string, any>;

beforeEach(() => {
  root = mkdtempSync(join(tmpdir(), "addons-"));
  target = join(root, "project");
  mkdirSync(target);
  manifests = join(root, "manifests");
  mkdirSync(manifests);
  receipt = join(target, STATE_REL);
  route = { via: "files", scope: "project", files: { [rel]: "SKILL.md" } };
  config = {
    schema_version: 1,
    id: "impeccable",
    source: { kind: "bundled", pin: "1.0" },
    license: "MIT",
    components: ["skills"],
    targets: Object.fromEntries(HARNESSES.map((h) => [h, route])),
    unsupported: { hooks: [...HARNESSES] },
    verify: "Fixture skill is visible.",
    conflicts: ["dok3-grill-me"],
  };
});

afterEach(() => rmSync(root, { recursive: true, force: true }));

function writeManifest(conf: unknown = config): void {
  writeFileSync(join(manifests, "impeccable.json"), JSON.stringify(conf));
}

function writePayload(pin: string, value: string): void {
  const source = join(manifests, "payload", "impeccable", pin, "SKILL.md");
  mkdirSync(dirname(source), { recursive: true });
  writeFileSync(source, value);
}

function sync(dry = false): string {
  const state = loadState(receipt);
  return capture(() => {
    const [desired, enabled, claude] = plan(manifests, ["impeccable"], "all", dry, target);
    syncClaude(target, receipt, state, claude, dry);
    syncFiles(target, receipt, state, desired, enabled, dry);
  });
}

const clone = <T>(v: T): T => JSON.parse(JSON.stringify(v));

describe("addons", () => {
  test("manifests cover each harness and explicit modes", () => {
    const directory = join(ROOT, "presets", "addons");
    const stems = readdirSync(directory)
      .filter((f) => f.endsWith(".json"))
      .map((f) => f.slice(0, -5))
      .sort();
    expect(new Set(stems)).toEqual(new Set(ADDON_IDS));
    for (const stem of stems) {
      const item = loadManifest(directory, stem);
      expect(new Set((item.get("targets") as PyDict).keys())).toEqual(new Set(HARNESSES));
    }
  });

  test("claude settings update and remove owned keys", () => {
    config.source = { kind: "marketplace", repo: "pbakaus/impeccable", pin: "v1" };
    const guide = { via: "guide", scope: "on-demand", message: "Follow the upstream setup." };
    config.targets = Object.fromEntries(HARNESSES.map((h) => [h, guide]));
    config.targets.claude = { via: "claude-plugin", scope: "project" };
    writeManifest();

    const settings = join(target, CLAUDE_SETTINGS);
    mkdirSync(dirname(settings));
    const original = { permissions: { deny: ["Read(.env)"] }, enabledPlugins: { "other@local": true } };
    writeFileSync(settings, JSON.stringify(original));
    expect(sync(true)).toContain("Would set");
    expect(readPlain(settings)).toEqual(original);
    expect(existsSync(receipt)).toBe(false);

    sync();
    const market = "impeccable";
    const plugin = "impeccable@impeccable";
    let registered = readPlain(settings);
    expect(registered.enabledPlugins[plugin]).toBe(true);
    expect(registered.extraKnownMarketplaces[market].source.ref).toBe("v1");
    expect(registered.permissions).toEqual(original.permissions);

    config.source.pin = "v2";
    writeManifest();
    sync();
    registered = readPlain(settings);
    expect(registered.extraKnownMarketplaces[market].source.ref).toBe("v2");
    registered.enabledPlugins[plugin] = false;
    writeFileSync(settings, JSON.stringify(registered));
    sync();
    expect(readPlain(settings).enabledPlugins[plugin]).toBe(false);
    const state = loadState(receipt);
    capture(() => syncClaude(target, receipt, state, new Map(), false));
    expect(readPlain(settings)).toEqual(registered);
  });

  test("claude keeps existing marketplace and does not enable its plugin", () => {
    const ref = new Map<string, Py>([
      ["source", "github"],
      ["repo", "pbakaus/impeccable"],
      ["ref", "v2"],
    ]);
    const desired: PyDict = new Map<string, Py>([
      ["extraKnownMarketplaces", new Map([["source", ref]])],
      ["enabledPlugins", true],
    ]);
    const settings = join(target, CLAUDE_SETTINGS);
    mkdirSync(dirname(settings));
    const existing = {
      extraKnownMarketplaces: { impeccable: { source: { source: "github", repo: "pbakaus/impeccable", ref: "v1" } } },
    };
    writeFileSync(settings, JSON.stringify(existing));
    const state = loadState(receipt);
    capture(() => syncClaude(target, receipt, state, new Map([["impeccable", desired]]), false));
    expect(readPlain(settings)).toEqual(existing);
    expect(existsSync(receipt)).toBe(false);
  });

  test("project MCP pin preview, update and uninstall", () => {
    const path = join(target, ".opencode/opencode.json");
    mkdirSync(dirname(path));
    const original = { model: "project/model", mcp: { team: { enabled: false } } };
    writeFileSync(path, JSON.stringify(original));
    const first: PyDict = new Map<string, Py>([
      ["opencode", ouroborosMcp("opencode", "0.51.13")],
      ["pi", ouroborosMcp("pi", "0.51.13")],
    ]);
    const state = loadState(receipt);
    capture(() => syncMcp(target, receipt, state, first, true));
    expect(existsSync(receipt)).toBe(false);
    expect(readPlain(path)).toEqual(original);

    capture(() => syncMcp(target, receipt, state, first, false));
    expect(readPlain(path).mcp.ouroboros).toEqual(plain(first.get("opencode")));
    expect((plain(first.get("opencode")) as any).command.slice(-4)).toEqual(["--runtime", "pi", "--llm-backend", "pi"]);
    const pi = join(target, ".pi/mcp.json");
    expect(readPlain(pi).mcpServers.ouroboros.args).toContain("ouroboros-ai[mcp]==0.51.13");
    const second: PyDict = new Map([...first.keys()].map((h) => [h, ouroborosMcp(h, "0.52.0")]));
    capture(() => syncMcp(target, receipt, state, second, false));
    expect(readPlain(path).mcp.ouroboros).toEqual(plain(second.get("opencode")));

    const modified = readPlain(path);
    modified.mcp.ouroboros = { enabled: false };
    writeFileSync(path, JSON.stringify(modified));
    capture(() => syncMcp(target, receipt, state, new Map(), false));
    expect(existsSync(pi)).toBe(false);
    expect(readPlain(path)).toEqual(modified);
  });

  test("project MCP does not override existing OpenCode entry", () => {
    writeFileSync(join(target, "opencode.json"), '{"mcp":{"ouroboros":{"enabled":false}}}');
    capture(() =>
      syncMcp(target, receipt, loadState(receipt), new Map([["opencode", ouroborosMcp("opencode", "0.51.13")]]), false),
    );
    expect(existsSync(join(target, ".opencode/opencode.json"))).toBe(false);
    expect(existsSync(receipt)).toBe(false);
  });

  test("rejects unknown harness and missing scope", () => {
    let invalid = clone(config);
    invalid.targets.unknown = route;
    writeManifest(invalid);
    expect(() => loadManifest(manifests, "impeccable")).toThrow(/expected fields/);
    invalid = clone(config);
    delete invalid.targets.claude.scope;
    writeManifest(invalid);
    expect(() => loadManifest(manifests, "impeccable")).toThrow(/expected fields/);
  });

  test("rejects paths outside skill directory and duplicate keys", () => {
    for (const bad of [".mcp.json", ".agents/skills/../escape.md", ".agents/skills/tool/.git/config", ".agents/skills/tool/NUL.txt"]) {
      route.files = { [bad]: "SKILL.md" };
      writeManifest();
      expect(() => loadManifest(manifests, "impeccable")).toThrow();
    }
    writeFileSync(join(manifests, "impeccable.json"), '{"schema_version": 1, "schema_version": 2}');
    expect(() => loadManifest(manifests, "impeccable")).toThrow(/duplicate key/);
  });

  test("dry run reports paths and conflicts without writing", () => {
    writeManifest();
    writePayload("1.0", "first");
    const output = sync(true);
    expect(output).toContain(rel);
    expect(output).toContain("Overlapping skill triggers: dok3-grill-me");
    expect(readdirSync(target)).toEqual([]);
  });

  test("updates owned files and keeps local changes", () => {
    writeManifest();
    writePayload("1.0", "first");
    sync();
    const dest = join(target, rel);
    expect(readFileSync(dest, "utf8")).toBe("first");
    config.source.pin = "2.0";
    writeManifest();
    writePayload("2.0", "second");
    sync();
    expect(readFileSync(dest, "utf8")).toBe("second");
    writeFileSync(dest, "local");
    config.source.pin = "3.0";
    writeManifest();
    writePayload("3.0", "third");
    expect(sync()).toContain("locally changed");
    expect(readFileSync(dest, "utf8")).toBe("local");
    const state = loadState(receipt);
    const output = capture(() => removeOwned(target, state, (state.get("files") as PyDict).keys(), false));
    expect(output).toContain("locally changed");
    expect(readFileSync(dest, "utf8")).toBe("local");
  });

  test("matching existing file is never claimed", () => {
    writeManifest();
    writePayload("1.0", "same");
    const dest = join(target, rel);
    mkdirSync(dirname(dest), { recursive: true });
    writeFileSync(dest, "same");
    sync();
    expect((loadState(receipt).get("files") as PyDict).size).toBe(0);
    expect(readFileSync(dest, "utf8")).toBe("same");
  });

  test("recovers receipt with pending checksum", () => {
    writeManifest();
    writePayload("1.0", "first");
    sync();
    const state = loadState(receipt);
    const entry = (state.get("files") as PyDict).get(rel) as PyDict;
    (entry.get("hashes") as Py[]).push(digest(new TextEncoder().encode("second")));
    saveState(receipt, state);
    config.source.pin = "2.0";
    writeManifest();
    writePayload("2.0", "second");
    sync();
    expect(readFileSync(join(target, rel), "utf8")).toBe("second");
    const hashes = ((loadState(receipt).get("files") as PyDict).get(rel) as PyDict).get("hashes");
    expect(hashes).toEqual([digest(new TextEncoder().encode("second"))]);
  });

  test("symlinked destination is rejected before install", () => {
    writeManifest();
    writePayload("1.0", "first");
    const outside = join(root, "outside");
    mkdirSync(outside);
    symlinkSync(outside, join(target, ".agents"), "dir");
    expect(() => sync()).toThrow(/symlink in managed path/);
    expect(readdirSync(outside)).toEqual([]);
  });

  test("receipt JSON matches json.dumps(indent=2, sort_keys=True) byte for byte", () => {
    writeManifest();
    writePayload("1.0", "first");
    sync();
    const text = readFileSync(receipt, "utf8");
    const hash = digest(new TextEncoder().encode("first"));
    expect(text).toBe(
      `{\n  "enabled": [\n    "impeccable"\n  ],\n  "files": {\n    "${rel}": {\n      "addon": "impeccable",\n` +
        `      "hashes": [\n        "${hash}"\n      ]\n    }\n  },\n  "schema_version": 1\n}\n`,
    );
  });
});
