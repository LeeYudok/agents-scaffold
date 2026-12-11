#!/usr/bin/env bun
/**
 * Opt-in add-on resolver (#220, #240) — bun and node: standard modules only.
 *
 * Resolves the add-on manifests in presets/addons/*.json and tracks the project files the installer
 * creates for them in the receipt .agents/.scaffold-addons.json. bin/agents-scaffold.sh calls it.
 *
 *   bun harnesses/addons.ts <operation> --source DIR --target DIR --harness HARNESS
 *                           [--addon ID]... [--dry-run] [--stage DIR]
 *
 *   operation  validate        check the selected and recorded add-ons without printing or writing
 *              sync            print the plan and install, update or remove owned settings and files
 *              uninstall       remove every owned setting and file, then the receipt
 *              record-mirrors  record checksums of the .claude/skills copies of owned skill files
 *              stage-claude    copy the owned Claude plugin settings into --stage/.claude/settings.json
 *   --harness  claude, codex, agy, pi, opencode, hermes or all
 *   --addon    pae, dok3orchestrator, impeccable, ecc, superpowers or ouroboros (repeatable)
 *
 * Progress goes to stdout. Errors print "Error: <message>" to stderr and exit 1. Argument errors print
 * the usage to stderr and exit 2. CLAUDE_CONFIG_DIR (default ~/.claude) and PATH feed the guide checks.
 *
 * This file is a port of addons.py (#240). It keeps that version's output, exit codes and file formats
 * byte for byte, so JSON values follow the Python model: objects are Maps (insertion order, no
 * integer-key reordering), integers are bigint, floats are number, and JSON is read and written by the
 * hand-written decoder and encoder below (duplicate keys rejected, Python float and escape formatting).
 * stdout is buffered like Python's when it is not a terminal, so "Error:" lands before buffered progress.
 */

import { createHash, randomInt } from "node:crypto";
import {
  accessSync,
  chmodSync,
  closeSync,
  constants,
  linkSync,
  lstatSync,
  mkdirSync,
  openSync,
  readFileSync,
  readlinkSync,
  renameSync,
  statSync,
  unlinkSync,
  writeSync,
} from "node:fs";
import { constants as osConstants, homedir } from "node:os";

// ---------------------------------------------------------------------------------------------
// Python value model

export type Py = null | boolean | bigint | number | string | Py[] | PyDict;
export type PyDict = Map<string, Py>;

export class PyValueError extends Error {}
export class PyOSError extends Error {
  constructor(
    readonly code: string,
    message: string,
  ) {
    super(message);
  }
}
class ArgExit extends Error {
  constructor(
    readonly status: number,
    readonly stdout: string,
    readonly stderr: string,
  ) {
    super("argparse exit");
  }
}

const isDict = (v: unknown): v is PyDict => v instanceof Map;
const isStr = (v: unknown): v is string => typeof v === "string";

/** Python truthiness. */
function truthy(v: Py | undefined): boolean {
  if (v === undefined || v === null || v === false || v === 0 || v === 0n || v === "") return false;
  if (Array.isArray(v)) return v.length > 0;
  if (isDict(v)) return v.size > 0;
  return true;
}

function numeric(v: Py): bigint | number | null {
  if (typeof v === "boolean") return v ? 1n : 0n;
  if (typeof v === "bigint" || typeof v === "number") return v;
  return null;
}

/** Python ==. NaN compares equal to itself because json shares one NaN object and containers check identity. */
export function pyEq(a: Py | undefined, b: Py | undefined): boolean {
  if (a === undefined) a = null;
  if (b === undefined) b = null;
  const na = numeric(a);
  const nb = numeric(b);
  if (na !== null || nb !== null) {
    if (na === null || nb === null) return false;
    if (typeof na === "bigint" && typeof nb === "bigint") return na === nb;
    if (typeof na === "number" && typeof nb === "number") return na === nb || (Number.isNaN(na) && Number.isNaN(nb));
    const [i, f] = typeof na === "bigint" ? [na, nb as number] : [nb as bigint, na as number];
    return Number.isInteger(f) && BigInt(f) === i;
  }
  if (a === null || b === null) return a === b;
  if (isStr(a) || isStr(b)) return a === b;
  if (Array.isArray(a) && Array.isArray(b)) return a.length === b.length && a.every((x, k) => pyEq(x, b[k]));
  if (isDict(a) && isDict(b)) {
    if (a.size !== b.size) return false;
    for (const [k, v] of a) if (!b.has(k) || !pyEq(v, b.get(k))) return false;
    return true;
  }
  return false;
}

const pyIn = (v: Py | undefined, list: Py[]): boolean => list.some((x) => pyEq(x, v));

function cmpCodePoints(a: string, b: string): number {
  const x = Array.from(a);
  const y = Array.from(b);
  for (let k = 0; k < Math.min(x.length, y.length); k++) {
    const d = x[k].codePointAt(0)! - y[k].codePointAt(0)!;
    if (d) return d;
  }
  return x.length - y.length;
}

const sorted = (values: Iterable<string>): string[] => [...values].sort(cmpCodePoints);

// Characters for which Python's str.isspace() is true.
const PY_SPACE = new Set([..."\t\n\x0b\x0c\r\x1c\x1d\x1e\x1f \x85\xa0     　"]);
for (let c = 0x2000; c <= 0x200a; c++) PY_SPACE.add(String.fromCharCode(c));
/** Python's `not s.strip()`. */
const blank = (s: string): boolean => [...s].every((c) => PY_SPACE.has(c));

const NON_PRINTABLE = /^[\p{Cc}\p{Cf}\p{Cs}\p{Co}\p{Cn}\p{Zl}\p{Zp}\p{Zs}]$/u;

/** Python repr() of a str. */
export function pyRepr(s: string): string {
  const quote = s.includes("'") && !s.includes('"') ? '"' : "'";
  let out = quote;
  for (const c of s) {
    const cp = c.codePointAt(0)!;
    if (c === quote || c === "\\") out += "\\" + c;
    else if (c === "\t") out += "\\t";
    else if (c === "\n") out += "\\n";
    else if (c === "\r") out += "\\r";
    else if (cp < 0x20 || cp === 0x7f) out += "\\x" + cp.toString(16).padStart(2, "0");
    else if (cp < 0x7f || !NON_PRINTABLE.test(c)) out += c;
    else if (cp <= 0xff) out += "\\x" + cp.toString(16).padStart(2, "0");
    else if (cp <= 0xffff) out += "\\u" + cp.toString(16).padStart(4, "0");
    else out += "\\U" + cp.toString(16).padStart(8, "0");
  }
  return out + quote;
}

// ---------------------------------------------------------------------------------------------
// Filesystem helpers with pathlib semantics and Python OSError messages

const STRERROR: Record<string, string> = {
  EPERM: "Operation not permitted",
  ENOENT: "No such file or directory",
  EIO: "Input/output error",
  EBADF: "Bad file descriptor",
  EACCES: "Permission denied",
  EBUSY: process.platform === "darwin" ? "Resource busy" : "Device or resource busy",
  EEXIST: "File exists",
  EXDEV: "Cross-device link",
  ENOTDIR: "Not a directory",
  EISDIR: "Is a directory",
  EINVAL: "Invalid argument",
  ETXTBSY: "Text file busy",
  EFBIG: "File too large",
  ENOSPC: "No space left on device",
  EROFS: "Read-only file system",
  EMLINK: "Too many links",
  ELOOP: "Too many levels of symbolic links",
  ENAMETOOLONG: "File name too long",
  ENOTEMPTY: "Directory not empty",
  EDQUOT: process.platform === "darwin" ? "Disc quota exceeded" : "Disk quota exceeded",
};

function osError(e: unknown, path: string, path2?: string): unknown {
  const code = (e as { code?: unknown })?.code;
  if (typeof code !== "string" || !/^E[A-Z0-9]+$/.test(code)) return e;
  const errno = (osConstants.errno as Record<string, number>)[code] ?? 0;
  const text = STRERROR[code] ?? (e as Error).message;
  const names = pyRepr(path) + (path2 === undefined ? "" : ` -> ${pyRepr(path2)}`);
  return new PyOSError(code, `[Errno ${errno}] ${text}: ${names}`);
}

function fsCall<T>(fn: () => T, path: string, path2?: string): T {
  try {
    return fn();
  } catch (e) {
    throw osError(e, path, path2);
  }
}

const IGNORED = new Set(["ENOENT", "ENOTDIR", "EBADF", "ELOOP"]);

/** pathlib's stat-based predicates: ignorable errors mean false, the rest raise. */
function statOr(path: string, follow: boolean): ReturnType<typeof statSync> | null {
  try {
    return follow ? statSync(path) : lstatSync(path);
  } catch (e) {
    const code = (e as { code?: string }).code;
    if (code && IGNORED.has(code)) return null;
    throw osError(e, path);
  }
}
const exists = (p: string) => statOr(p, true) !== null;
const isFile = (p: string) => statOr(p, true)?.isFile() ?? false;
const isDir = (p: string) => statOr(p, true)?.isDirectory() ?? false;
const isSymlink = (p: string) => statOr(p, false)?.isSymbolicLink() ?? false;

