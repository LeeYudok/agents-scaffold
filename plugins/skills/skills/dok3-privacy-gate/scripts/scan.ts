import { execFileSync } from "node:child_process";
import { lstatSync, readFileSync, readlinkSync } from "node:fs";
import { isIP } from "node:net";
import { basename } from "node:path";

type Rule = [kind: string, pattern: RegExp, ignore?: (value: string) => boolean];

const rules: Rule[] = [
  ["서비스 토큰", /\b(?:gh[pousr]_[\w]{20,}|github_pat_[\w]{20,}|glpat-[\w-]{12,}|sk-(?:proj-|ant-api\d\d-|svcacct-)?[\w-]{20,}|(?:AKIA|ASIA)[A-Z0-9]{16}|AIza[\w-]{35}|xox[baprs]-[\w-]{10,}|eyJ[\w-]{8,}\.[\w-]{8,}\.[\w-]{8,}|npm_[\w]{20,}|pypi-[\w-]{12,}|(?:hf_|ntn_|gsk_|ya29\.)[\w-]{16,})\b/g],
  ["개인키", /-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----/g],
  ["인증 헤더 또는 URL", /\b(?:Bearer\s+[\w./+=-]{12,}|Basic\s+[A-Za-z0-9+/=]{12,}|(?:https?|ftp):\/\/[^\s/"'<>]+:[^\s/"'<>]+@)/gi],
  ["인증정보 할당", /\b[\w.-]*(?:password|passwd|api[_-]?key|access[_-]?token|refresh[_-]?token|client[_-]?secret|secret[_-]?key|auth[_-]?token|_token|token|aws_secret_access_key)["']?\s*[:=]\s*(?:"([^"\r\n]+)"|'([^'\r\n]+)'|([^\s,;#}\]]{4,}))/gi,
    (match) => {
      const value = match.replace(/^[^:=]*[:=]\s*["']?/, "").replace(/["']$/, "");
      return /^(?:[$<{]|process\.env\b|os\.environ\b|env\b|(?:none|null|true|false|\d+)$|(?:your|example|sample|dummy|placeholder|replace[-_]?me|change[-_]?me)(?:[-_]|$))/i.test(value);
    }],
  ["개인 홈 경로", /(?:\/(?:Users|mnt\/[a-z]\/Users)\/|(?<!\/data\/data\/com\.termux\/files)\/home\/|(?<![\w])[a-z]:[\\/](?:Users|Documents and Settings)[\\/])[\p{L}\p{N}_.-]+/giu,
    (match) => /^\/home\/(?:linuxbrew|runner)$/i.test(match)],
  ["내부 호스트", /(?<![\w.-])(?:[a-z0-9_-]+\.)+(?:localdomain|internal|lan|corp|home\.arpa|local)(?![\w.-])/gi,
    // Go encoding/xml 의 필드 접근(t.Name.Local)은 호스트가 아니다. 대소문자까지 맞을 때만 뺀다.
    (match) => /^(?:localhost\.(?:localdomain|local)|(?:zshrc|bashrc|env)\.local)$/i.test(match) || /(?:^|\.)Name\.Local$/.test(match)],
  ["내부 URL 후보", /\bhttps?:\/\/[a-z][\w-]*(?=[:\/?#\s'"<>\x60]|$)/gi,
    (match) => /\/\/localhost$/i.test(match)],
  ["SSH 대상 또는 포트", /\b(?:ssh\s+[\w.-]+@[\w.-]+|(?:ssh|scp)\s+-[pP]\s+\d+|(?:HostName|ProxyJump)[ \t]+[\w.-]+)\b/g,
    (match) => /\b(?:localhost(?:\.localdomain)?|example\.(?:org|com|net))$/i.test(match)],
  ["IP 주소", /(?<![\w.])(?:\d{1,3}\.){3}\d{1,3}(?![\w.])|(?<![\w:])(?=[0-9a-f:]*:)[0-9a-f:]+(?![\w:])/gi,
    (match) => !isIP(match) || /^(?:127(?:\.\d{1,3}){3}|0\.0\.0\.0|::1|::)$/.test(match)],
  ["전화번호", /(?<!\d)(?:\+82[ -]?(?:10|11|16|17|18|19)|01[016789])[ -]\d{3,4}[ -]\d{4}(?!\d)/g],
];

const email = /\b[\w.+%-]+@[\w.-]+\.[a-z]{2,}\b/gi;
const sensitiveFile = /^(?:\.env(?:\.(?!example$|sample$|template$|dist$)[\w.-]+)?|(?:id_rsa|id_ed25519|id_ecdsa|id_dsa)|\.netrc|\.npmrc|\.pypirc|credentials(?:\.json)?|kubeconfig)$/i;
const seen = new Set<string>();
class ScanError extends Error {}
let scanned = 0;
let findings = 0;
let skipped = 0;

function git(...args: string[]): Buffer {
  try {
    return execFileSync("git", args, {
      maxBuffer: 64 * 1024 * 1024,
      stdio: ["ignore", "pipe", "ignore"],
      env: { ...process.env, GIT_NO_LAZY_FETCH: "1", GIT_NO_REPLACE_OBJECTS: "1" },
    });
  } catch {
    throw new ScanError("Git 읽기 실패. 저장소, 참조 및 객체 접근 여부를 확인하십시오.");
  }
}

function matches(line: string, [, pattern, ignore]: Rule): boolean {
  return Array.from(line.matchAll(pattern)).some(([value]) => !ignore?.(value));
}

function safeLabel(path: string): string {
  const safe = rules.reduce((label, [, pattern, ignore]) =>
    label.replaceAll(pattern, (value: string) => ignore?.(value) ? value : "[가림]"), path);
  return JSON.stringify(safe.replaceAll(email, "[가림]"));
}

function found(kind: string, label: string, line?: number) {
  findings++;
  console.log(`후보 | ${kind} | ${label}${line ? ":" + line : ""}`);
}

function skip(kind: string, label: string) {
  skipped++;
  console.log(`미검사 | ${kind} | ${label}`);
}

function inspect(data: Buffer, label: string) {
  let content: string;
  try {
    const bom = data.subarray(0, 2).toString("hex");
    const encoding = bom === "fffe" ? "utf-16le" : bom === "feff" ? "utf-16be" : "utf-8";
    content = new TextDecoder(encoding, { fatal: true }).decode(data);
  } catch {
    skip("지원하지 않는 인코딩 또는 바이너리", label);
    return;
  }
  if (content.includes("\0") || /^%PDF-|^version https:\/\/git-lfs\.github\.com\/spec\/v1\r?$/m.test(content)) {
    skip("바이너리 형식 또는 Git LFS 포인터", label);
    return;
  }
  scanned++;
  for (const [index, line] of content.split("\n").entries()) {
    for (const rule of rules) if (matches(line, rule)) found(rule[0], label, index + 1);
  }
}

function inspectName(path: string, label: string) {
  if (sensitiveFile.test(basename(path))) found("민감 설정 파일명", label);
  for (const rule of rules) if (matches(path, rule)) found(rule[0] + "가 포함된 파일명", label);
}

function inspectFile(path: string, allowMissing: boolean) {
  const displayPath = allowMissing ? path : basename(path);
  const label = safeLabel(displayPath);
  try {
    const info = lstatSync(path);
    inspectName(displayPath, label);
    if (info.isSymbolicLink()) {
      inspect(Buffer.from(readlinkSync(path)), label);
    } else if (info.isFile()) {
      inspect(readFileSync(path), label);
    } else {
      skip("디렉터리 또는 특수 파일", label);
    }
  } catch (error) {
    if (allowMissing && (error as NodeJS.ErrnoException).code === "ENOENT") return;
    skip("파일 읽기 실패", label);
  }
}

function inspectObject(path: string, mode: string, oid: string, commit = "") {
  const key = JSON.stringify([path, mode, oid]);
  if (seen.has(key)) return;
  seen.add(key);
  const label = safeLabel(path) + (commit ? " @ " + commit.slice(0, 12) : "");
  inspectName(path, label);
  if (mode === "160000") skip("서브모듈", label);
  else inspect(git("cat-file", "blob", oid), label);
}

function inspectDiff(data: Buffer, commit?: string) {
  const entries = data.toString("utf8").split("\0");
  for (let index = 0; index < entries.length - 1; index += 2) {
    const [, mode, , oid] = entries[index].split(" ");
    if (mode !== "000000") inspectObject(entries[index + 1], mode, oid, commit);
  }
}

function inspectHistory(range?: string) {
  const shallow = git("rev-parse", "--is-shallow-repository").toString().trim() === "true";
  if (shallow) skip("얕은 복제로 생략된 이력", "Git");
  const output = range ? git("rev-list", "--end-of-options", range) : git("rev-list", "--all");
  const commits = output.toString().trim().split("\n").filter(Boolean);
  for (const commit of commits) {
    inspect(git("show", "-s", "--format=%B", commit), "커밋 메시지 " + commit.slice(0, 12));
    inspect(git("show", "-s", "--format=%an <%ae>%n%cn <%ce>", commit), "커밋 메타데이터 " + commit.slice(0, 12));
    if (range) {
      inspectDiff(git("log", "-1", "--root", "--diff-merges=first-parent", "--format=", "--no-renames", "--no-abbrev", "--no-relative", "--raw", "-z", commit), commit);
    } else {
      for (const entry of git("ls-tree", "-rz", commit).toString().split("\0").filter(Boolean)) {
        const tab = entry.indexOf("\t");
        const [mode, , oid] = entry.slice(0, tab).split(" ");
        inspectObject(entry.slice(tab + 1), mode, oid, commit);
      }
    }
  }
  console.log("커밋 검사 수", commits.length);
}

const [mode, ...args] = process.argv.slice(2);
const usage = "사용법 bun scan.ts --staged | --worktree | --history | --range <base>..HEAD | --files <file> ...";
try {
  if (mode === "--help" && args.length === 0) {
    console.log(usage);
    process.exit(0);
  } else if (mode === "--files" && args.length) {
    for (const path of args) inspectFile(path, false);
  } else if (mode === "--range" && args.length === 1 && /^[^-.\s][^\s]*?(?<!\.)\.\.(?!\.)[^.\s][^\s]*$/.test(args[0])) {
    const [base, head] = args[0].split("..");
    git("rev-parse", "--verify", "--quiet", "--end-of-options", base + "^{commit}");
    git("rev-parse", "--verify", "--quiet", "--end-of-options", head + "^{commit}");
    inspectHistory(args[0]);
  } else if (mode === "--staged" && args.length === 0) {
    if (git("ls-files", "--unmerged", "-z").length) throw new ScanError("병합 충돌이 해결되지 않아 인덱스를 검사할 수 없습니다.");
    inspectDiff(git("diff", "--cached", "--raw", "--no-abbrev", "--no-renames", "--no-relative", "-z"));
  } else if (mode === "--history" && args.length === 0) {
    inspectHistory();
  } else if (mode === "--worktree" && args.length === 0) {
    process.chdir(git("rev-parse", "--show-toplevel").toString().replace(/\n$/, ""));
    const paths = git("ls-files", "-z", "--cached", "--others", "--exclude-standard").toString().split("\0").filter(Boolean);
    for (const path of new Set(paths)) inspectFile(path, true);
  } else {
    throw new ScanError(usage);
  }
  console.log(`자동 검사 ${scanned}건 · 후보 ${findings}건 · 미검사 ${skipped}건`);
  process.exitCode = skipped ? 2 : findings ? 1 : 0;
} catch (error) {
  console.error(error instanceof ScanError ? error.message : "검사 도중 오류 발생");
  process.exitCode = 2;
}