function splitRoot(p: string): [string, string[]] {
  const root = p.startsWith("/") ? (p.startsWith("//") && !p.startsWith("///") ? "//" : "/") : "";
  return [root, p.split("/").filter((x) => x && x !== ".")];
}

/** str(PurePosixPath(p)). */
function pnorm(p: string): string {
  const [root, parts] = splitRoot(p);
  return root + parts.join("/") || ".";
}

/** Path(a) / b / ... */
function pjoin(a: string, ...rest: string[]): string {
  let path = a;
  for (const b of rest) path = b.startsWith("/") ? b : `${path}/${b}`;
  return pnorm(path);
}

function parentOf(p: string): string {
  const [root, parts] = splitRoot(p);
  if (!parts.length) return pnorm(p);
  return root + parts.slice(0, -1).join("/") || ".";
}

function nameOf(p: string): string {
  const parts = splitRoot(p)[1];
  return parts.length ? parts[parts.length - 1] : "";
}

/** Path.mkdir(parents=True, exist_ok=True). */
function mkdirParents(path: string, parents = true): void {
  try {
    mkdirSync(path, 0o777);
  } catch (e) {
    const code = (e as { code?: string }).code;
    if (code === "ENOENT") {
      if (!parents || parentOf(path) === path) throw osError(e, path);
      mkdirParents(parentOf(path));
      mkdirParents(path, false);
    } else if (!isDir(path)) {
      throw osError(e, path);
    }
  }
}

// posixpath helpers for Path.resolve()
function posixSplit(p: string): [string, string] {
  const i = p.lastIndexOf("/") + 1;
  let head = p.slice(0, i);
  const tail = p.slice(i);
  if (head && head !== "/".repeat(head.length)) head = head.replace(/\/+$/, "");
  return [head, tail];
}

function posixJoin(a: string, ...rest: string[]): string {
  let path = a;
  for (const b of rest) {
    if (b.startsWith("/")) path = b;
    else if (!path || path.endsWith("/")) path += b;
    else path += "/" + b;
  }
  return path;
}

function normpath(p: string): string {
  if (!p) return ".";
  const initial = p.startsWith("/") ? (p.startsWith("//") && !p.startsWith("///") ? 2 : 1) : 0;
  const out: string[] = [];
  for (const c of p.split("/")) {
    if (!c || c === ".") continue;
    if (c !== ".." || (!initial && !out.length) || (out.length && out[out.length - 1] === "..")) out.push(c);
    else if (out.length) out.pop();
  }
  return "/".repeat(initial) + out.join("/") || ".";
}

function joinRealpath(path: string, rest: string, seen: Map<string, string | null>): [string, boolean] {
  if (rest.startsWith("/")) {
    rest = rest.slice(1);
    path = "/";
  }
  while (rest) {
    const cut = rest.indexOf("/");
    const name = cut < 0 ? rest : rest.slice(0, cut);
    rest = cut < 0 ? "" : rest.slice(cut + 1);
    if (!name || name === ".") continue;
    if (name === "..") {
      if (path) {
        const [head, tail] = posixSplit(path);
        path = tail === ".." ? posixJoin(head, "..", "..") : head;
      } else {
        path = "..";
      }
      continue;
    }
    const newpath = posixJoin(path, name);
    let link = false;
    try {
      link = lstatSync(newpath).isSymbolicLink();
    } catch {
      link = false;
    }
    if (!link) {
      path = newpath;
      continue;
    }
    if (seen.has(newpath)) {
      const cached = seen.get(newpath)!;
      if (cached !== null) {
        path = cached;
        continue;
      }
      return [posixJoin(newpath, rest), false];
    }
    seen.set(newpath, null);
    const target = fsCall(() => readlinkSync(newpath, "utf8"), newpath);
    const [resolved, ok] = joinRealpath(path, target, seen);
    if (!ok) return [posixJoin(resolved, rest), false];
    path = resolved;
    seen.set(newpath, resolved);
  }
  return [path, true];
}

/** Path(p).resolve() (non-strict). */
function resolvePath(p: string): string {
  const [path] = joinRealpath("", pnorm(p), new Map());
  const abs = normpath(path.startsWith("/") ? path : posixJoin(process.cwd(), path));
  try {
    statSync(abs);
  } catch (e) {
    if ((e as { code?: string }).code === "ELOOP") throw new Error(`RuntimeError: Symlink loop from ${pyRepr(abs)}`);
  }
  return abs;
}

/** shutil.which(cmd) for a bare command name. */
function which(cmd: string): string | null {
  const env = process.env.PATH;
  const path = env ?? (process.platform === "darwin" ? "/usr/bin:/bin:/usr/sbin:/sbin" : "/bin:/usr/bin");
  if (!path) return null;
  const seen = new Set<string>();
  for (const dir of path.split(":")) {
    if (seen.has(dir)) continue;
    seen.add(dir);
    const name = posixJoin(dir, cmd);
    try {
      statSync(name);
      accessSync(name, constants.F_OK | constants.X_OK);
      if (!statSync(name).isDirectory()) return name;
    } catch {
      // not usable
    }
  }
  return null;
}

function readBytes(path: string): Uint8Array {
  return fsCall(() => readFileSync(path), path);
}

function unlink(path: string): void {
  fsCall(() => unlinkSync(path), path);
}

// ---------------------------------------------------------------------------------------------
// JSON decoding (json.loads with object_pairs_hook rejecting duplicate keys)

class JSONDecodeError extends PyValueError {
  constructor(msg: string, doc: string[], pos: number) {
    let line = 1;
    let last = -1;
    for (let k = 0; k < pos; k++) {
      if (doc[k] === "\n") {
        line++;
        last = k;
      }
    }
    super(`${msg}: line ${line} column ${pos - last} (char ${pos})`);
  }
}

class StopIter {
  constructor(readonly idx: number) {}
}

/** bytes.decode("utf-8") with Python's error message. */
function decodeUtf8(data: Uint8Array): string {
  try {
    return new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(data);
  } catch {
    // fall through to locate the error like CPython does
  }
  const cont = (b: number | undefined) => b !== undefined && b >= 0x80 && b <= 0xbf;
  let k = 0;
  while (k < data.length) {
    const b = data[k];
    let need = 0;
    let lo = 0x80;
    let hi = 0xbf;
    if (b < 0x80) {
      k++;
      continue;
    } else if (b >= 0xc2 && b <= 0xdf) need = 1;
    else if (b >= 0xe0 && b <= 0xef) {
      need = 2;
      if (b === 0xe0) lo = 0xa0;
      if (b === 0xed) hi = 0x9f;
    } else if (b >= 0xf0 && b <= 0xf4) {
      need = 3;
      if (b === 0xf0) lo = 0x90;
      if (b === 0xf4) hi = 0x8f;
    } else {
      throw utf8Error(data, k, k + 1, "invalid start byte");
    }
    for (let j = 1; j <= need; j++) {
      const c = data[k + j];
      if (c === undefined) throw utf8Error(data, k, data.length, "unexpected end of data");
      const ok = j === 1 ? c >= lo && c <= hi : cont(c);
      if (!ok) throw utf8Error(data, k, k + j, "invalid continuation byte");
    }
    k += need + 1;
  }
  return new TextDecoder("utf-8", { ignoreBOM: true }).decode(data);
}

function utf8Error(data: Uint8Array, start: number, end: number, reason: string): PyValueError {
  if (end - start === 1) {
    const byte = data[start].toString(16).padStart(2, "0");
    return new PyValueError(`'utf-8' codec can't decode byte 0x${byte} in position ${start}: ${reason}`);
  }
  return new PyValueError(`'utf-8' codec can't decode bytes in position ${start}-${end - 1}: ${reason}`);
}

const WS = new Set([" ", "\t", "\n", "\r"]);
const SIMPLE_ESCAPES = new Map(Object.entries({ '"': '"', "\\": "\\", "/": "/", b: "\b", f: "\f", n: "\n", r: "\r", t: "\t" }));
const isDigit = (c: string | undefined) => c !== undefined && c >= "0" && c <= "9" && c.length === 1;
const HEX: Record<string, number> = {};
for (const [k, c] of [..."0123456789abcdef"].entries()) HEX[c] = k;
for (const [k, c] of [..."ABCDEF"].entries()) HEX[c] = 10 + k;

export function parseJson(text: string, fileName: string): Py {
  const s = Array.from(text);
  const n = s.length;
  const skip = (k: number) => {
    while (k < n && WS.has(s[k])) k++;
    return k;
  };

  const scanString = (start: number): [string, number] => {
    const begin = start - 1;
    let end = start;
    let out = "";
    for (;;) {
      let next = end;
      let c = "";
      for (; next < n; next++) {
        c = s[next];
        if (c === '"' || c === "\\") break;
        if (c.codePointAt(0)! <= 0x1f) throw new JSONDecodeError("Invalid control character at", s, next);
      }
      if (next >= n || (c !== '"' && c !== "\\")) throw new JSONDecodeError("Unterminated string starting at", s, begin);
      out += s.slice(end, next).join("");
      next++;
      if (c === '"') return [out, next];
      if (next === n) throw new JSONDecodeError("Unterminated string starting at", s, begin);
      c = s[next];
      if (c !== "u") {
        end = next + 1;
        const escaped = SIMPLE_ESCAPES.get(c);
        if (escaped === undefined) throw new JSONDecodeError("Invalid \\escape", s, end - 2);
        out += escaped;
        continue;
      }
      next++;
      end = next + 4;
      if (end >= n) throw new JSONDecodeError("Invalid \\uXXXX escape", s, next - 1);
      let code = 0;
      for (; next < end; next++) {
        const d = HEX[s[next]];
        if (d === undefined) throw new JSONDecodeError("Invalid \\uXXXX escape", s, end - 5);
        code = (code << 4) | d;
      }
      if (code >= 0xd800 && code <= 0xdbff && end + 6 < n && s[next++] === "\\" && s[next++] === "u") {
        let low = 0;
        end += 6;
        for (; next < end; next++) {
          const d = HEX[s[next]];
          if (d === undefined) throw new JSONDecodeError("Invalid \\uXXXX escape", s, end - 5);
          low = (low << 4) | d;
        }
        if (low >= 0xdc00 && low <= 0xdfff) code = 0x10000 + ((code - 0xd800) << 10) + (low - 0xdc00);
        else end -= 6;
      }
      out += String.fromCodePoint(code);
    }
  };

  const matchNumber = (start: number): [Py, number] => {
    let idx = start;
    const last = n - 1;
    if (s[idx] === "-") {
      idx++;
      if (idx > last) throw new StopIter(start);
    }
    const c = s[idx];
    if (c.length === 1 && c >= "1" && c <= "9") {
      idx++;
      while (idx <= last && isDigit(s[idx])) idx++;
    } else if (c === "0") {
      idx++;
    } else {
      throw new StopIter(start);
    }
    let float = false;
    if (idx < last && s[idx] === "." && isDigit(s[idx + 1])) {
      float = true;
      idx += 2;
      while (idx <= last && isDigit(s[idx])) idx++;
    }
    if (idx < last && (s[idx] === "e" || s[idx] === "E")) {
      const eStart = idx;
      idx++;
      if (idx < last && (s[idx] === "-" || s[idx] === "+")) idx++;
      while (idx <= last && isDigit(s[idx])) idx++;
      if (isDigit(s[idx - 1])) float = true;
      else idx = eStart;
    }
    const literal = s.slice(start, idx).join("");
    if (float) return [Number(literal), idx];
    const digits = literal.replace("-", "").length;
    if (digits > 4300) {
      throw new PyValueError(
        `Exceeds the limit (4300 digits) for integer string conversion: value has ${digits} digits; ` +
          "use sys.set_int_max_str_digits() to increase the limit",
      );
    }
    return [BigInt(literal), idx];
  };

  const parseObject = (start: number): [Py, number] => {
    const pairs: [string, Py][] = [];
    let idx = skip(start);
    if (idx >= n || s[idx] !== "}") {
      for (;;) {
        if (idx >= n || s[idx] !== '"') {
          throw new JSONDecodeError("Expecting property name enclosed in double quotes", s, idx);
        }
        const [key, afterKey] = scanString(idx + 1);
        idx = skip(afterKey);
        if (idx >= n || s[idx] !== ":") throw new JSONDecodeError("Expecting ':' delimiter", s, idx);
        idx = skip(idx + 1);
        const [value, afterValue] = scanOnce(idx);
        pairs.push([key, value]);
        idx = skip(afterValue);
        if (idx < n && s[idx] === "}") break;
        if (idx >= n || s[idx] !== ",") throw new JSONDecodeError("Expecting ',' delimiter", s, idx);
        idx = skip(idx + 1);
      }
    }
    const result: PyDict = new Map();
    for (const [key, value] of pairs) {
      if (result.has(key)) throw new PyValueError(`duplicate key ${pyRepr(key)} in ${fileName}`);
      result.set(key, value);
    }
    return [result, idx + 1];
  };

  const parseArray = (start: number): [Py, number] => {
    const items: Py[] = [];
    let idx = skip(start);
    if (idx >= n || s[idx] !== "]") {
      for (;;) {
        const [value, after] = scanOnce(idx);
        items.push(value);
        idx = skip(after);
        if (idx < n && s[idx] === "]") break;
        if (idx >= n || s[idx] !== ",") throw new JSONDecodeError("Expecting ',' delimiter", s, idx);
        idx = skip(idx + 1);
      }
    }
    return [items, idx + 1];
  };

  const word = (idx: number, w: string) => idx + w.length - 1 < n && s.slice(idx, idx + w.length).join("") === w;

  const scanOnce = (idx: number): [Py, number] => {
    if (idx >= n) throw new StopIter(idx);
    switch (s[idx]) {
      case '"':
        return scanString(idx + 1);
      case "{":
        return parseObject(idx + 1);
      case "[":
        return parseArray(idx + 1);
      case "n":
        if (word(idx, "null")) return [null, idx + 4];
        break;
      case "t":
        if (word(idx, "true")) return [true, idx + 4];
        break;
      case "f":
        if (word(idx, "false")) return [false, idx + 5];
        break;
      case "N":
        if (word(idx, "NaN")) return [NaN, idx + 3];
        break;
      case "I":
        if (word(idx, "Infinity")) return [Infinity, idx + 8];
        break;
      case "-":
        if (word(idx, "-Infinity")) return [-Infinity, idx + 9];
        break;
    }
    return matchNumber(idx);
  };

  if (n && s[0] === "﻿") throw new JSONDecodeError("Unexpected UTF-8 BOM (decode using utf-8-sig)", s, 0);
  let value: Py;
  let end: number;
  try {
    [value, end] = scanOnce(skip(0));
  } catch (e) {
    if (e instanceof StopIter) throw new JSONDecodeError("Expecting value", s, e.idx);
    throw e;
  }
  end = skip(end);
  if (end !== n) throw new JSONDecodeError("Extra data", s, end);
  return value;
}

export function readJson(path: string): Py {
  // Path.read_text() decodes UTF-8 and translates universal newlines.
  const text = decodeUtf8(readBytes(path)).replace(/\r\n?/g, "\n");
  return parseJson(text, nameOf(path));
}

// ---------------------------------------------------------------------------------------------
// JSON encoding (json.dumps with indent=2)

function floatRepr(x: number): string {
  if (Number.isNaN(x)) return "NaN";
  if (x === Infinity) return "Infinity";
  if (x === -Infinity) return "-Infinity";
  if (x === 0) return Object.is(x, -0) ? "-0.0" : "0.0";
  const sign = x < 0 ? "-" : "";
  const [mantissa, exponent] = Math.abs(x).toExponential().split("e");
  const digits = mantissa.replace(".", "");
  const exp = Number(exponent);
  const point = exp + 1;
  if (point > 16 || point <= -4) {
    const m = digits.length > 1 ? `${digits[0]}.${digits.slice(1)}` : digits;
    return `${sign}${m}e${exp < 0 ? "-" : "+"}${String(Math.abs(exp)).padStart(2, "0")}`;
  }
  if (point <= 0) return `${sign}0.${"0".repeat(-point)}${digits}`;
  if (point >= digits.length) return `${sign}${digits}${"0".repeat(point - digits.length)}.0`;
  return `${sign}${digits.slice(0, point)}.${digits.slice(point)}`;
}

const SHORT_ESCAPES: Record<string, string> = {
  '"': '\\"',
  "\\": "\\\\",
  "\b": "\\b",
  "\f": "\\f",
  "\n": "\\n",
  "\r": "\\r",
  "\t": "\\t",
};

function encodeString(s: string, ascii: boolean): string {
  let out = '"';
  for (let k = 0; k < s.length; k++) {
    const c = s[k];
    const unit = s.charCodeAt(k);
    if (c in SHORT_ESCAPES) out += SHORT_ESCAPES[c];
    else if (unit < 0x20 || (ascii && unit > 0x7e)) out += "\\u" + unit.toString(16).padStart(4, "0");
    else out += c;
  }
  return out + '"';
}

export function dumps(value: Py, sortKeys: boolean, ascii: boolean): string {
  const encode = (v: Py, level: number): string => {
    if (v === null) return "null";
    if (v === true) return "true";
    if (v === false) return "false";
    if (typeof v === "bigint") return v.toString();
    if (typeof v === "number") return floatRepr(v);
    if (isStr(v)) return encodeString(v, ascii);
    const inner = "  ".repeat(level + 1);
    const close = "\n" + "  ".repeat(level) + (Array.isArray(v) ? "]" : "}");
    if (Array.isArray(v)) {
      if (!v.length) return "[]";
      return "[\n" + v.map((x) => inner + encode(x, level + 1)).join(",\n") + close;
    }
    if (!v.size) return "{}";
    const keys = sortKeys ? sorted(v.keys()) : [...v.keys()];
    return "{\n" + keys.map((k) => `${inner}${encodeString(k, ascii)}: ${encode(v.get(k)!, level + 1)}`).join(",\n") + close;
  };
  return encode(value, 0);
}

/** str.encode("utf-8"): lone surrogates are an error. */
function encodeUtf8(text: string): Uint8Array {
  let position = 0;
  for (const c of text) {
    const cp = c.codePointAt(0)!;
    if (cp >= 0xd800 && cp <= 0xdfff) {
      const escaped = "\\u" + cp.toString(16).padStart(4, "0");
      throw new PyValueError(
        `'utf-8' codec can't encode character '${escaped}' in position ${position}: surrogates not allowed`,
      );
    }
    position++;
  }
  return new TextEncoder().encode(text);
}

// ---------------------------------------------------------------------------------------------
// Output (Python print to a buffered stdout)

class PyStdout {
  private buffer = "";
  write(text: string): void {
    if (process.stdout.isTTY) {
      writeSync(1, text);
      return;
    }
    this.buffer += text;
    if (Buffer.byteLength(this.buffer) > 8192) this.flush();
  }
  flush(): void {
    if (this.buffer) writeSync(1, this.buffer);
    this.buffer = "";
  }
}

const stdout = new PyStdout();
/** Where print() goes. Tests replace io.out to capture output. */
export const io = { out: (text: string) => stdout.write(text), err: (text: string) => void writeSync(2, text) };
const print = (line: string) => io.out(line + "\n");

// ---------------------------------------------------------------------------------------------
// Add-on logic (one function per addons.py function)

export const HARNESSES = ["claude", "codex", "agy", "pi", "opencode", "hermes"] as const;
const COMPONENTS = ["skills", "agents", "commands", "hooks", "mcp", "plugin", "binary"];
export const ADDON_IDS = ["pae", "dok3orchestrator", "impeccable", "ecc", "superpowers", "ouroboros"] as const;
export const STATE_REL = ".agents/.scaffold-addons.json";
const SKILL_ROOT = ".agents/skills/";
export const CLAUDE_SETTINGS = ".claude/settings.json";
const CLAUDE_MARKETS: Record<string, string> = { impeccable: "impeccable", superpowers: "superpowers-dev", ouroboros: "ouroboros" };
const CLAUDE_FIELDS = ["extraKnownMarketplaces", "enabledPlugins"];
const MCP_CONFIGS: Record<string, [string, string]> = { pi: [".pi/mcp.json", "mcpServers"], opencode: [".opencode/opencode.json", "mcp"] };
const PORTABLE_PART = /^[A-Za-z0-9_.-]+$/;
const DIGEST = /^[a-f0-9]{64}$/;
const RESERVED = new Set(["con", "prn", "aux", "nul"]);
for (const kind of ["com", "lpt"]) for (let k = 1; k < 10; k++) RESERVED.add(`${kind}${k}`);

const has = (obj: Record<string, unknown>, key: string) => Object.prototype.hasOwnProperty.call(obj, key);
const get = (d: PyDict, key: string, fallback: Py): Py => (d.has(key) ? d.get(key)! : fallback);
const dict = (d: Py | undefined): PyDict => d as PyDict;

function setdefaultDict(d: PyDict, key: string): PyDict {
  if (!d.has(key)) d.set(key, new Map());
  return d.get(key) as PyDict;
}

export function parts(value: Py): string[] {
  if (!isStr(value)) throw new PyValueError("expected a relative path");
  const segments = value.split("/");
  if (
    segments.some(
      (part) =>
        !PORTABLE_PART.test(part) ||
        [".", "..", ".git"].includes(part.toLowerCase()) ||
        part.endsWith(".") ||
        RESERVED.has(part.split(".")[0].toLowerCase()),
    )
  ) {
    throw new PyValueError(`invalid project path: ${value}`);
  }
  return segments;
}

export function projectPath(root: string, relative: Py): string {
  let path = root;
  for (const part of parts(relative)) {
    path = pjoin(path, part);
    if (isSymlink(path)) throw new PyValueError(`symlink in managed path: ${relative}`);
  }
  return path;
}

function skillPath(path: string): string {
  const segments = parts(path);
  if (segments.length < 4 || !path.startsWith(SKILL_ROOT)) {
    throw new PyValueError(`add-on skill files must be under ${SKILL_ROOT}<name>/: ${path}`);
  }
  return path;
}

function requireKeys(obj: Py | undefined, required: readonly string[], optional: readonly string[] = []): void {
  const ok =
    isDict(obj) &&
    required.every((k) => obj.has(k)) &&
    [...obj.keys()].every((k) => required.includes(k) || optional.includes(k));
  if (!ok) throw new PyValueError(`expected fields ${required.join(", ")}`);
}

function stringList(value: Py | undefined, allowed?: readonly string[]): void {
  if (!Array.isArray(value) || value.some((x) => !isStr(x) || !x)) {
    throw new PyValueError("expected a list of nonempty strings");
  }
  const items = value as string[];
  if (new Set(items).size !== items.length || (allowed !== undefined && !items.every((x) => allowed.includes(x)))) {
    throw new PyValueError("invalid or duplicate list entries");
  }
}

export function loadManifest(directory: string, addon: string): PyDict {
  if (!(ADDON_IDS as readonly string[]).includes(addon)) throw new PyValueError(`unknown add-on: ${addon}`);
  const path = pjoin(directory, `${addon}.json`);
  if (!isFile(path)) throw new PyValueError(`add-on ${addon} is not available in this scaffold release`);
  let config: PyDict;
  try {
    const raw = readJson(path);
    requireKeys(raw, ["schema_version", "id", "source", "license", "components", "targets", "unsupported", "verify", "conflicts"]);
    config = dict(raw);
    if (config.get("schema_version") !== 1n || config.get("id") !== addon) {
      throw new PyValueError("invalid schema version or add-on ID");
    }
    const source = config.get("source");
    requireKeys(source, ["kind", "pin"], ["repo"]);
    const src = dict(source);
    if (!["bundled", "github", "local", "marketplace"].includes(src.get("kind") as string)) {
      throw new PyValueError("invalid source kind");
    }
    const pin = src.get("pin");
    if (!isStr(pin) || blank(pin)) throw new PyValueError("source pin is required");
    if (src.has("repo")) {
      const repo = src.get("repo");
      if (!isStr(repo) || !/^[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+$/.test(repo)) {
        throw new PyValueError("source repo must be owner/name");
      }
    }
    for (const field of ["license", "verify"]) {
      const value = config.get(field);
      if (!isStr(value) || blank(value)) throw new PyValueError(`${field} must be nonempty`);
    }
    stringList(config.get("components"), COMPONENTS);
    stringList(config.get("conflicts"));
    requireKeys(config.get("unsupported"), [], COMPONENTS);
    for (const harnesses of dict(config.get("unsupported")).values()) stringList(harnesses, HARNESSES);
    requireKeys(config.get("targets"), HARNESSES);
    for (const [harness, route] of dict(config.get("targets"))) {
      validateRoute(route);
      const r = dict(route);
      const kind = src.get("kind");
      if (r.get("via") === "files" && kind !== "bundled") throw new PyValueError("file routes require a bundled source");
      if (
        r.get("via") === "claude-plugin" &&
        (harness !== "claude" || !has(CLAUDE_MARKETS, addon) || kind !== "marketplace" || !src.has("repo") || !PORTABLE_PART.test(pin))
      ) {
        throw new PyValueError("Claude plugins require a pinned GitHub marketplace and a Claude target");
      }
      if (
        r.get("via") === "project-mcp" &&
        (addon !== "ouroboros" || !has(MCP_CONFIGS, harness) || !/^v\p{Nd}+\.\p{Nd}+\.\p{Nd}+$/u.test(pin))
      ) {
        throw new PyValueError("project MCP requires a pinned Ouroboros release and a supported target");
      }
    }
  } catch (e) {
    if (e instanceof PyValueError) throw new PyValueError(`${nameOf(path)}: ${e.message}`);
    throw e;
  }
  return config;
}

function validateRoute(route: Py): void {
  requireKeys(route, ["via", "scope"], ["message", "files", "check"]);
  const r = dict(route);
  const via = r.get("via");
  const scope = r.get("scope");
  const message = r.get("message");
  if (via === "guide") {
    if (!["user", "on-demand", "project"].includes(scope as string)) throw new PyValueError("invalid guide scope");
    if (!isStr(message) || blank(message) || r.has("files")) {
      throw new PyValueError("guide must have a message and no file mappings");
    }
    if (r.has("check") && !["pae-marketplace", "dok3orchestrator"].includes(r.get("check") as string)) {
      throw new PyValueError("unknown local check");
    }
  } else if (via === "files") {
    if (scope !== "project" || r.has("check") || r.has("message")) throw new PyValueError("file routes must be project scoped");
    const files = r.get("files");
    if (!isDict(files) || !files.size) throw new PyValueError("file route requires source/destination mappings");
    for (const [dest, source] of files) {
      skillPath(dest);
      parts(source);
    }
  } else if (via === "claude-plugin") {
    requireKeys(route, ["via", "scope"]);
    if (scope !== "project") throw new PyValueError("Claude plugin routes must be project scoped");
  } else if (via === "project-mcp") {
    requireKeys(route, ["via", "scope", "message"]);
    if (scope !== "project" || !isStr(message) || blank(message)) {
      throw new PyValueError("project MCP routes require project scope and setup instructions");
    }
  } else {
    throw new PyValueError("invalid installation route");
  }
}

export function loadState(path: string): PyDict {
  if (!exists(path)) {
    return new Map<string, Py>([
      ["schema_version", 1n],
      ["enabled", []],
      ["files", new Map()],
    ]);
  }
  const raw = readJson(path);
  requireKeys(raw, ["schema_version", "enabled", "files"], ["claude", "mcp"]);
  const state = dict(raw);
  if (state.get("schema_version") !== 1n) throw new PyValueError("unsupported add-on receipt schema");
  stringList(state.get("enabled"), ADDON_IDS);
  const enabled = state.get("enabled") as string[];
  const files = state.get("files");
  if (!isDict(files)) throw new PyValueError("invalid add-on file receipts");
  for (const [relative, receipt] of files) {
    skillPath(relative);
    requireKeys(receipt, ["addon", "hashes"], ["mirror"]);
    const r = dict(receipt);
    if (!enabled.includes(r.get("addon") as string)) throw new PyValueError(`missing receipt owner: ${relative}`);
    stringList(r.get("hashes"));
    const hashes = r.get("hashes") as string[];
    if (hashes.length < 1 || hashes.length > 2 || !hashes.every((x) => DIGEST.test(x))) {
      throw new PyValueError(`invalid file checksum: ${relative}`);
    }
    if (r.has("mirror")) {
      const mirror = r.get("mirror");
      if (!isStr(mirror) || !DIGEST.test(mirror)) throw new PyValueError(`invalid Claude copy checksum: ${relative}`);
    }
  }
  const claude = get(state, "claude", new Map());
  requireKeys(claude, [], Object.keys(CLAUDE_MARKETS));
  for (const [addon, entries] of dict(claude)) {
    requireKeys(entries, [], CLAUDE_FIELDS);
    if (!enabled.includes(addon) || !truthy(entries)) throw new PyValueError("invalid Claude plugin receipt");
    for (const [field, versions] of dict(entries)) {
      if (!Array.isArray(versions) || versions.length < 1 || versions.length > 2) {
        throw new PyValueError("invalid Claude setting versions");
      }
      for (const value of versions) {
        if (field === "enabledPlugins") {
          if (value !== true) throw new PyValueError("invalid Claude plugin activation");
        } else {
          requireKeys(value, ["source"]);
          requireKeys(dict(value).get("source"), ["source", "repo", "ref"]);
        }
      }
    }
  }
  const mcp = get(state, "mcp", new Map());
  requireKeys(mcp, [], Object.keys(MCP_CONFIGS));
  for (const receipt of dict(mcp).values()) {
    requireKeys(receipt, ["created", "values"]);
    const r = dict(receipt);
    const values = r.get("values");
    if (
      !enabled.includes("ouroboros") ||
      typeof r.get("created") !== "boolean" ||
      !Array.isArray(values) ||
      values.length < 1 ||
      values.length > 2 ||
      !values.every(isDict)
    ) {
      throw new PyValueError("invalid project MCP receipt");
    }
  }
  return state;
}

const TEMP_CHARS = "abcdefghijklmnopqrstuvwxyz0123456789_";

function atomicWrite(path: string, data: Uint8Array, mode: number | null = null, create = false): void {
  const dir = parentOf(path);
  mkdirParents(dir);
  // tempfile.NamedTemporaryFile(dir=..., prefix=".scaffold-", delete=False)
  const flags = constants.O_RDWR | constants.O_CREAT | constants.O_EXCL | (constants.O_NOFOLLOW ?? 0);
  let scratch = "";
  let fd = -1;
  for (let attempt = 0; attempt < 10000 && fd < 0; attempt++) {
    const suffix = Array.from({ length: 8 }, () => TEMP_CHARS[randomInt(TEMP_CHARS.length)]).join("");
    scratch = pjoin(dir, `.scaffold-${suffix}`);
    try {
      fd = openSync(scratch, flags, 0o600);
    } catch (e) {
      if ((e as { code?: string }).code !== "EEXIST") throw osError(e, scratch);
    }
  }
  if (fd < 0) throw new PyOSError("EEXIST", `[Errno ${osConstants.errno.EEXIST}] No usable temporary file name found`);
  try {
    try {
      let written = 0;
      while (written < data.length) written += writeSync(fd, data, written);
    } finally {
      closeSync(fd);
    }
    if (mode !== null) fsCall(() => chmodSync(scratch, mode), scratch);
    if (create) {
      // An existing path must never be adopted or overwritten during a fresh copy.
      fsCall(() => linkSync(scratch, path), scratch, path);
    } else {
      fsCall(() => renameSync(scratch, path), scratch, path);
    }
  } finally {
    if (exists(scratch)) unlink(scratch);
  }
}

export function saveState(path: string, state: PyDict): void {
  atomicWrite(path, encodeUtf8(dumps(state, true, true) + "\n"));
}

export function digest(data: Uint8Array): string {
  return createHash("sha256").update(data).digest("hex");
}

function fileHash(path: string): string | null {
  return isFile(path) ? digest(readBytes(path)) : null;
}

function guideStatus(check: Py | undefined): string {
  if (check === "pae-marketplace") {
    const configDir = process.env.CLAUDE_CONFIG_DIR ?? pjoin(homedir(), ".claude");
    const registry = pjoin(configDir, "plugins", "known_marketplaces.json");
    let local: boolean;
    try {
      const marketplaces = isFile(registry) ? readJson(registry) : new Map();
      // dict.get on a non-dict raises AttributeError, which the Python version reports as unreadable.
      if (!isDict(marketplaces)) throw new PyValueError("not an object");
      const entry = get(marketplaces, "pae-tools", new Map());
      if (!isDict(entry)) throw new PyValueError("not an object");
      const source = get(entry, "source", new Map());
      if (!isDict(source)) throw new PyValueError("not an object");
      const kind = get(source, "source", null);
      local = kind === "directory" || kind === "file";
    } catch (e) {
      if (e instanceof PyValueError || e instanceof PyOSError) return "local marketplace registration could not be read";
      throw e;
    }
    return local ? "local marketplace registered" : "local marketplace not registered";
  }
  if (check === "dok3orchestrator") {
    return which("dok3orchestrator") ? "dok3orchestrator found on PATH" : "dok3orchestrator not found on PATH";
  }
  return "";
}

/** One desired file: [addon, source, dest, data]. */
export type Desired = Map<string, [string, string, string, Uint8Array]>;

export function plan(
  directory: string,
  selected: string[],
  harness: string,
  dryRun: boolean,
  target: string,
  preview = true,
): [Desired, Set<string>, PyDict, PyDict] {
  const desired: Desired = new Map();
  const enabled = new Set<string>();
  const claude: PyDict = new Map();
  const mcp: PyDict = new Map();
  const selectedHarnesses = harness === "all" ? HARNESSES : [harness];
  for (const addon of selected) {
    const manifest = loadManifest(directory, addon);
    const source = dict(manifest.get("source"));
    const pin = source.get("pin") as string;
    for (const name of selectedHarnesses) {
      const route = dict(dict(manifest.get("targets")).get(name));
      const via = route.get("via") as string;
      if (preview) print(`Add-on ${addon}@${pin} for ${name}: ${via} (${route.get("scope")})`);
      if (via === "guide") {
        if (!preview) continue;
        print(`  ${route.get("message")}`);
        const status = guideStatus(route.get("check"));
        if (status) print(`  ${status}`);
        continue;
      }
      if (via === "claude-plugin") {
        const ref: PyDict = new Map<string, Py>([
          ["source", "github"],
          ["repo", source.get("repo")!],
          ["ref", pin],
        ]);
        claude.set(
          addon,
          new Map<string, Py>([
            ["extraKnownMarketplaces", new Map([["source", ref]])],
            ["enabledPlugins", true],
          ]),
        );
        if (preview) {
          print(`  ${CLAUDE_SETTINGS}: ${addon}@${CLAUDE_MARKETS[addon]}`);
          print(`  ${manifest.get("verify")}`);
        }
        continue;
      }
      if (via === "project-mcp") {
        mcp.set(name, ouroborosMcp(name, pin.slice(1)));
        if (preview) {
          print(`  ${MCP_CONFIGS[name][0]}: ouroboros`);
          print(`  ${route.get("message")}`);
        }
        continue;
      }
      enabled.add(addon);
      const payloadRoot = pjoin(directory, "payload", addon, pin);
      if (!/^[A-Za-z0-9][A-Za-z0-9_.-]*$/.test(pin)) throw new PyValueError(`invalid bundled pin for ${addon}`);
      for (const [relative, src] of dict(route.get("files"))) {
        const known = desired.get(relative);
        if (known) {
          if (known[0] !== addon || known[1] !== src) throw new PyValueError(`conflicting add-on output: ${relative}`);
        } else {
          const dest = projectPath(target, relative);
          const from = projectPath(payloadRoot, src);
          desired.set(relative, [addon, src as string, dest, readBytes(from)]);
        }
        if (dryRun) print(`  ${relative}`);
      }
    }
    const conflicts = (manifest.get("conflicts") as string[]).filter(
      (x) => selected.includes(x.split(".")[0]) || x.startsWith("dok3-"),
    );
    if (preview && conflicts.length) print(`  Overlapping skill triggers: ${conflicts.join(", ")}`);
  }
  return [desired, enabled, claude, mcp];
}

export function ouroborosMcp(harness: string, version: string): PyDict {
  const command: Py[] = [
    "uvx", "--isolated", "--python", ">=3.12", "--from", `ouroboros-ai[mcp]==${version}`,
    // OpenCode V2 is a client here. Ouroboros's OpenCode worker still uses the removed --pure flag.
    "ouroboros", "mcp", "serve", "--runtime", "pi", "--llm-backend", "pi",
  ];
  if (harness === "pi") {
    return new Map<string, Py>([
      ["command", command[0]],
      ["args", command.slice(1)],
    ]);
  }
  return new Map<string, Py>([
    ["type", "local"],
    ["command", command],
    ["timeout", 300000n],
  ]);
}

function readMcpConfig(path: string, field: string): PyDict {
  const config = exists(path) ? readJson(path) : new Map();
  if (!isDict(config) || !isDict(get(config, field, new Map()))) {
    throw new PyValueError(`${nameOf(path)}: expected an object for ${field}`);
  }
  return config;
}

function opencodeRegistrationExists(target: string): boolean {
  // OpenCode can read these files as well. Let the project own its existing registration.
  for (const relative of ["opencode.jsonc", ".opencode/opencode.jsonc"]) {
    if (exists(projectPath(target, relative))) return true;
  }
  const config = readMcpConfig(projectPath(target, "opencode.json"), "mcp");
  return dict(get(config, "mcp", new Map())).has("ouroboros");
}

export function syncMcp(target: string, statePath: string, state: PyDict, desired: PyDict, dryRun: boolean): void {
  const owned: PyDict = new Map(dict(get(state, "mcp", new Map())));
  for (const harness of sorted(new Set([...owned.keys(), ...desired.keys()]))) {
    const [relative, field] = MCP_CONFIGS[harness];
    const path = projectPath(target, relative);
    const receipt = owned.get(harness) as PyDict | undefined;
    let value = desired.has(harness) ? desired.get(harness)! : null;
    const config = readMcpConfig(path, field);
    const servers = dict(get(config, field, new Map()));
    const current = get(servers, "ouroboros", null);
    if (servers.has("ouroboros") && (!truthy(receipt) || !pyIn(current, receipt!.get("values") as Py[]))) {
      print(`  Keep ${relative}: ouroboros (pre-existing or locally changed)`);
      continue;
    }
    if (value !== null && harness === "opencode" && opencodeRegistrationExists(target)) {
      print("  Use the existing OpenCode configuration for Ouroboros. See presets/addons/README.md.");
      value = null;
    }
    if (value === null) {
      if (!servers.has("ouroboros")) {
        owned.delete(harness);
        continue;
      }
      print(`  ${dryRun ? "Would remove" : "Remove"} ${relative}: ouroboros`);
      if (!dryRun) {
        servers.delete("ouroboros");
        if (!servers.size) config.delete(field);
        if (!config.size && truthy(receipt!.get("created"))) unlink(path);
        else writeProjectJson(path, config);
        owned.delete(harness);
      }
      continue;
    }
    if (pyEq(current, value)) {
      owned.set(harness, new Map(receipt!).set("values", [value]));
      continue;
    }
    print(`  ${dryRun ? "Would set" : "Set"} ${relative}: ouroboros`);
    if (!dryRun) {
      const created = truthy(receipt) ? receipt!.get("created")! : !exists(path);
      const values: Py[] = current === null ? [value] : [current, value];
      const entry: PyDict = new Map<string, Py>([
        ["created", created],
        ["values", values],
      ]);
      owned.set(harness, entry);
      state.set("mcp", owned);
      state.set("enabled", sorted(new Set([...(state.get("enabled") as string[]), "ouroboros"])));
      saveState(statePath, state);
      setdefaultDict(config, field).set("ouroboros", value);
      writeProjectJson(path, config);
      entry.set("values", [value]);
    }
  }
  if (!dryRun) {
    if (owned.size) state.set("mcp", owned);
    else state.delete("mcp");
  }
}

function claudeKey(addon: string, field: string): string {
  const market = CLAUDE_MARKETS[addon];
  return field === "extraKnownMarketplaces" ? market : `${addon}@${market}`;
}

function ownsClaudeValue(field: string, value: Py, versions: Py[]): boolean {
  return field === "enabledPlugins" ? value === true && versions.length > 0 : pyIn(value, versions);
}

function readClaude(path: string): PyDict {
  const settings = exists(path) ? readJson(path) : new Map();
  if (!isDict(settings) || CLAUDE_FIELDS.some((field) => settings.has(field) && !isDict(settings.get(field)))) {
    throw new PyValueError(`${CLAUDE_SETTINGS}: expected objects for Claude plugin settings`);
  }
  return settings;
}

function writeProjectJson(path: string, settings: PyDict): void {
  const mode = exists(path) ? fsCall(() => statSync(path), path).mode & 0o777 : 0o644;
  atomicWrite(path, encodeUtf8(dumps(settings, false, false) + "\n"), mode);
}

export function stageClaude(target: string, stage: string | null, owned: PyDict): void {
  if (!owned.size) return;
  const settings = readClaude(projectPath(target, CLAUDE_SETTINGS));
  if (stage === null) throw new TypeError("unsupported operand type(s) for /=: 'NoneType' and 'str'");
  const stagedPath = projectPath(stage, CLAUDE_SETTINGS);
  const staged = readClaude(stagedPath);
  for (const field of CLAUDE_FIELDS) {
    for (const [addon, fields] of owned) {
      const f = dict(fields);
      if (!f.has(field)) continue;
      const key = claudeKey(addon, field);
      const value = get(dict(get(settings, field, new Map())), key, null);
      if (ownsClaudeValue(field, value, f.get(field) as Py[])) setdefaultDict(staged, field).set(key, value);
    }
  }
  if (exists(stagedPath) || staged.size) writeProjectJson(stagedPath, staged);
}

export function syncClaude(target: string, statePath: string, state: PyDict, desired: PyDict, dryRun: boolean): void {
  const owned = dict(get(state, "claude", new Map()));
  if (!owned.size && !desired.size) return;
  const path = projectPath(target, CLAUDE_SETTINGS);
  const settings = readClaude(path);
  const final: PyDict = new Map();
  const pending: PyDict = new Map([...owned].map(([addon, fields]) => [addon, new Map(dict(fields))]));
  let changed = false;
  for (const addon of sorted(new Set([...owned.keys(), ...desired.keys()]))) {
    let entries = dict(get(desired, addon, new Map()));
    const previous = dict(get(owned, addon, new Map()));
    const market = CLAUDE_MARKETS[addon];
    if (entries.size) {
      const markets = dict(get(settings, "extraKnownMarketplaces", new Map()));
      const existing = get(markets, market, null);
      if (
        markets.has(market) &&
        !pyEq(existing, entries.get("extraKnownMarketplaces")) &&
        !pyIn(existing, get(previous, "extraKnownMarketplaces", []) as Py[])
      ) {
        print(`  Keep Claude marketplace ${market} (pre-existing or locally changed)`);
        entries = new Map();
      }
    }
    for (const field of entries.size ? CLAUDE_FIELDS : [...CLAUDE_FIELDS].reverse()) {
      const group = dict(get(settings, field, new Map()));
      const key = claudeKey(addon, field);
      const current = get(group, key, null);
      const versions = get(previous, field, []) as Py[];
      if (group.has(key) && !ownsClaudeValue(field, current, versions)) continue;
      if (!entries.size) {
        if (!group.has(key)) continue;
        if (
          field === "extraKnownMarketplaces" &&
          [...dict(get(settings, "enabledPlugins", new Map())).keys()].some((name) => name.endsWith(`@${market}`))
        ) {
          continue;
        }
        print(`  ${dryRun ? "Would remove" : "Remove"} ${CLAUDE_SETTINGS}: ${field}.${key}`);
        group.delete(key);
        if (!group.size) settings.delete(field);
        changed = true;
        continue;
      }
      const value = entries.get(field)!;
      setdefaultDict(final, addon).set(field, [value]);
      if (group.has(key) && pyEq(current, value)) continue;
      setdefaultDict(pending, addon).set(field, group.has(key) ? [current, value] : [value]);
      print(`  ${dryRun ? "Would set" : "Set"} ${CLAUDE_SETTINGS}: ${field}.${key}`);
      setdefaultDict(settings, field).set(key, value);
      changed = true;
    }
  }
  if (dryRun) return;
  if (changed) {
    // Record accepted old and new values before replacement so an interrupted write is retryable.
    state.set("claude", pending);
    state.set("enabled", sorted(new Set([...(state.get("enabled") as string[]), ...pending.keys()])));
    saveState(statePath, state);
    writeProjectJson(path, settings);
  }
  if (final.size) state.set("claude", final);
  else state.delete("claude");
}

function removeFile(target: string, relative: string, hashes: Py[], dryRun: boolean): void {
  let dest: string;
  try {
    dest = projectPath(target, relative);
  } catch (e) {
    if (!(e instanceof PyValueError)) throw e;
    print(`  Keep ${relative} (symlink in path)`);
    return;
  }
  const current = fileHash(dest);
  if (pyIn(current, hashes)) {
    print(`  ${dryRun ? "Would remove" : "Remove"} ${relative}`);
    if (!dryRun) unlink(dest);
  } else if (exists(dest)) {
    print(`  Keep ${relative} (locally changed)`);
  }
}

function mirrorPath(relative: string): string {
  return ".claude/skills/" + relative.slice(SKILL_ROOT.length);
}

export function removeOwned(target: string, state: PyDict, obsolete: Iterable<string>, dryRun: boolean): void {
  const files = dict(state.get("files"));
  for (const relative of sorted(obsolete)) {
    const receipt = dict(files.get(relative));
    if (receipt.has("mirror") && !isSymlink(pjoin(target, ".claude/skills"))) {
      removeFile(target, mirrorPath(relative), [receipt.get("mirror")!], dryRun);
    }
    removeFile(target, relative, receipt.get("hashes") as Py[], dryRun);
  }
}

export function recordMirrors(target: string, statePath: string, state: PyDict): void {
  for (const [relative, receipt] of dict(state.get("files"))) {
    const mirror = projectPath(target, mirrorPath(relative));
    const current = fileHash(mirror);
    if (pyIn(current, dict(receipt).get("hashes") as Py[])) dict(receipt).set("mirror", current);
  }
  saveState(statePath, state);
}

export function syncFiles(
  target: string,
  statePath: string,
  state: PyDict,
  desired: Desired,
  enabled: Set<string>,
  dryRun: boolean,
): void {
  const files = dict(state.get("files"));
  const obsolete = [...files.keys()].filter((k) => !desired.has(k));
  removeOwned(target, state, obsolete, dryRun);
  if (dryRun) return;
  for (const relative of obsolete) files.delete(relative);
  if (truthy(state.get("mcp"))) enabled.add("ouroboros");
  state.set(
    "enabled",
    sorted(
      new Set([
        ...enabled,
        ...[...files.values()].map((r) => dict(r).get("addon") as string),
        ...dict(get(state, "claude", new Map())).keys(),
      ]),
    ),
  );
  for (const relative of sorted(desired.keys())) {
    const [addon, , dest, data] = desired.get(relative)!;
    const receipt = files.get(relative) as PyDict | undefined;
    const current = fileHash(dest);
    const fresh = digest(data);
    const legacySkills = pjoin(target, ".claude", "skills");
    const legacy = pjoin(target, mirrorPath(relative));
    if (!truthy(receipt) && !isSymlink(legacySkills) && (exists(legacy) || isSymlink(legacy))) {
      print(`  Keep ${mirrorPath(relative)} (pre-existing Claude skill)`);
      continue;
    }
    if (
      (truthy(receipt) && receipt!.get("addon") !== addon) ||
      (exists(dest) && (!truthy(receipt) || !pyIn(current, receipt!.get("hashes") as Py[])))
    ) {
      print(`  Keep ${relative} (pre-existing or locally changed)`);
      continue;
    }
    const updated: PyDict = new Map(truthy(receipt) ? receipt! : []);
    updated.set("addon", addon).set("hashes", [fresh]);
    if (current === fresh) {
      files.set(relative, updated);
      continue;
    }
    // Record both versions before replacing a file so a retry can identify either.
    const tracked = current !== null ? [current, fresh] : [fresh];
    files.set(relative, new Map(updated).set("hashes", tracked));
    saveState(statePath, state);
    try {
      atomicWrite(dest, data, 0o644, current === null);
    } catch (e) {
      if (!(e instanceof PyOSError && e.code === "EEXIST")) throw e;
      if (truthy(receipt)) files.set(relative, receipt!);
      else files.delete(relative);
      saveState(statePath, state);
      throw new PyValueError(`${relative} appeared while installing; left it in place`);
    }
    files.set(relative, updated);
    print(`  ${current ? "Update" : "Install"} ${relative}`);
  }
  if ((state.get("enabled") as string[]).length || files.size) saveState(statePath, state);
  else if (exists(statePath)) unlink(statePath);
}

// ---------------------------------------------------------------------------------------------
// Command line (argparse-compatible)

const OPERATIONS = ["validate", "sync", "uninstall", "record-mirrors", "stage-claude"];
const HARNESS_CHOICES = [...HARNESSES, "all"];
type OptionName = "help" | "source" | "target" | "harness" | "addon" | "dry-run" | "stage";
const OPTION_STRINGS: [string, OptionName][] = [
  ["-h", "help"],
  ["--help", "help"],
  ["--source", "source"],
  ["--target", "target"],
  ["--harness", "harness"],
  ["--addon", "addon"],
  ["--dry-run", "dry-run"],
  ["--stage", "stage"],
];
const TAKES_VALUE = new Set<OptionName>(["source", "target", "harness", "addon", "stage"]);
const ACTION_NAME: Record<OptionName | "operation", string> = {
  help: "-h/--help",
  operation: "operation",
  source: "--source",
  target: "--target",
  harness: "--harness",
  addon: "--addon",
  "dry-run": "--dry-run",
  stage: "--stage",
};
const CHOICES: Partial<Record<OptionName | "operation", string[]>> = {
  operation: OPERATIONS,
  harness: HARNESS_CHOICES,
  addon: [...ADDON_IDS],
};

export interface Args {
  operation: string;
  source: string;
  target: string;
  harness: string;
  addon: string[];
  dryRun: boolean;
  stage: string | null;
}

function terminalWidth(): number {
  let columns = 0;
  const env = process.env.COLUMNS;
  if (env !== undefined && /^\s*[+-]?\d+(_\d+)*\s*$/.test(env)) columns = Number(env.replace(/_/g, ""));
  if (columns <= 0) columns = (process.stdout.isTTY && process.stdout.columns) || 80;
  return columns - 2;
}

function formatUsage(prog: string, width: number): string {
  const opt = [
    "[-h]", "--source", "SOURCE", "--target", "TARGET", "--harness", `{${HARNESS_CHOICES.join(",")}}`,
    `[--addon {${ADDON_IDS.join(",")}}]`, "[--dry-run]", "[--stage STAGE]",
  ];
  const pos = [`{${OPERATIONS.join(",")}}`];
  const prefix = "usage: ";
  const oneLine = [prog, ...opt, ...pos].join(" ");
  if (prefix.length + oneLine.length <= width) return prefix + oneLine;
  const lines = (items: string[], indent: string, first?: string): string[] => {
    const out: string[] = [];
    let line: string[] = [];
    let length = first !== undefined ? first.length - 1 : indent.length - 1;
    for (const part of items) {
      if (length + 1 + part.length > width && line.length) {
        out.push(indent + line.join(" "));
        line = [];
        length = indent.length - 1;
      }
      line.push(part);
      length += part.length + 1;
    }
    if (line.length) out.push(indent + line.join(" "));
    if (first !== undefined) out[0] = out[0].slice(indent.length);
    return out;
  };
  let result: string[];
  if (prefix.length + prog.length <= 0.75 * width) {
    const indent = " ".repeat(prefix.length + prog.length + 1);
    result = [...lines([prog, ...opt], indent, prefix), ...lines(pos, indent)];
  } else {
    const indent = " ".repeat(prefix.length);
    result = lines([...opt, ...pos], indent);
    if (result.length > 1) result = [...lines(opt, indent), ...lines(pos, indent)];
    result = [prog, ...result];
  }
  return prefix + result.join("\n");
}

function formatHelp(prog: string, width: number): string {
  const helpPosition = Math.min(24, Math.max(width - 20, 4));
  const helpWidth = Math.max(width - helpPosition, 11);
  const words = "show this help message and exit".split(" ");
  const wrapped: string[] = [];
  for (const word of words) {
    const last = wrapped.length - 1;
    if (last >= 0 && wrapped[last].length + 1 + word.length <= helpWidth) wrapped[last] += " " + word;
    else wrapped.push(word);
  }
  const invocation = "-h, --help";
  const actionWidth = helpPosition - 2 - 2;
  let helpLine: string;
  if (invocation.length <= actionWidth) {
    helpLine = "  " + invocation.padEnd(actionWidth) + "  " + wrapped[0] + "\n";
  } else {
    helpLine = "  " + invocation + "\n" + " ".repeat(helpPosition) + wrapped[0] + "\n";
  }
  for (const line of wrapped.slice(1)) helpLine += " ".repeat(helpPosition) + line + "\n";
  return (
    formatUsage(prog, width) +
    "\n\npositional arguments:\n" +
    `  {${OPERATIONS.join(",")}}\n\noptions:\n` +
    helpLine +
    "  --source SOURCE\n  --target TARGET\n" +
    `  --harness {${HARNESS_CHOICES.join(",")}}\n` +
    `  --addon {${ADDON_IDS.join(",")}}\n` +
    "  --dry-run\n  --stage STAGE\n"
  );
}

type OptionTuple = [OptionName | null, string, string | null, string | null];

export function parseArgs(argv: string[], prog = "addons.ts"): Args {
  const width = terminalWidth();
  const fail = (message: string): never => {
    throw new ArgExit(2, "", `${formatUsage(prog, width)}\n${prog}: error: ${message}\n`);
  };
  const optionMap = new Map(OPTION_STRINGS);

  const parseOptional = (arg: string): OptionTuple[] | null => {
    if (!arg || arg[0] !== "-") return null;
    if (optionMap.has(arg)) return [[optionMap.get(arg)!, arg, null, null]];
    if (arg.length === 1) return null;
    const eq = arg.indexOf("=");
    if (eq >= 0 && optionMap.has(arg.slice(0, eq))) {
      return [[optionMap.get(arg.slice(0, eq))!, arg.slice(0, eq), "=", arg.slice(eq + 1)]];
    }
    const tuples: OptionTuple[] = [];
    const prefix = eq >= 0 ? arg.slice(0, eq) : arg;
    const explicit = eq >= 0 ? arg.slice(eq + 1) : null;
    const sep = eq >= 0 ? "=" : null;
    if (arg[1] === "-") {
      for (const [option, name] of OPTION_STRINGS) if (option.startsWith(prefix)) tuples.push([name, option, sep, explicit]);
    } else {
      for (const [option, name] of OPTION_STRINGS) {
        if (option === arg.slice(0, 2)) tuples.push([name, option, "", arg.slice(2)]);
        else if (option.startsWith(prefix)) tuples.push([name, option, sep, explicit]);
      }
    }
    if (tuples.length) return tuples;
    if (/^-\p{Nd}+\n?$|^-\p{Nd}*\.\p{Nd}+\n?$/u.test(arg)) return null;
    if (arg.includes(" ")) return null;
    return [[null, arg, null, null]];
  };

  const optionIndices = new Map<number, OptionTuple[]>();
  let pattern = "";
  for (let k = 0; k < argv.length; k++) {
    if (argv[k] === "--") {
      pattern += "-" + "A".repeat(argv.length - k - 1);
      break;
    }
    const tuples = parseOptional(argv[k]);
    if (tuples === null) pattern += "A";
    else {
      optionIndices.set(k, tuples);
      pattern += "O";
    }
  }

  const values: Partial<Args> = { addon: [], dryRun: false, stage: null };
  const seen = new Set<string>();
  const extras: string[] = [];
  let positionalPending = true;

  const check = (name: OptionName | "operation", value: string) => {
    const choices = CHOICES[name];
    if (choices && !choices.includes(value)) {
      fail(`argument ${ACTION_NAME[name]}: invalid choice: ${pyRepr(value)} (choose from ${choices.join(", ")})`);
    }
  };
  const take = (name: OptionName, args: string[]) => {
    seen.add(name);
    if (name === "help") throw new ArgExit(0, formatHelp(prog, width), "");
    if (name === "dry-run") {
      values.dryRun = true;
      return;
    }
    check(name, args[0]);
    if (name === "addon") values.addon!.push(args[0]);
    else (values as Record<string, unknown>)[name] = args[0];
  };

  const consumePositionals = (start: number): number => {
    if (!positionalPending) return start;
    const m = /^(-*A-*)/.exec(pattern.slice(start));
    if (!m) return start;
    const args = argv.slice(start, start + m[1].length);
    if (m[1].includes("-")) args.splice(args.indexOf("--"), 1);
    seen.add("operation");
    check("operation", args[0]);
    values.operation = args[0];
    positionalPending = false;
    return start + m[1].length;
  };

  const consumeOptional = (start: number): number => {
    const tuples = optionIndices.get(start)!;
    if (tuples.length > 1) {
      fail(`ambiguous option: ${argv[start]} could match ${tuples.map((t) => t[1]).join(", ")}`);
    }
    let [name, option, sep, explicit] = tuples[0];
    const actions: [OptionName, string[]][] = [];
    let stop: number;
    for (;;) {
      if (name === null) {
        extras.push(argv[start]);
        return start + 1;
      }
      if (explicit === null) {
        if (TAKES_VALUE.has(name)) {
          if (pattern[start + 1] !== "A") fail(`argument ${ACTION_NAME[name]}: expected one argument`);
          actions.push([name, [argv[start + 1]]]);
          stop = start + 2;
        } else {
          actions.push([name, []]);
          stop = start + 1;
        }
        break;
      }
      if (TAKES_VALUE.has(name)) {
        actions.push([name, [explicit]]);
        stop = start + 1;
        break;
      }
      if (option[1] === "-" || explicit === "" || sep || explicit[0] === "-") {
        fail(`argument ${ACTION_NAME[name]}: ignored explicit argument ${pyRepr(explicit)}`);
      }
      // -h followed by more single-dash flags (-hx is -h -x)
      actions.push([name, []]);
      option = "-" + explicit[0];
      const bundled = optionMap.get(option);
      if (bundled === undefined) {
        extras.push("-" + explicit);
        stop = start + 1;
        break;
      }
      name = bundled;
      explicit = explicit.slice(1);
      if (!explicit) sep = explicit = null;
      else if (explicit[0] === "=") {
        sep = "=";
        explicit = explicit.slice(1);
      } else sep = "";
    }
    for (const [action, args] of actions) take(action, args);
    return stop;
  };

  let start = 0;
  const indices = [...optionIndices.keys()];
  const maxOption = indices.length ? Math.max(...indices) : -1;
  while (start <= maxOption) {
    const next = Math.min(...indices.filter((k) => k >= start));
    if (start !== next) {
      const end = consumePositionals(start);
      if (end > start) {
        start = end;
        continue;
      }
    }
    if (!optionIndices.has(start)) {
      extras.push(...argv.slice(start, next));
      start = next;
    }
    start = consumeOptional(start);
  }
  extras.push(...argv.slice(consumePositionals(start)));

  const required = (["operation", "source", "target", "harness"] as const).filter((k) => !seen.has(k));
  if (required.length) fail(`the following arguments are required: ${required.map((k) => ACTION_NAME[k]).join(", ")}`);
  if (extras.length) fail(`unrecognized arguments: ${extras.join(" ")}`);
  return values as Args;
}

export function run(args: Args): void {
  const source = pnorm(args.source);
  const target = resolvePath(args.target);
  const statePath = projectPath(target, STATE_REL);
  const state = loadState(statePath);
  if (args.operation === "stage-claude") {
    stageClaude(target, args.stage === null ? null : pnorm(args.stage), dict(get(state, "claude", new Map())));
    return;
  }
  if (args.operation === "record-mirrors") {
    if (isFile(statePath)) recordMirrors(target, statePath, state);
    return;
  }
  if (args.operation === "uninstall") {
    syncClaude(target, statePath, state, new Map(), args.dryRun);
    syncMcp(target, statePath, state, new Map(), args.dryRun);
    removeOwned(target, state, dict(state.get("files")).keys(), args.dryRun);
    if (!args.dryRun && exists(statePath)) unlink(statePath);
    return;
  }
  const recorded = (state.get("enabled") as string[]).filter((addon) => isFile(pjoin(source, `${addon}.json`)));
  const selected = sorted(new Set([...args.addon, ...recorded]));
  if (args.operation === "validate") {
    const [, , claude, mcp] = plan(source, selected, args.harness, false, target, false);
    if (claude.size || truthy(state.get("claude"))) readClaude(projectPath(target, CLAUDE_SETTINGS));
    // addons.py iterates a set here; sorted order keeps the first reported error deterministic.
    for (const harness of sorted(new Set([...mcp.keys(), ...dict(get(state, "mcp", new Map())).keys()]))) {
      const [relative, field] = MCP_CONFIGS[harness];
      readMcpConfig(projectPath(target, relative), field);
      if (harness === "opencode") opencodeRegistrationExists(target);
    }
  } else {
    const [desired, enabled, claude, mcp] = plan(source, selected, args.harness, args.dryRun, target);
    syncClaude(target, statePath, state, claude, args.dryRun);
    syncMcp(target, statePath, state, mcp, args.dryRun);
    syncFiles(target, statePath, state, desired, enabled, args.dryRun);
  }
}

export function main(argv: string[]): number {
  try {
    run(parseArgs(argv));
    return 0;
  } catch (e) {
    if (e instanceof ArgExit) {
      if (e.stdout) io.out(e.stdout);
      if (e.stderr) io.err(e.stderr);
      return e.status;
    }
    if (e instanceof PyValueError || e instanceof PyOSError) {
      io.err(`Error: ${e.message}\n`);
      return 1;
    }
    // Python prints a traceback for anything else and exits 1.
    io.err(`Traceback (most recent call last):\n${(e as Error)?.stack ?? String(e)}\n`);
    return 1;
  }
}

if (import.meta.main) {
  const code = main(process.argv.slice(2));
  stdout.flush();
  process.exitCode = code;
}
