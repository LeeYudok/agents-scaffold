#!/usr/bin/env python3
"""Block private/company identifiers from reaching public GitHub repositories.

Modes
  (default)  Claude Code PreToolUse hook: reads the tool call JSON on stdin.
  --pre-push git pre-push hook: `public-leak-guard.py --pre-push <remote> <url>`
             with "<local ref> <local sha> <remote ref> <remote sha>" lines on stdin.

Patterns live outside every repository, in ~/.config/dok3/public-leak-patterns.txt
(override with DOK3_LEAK_PATTERNS; one regex per line, `#` comments). With no
pattern file the guard allows everything, so a fresh machine is not blocked. Only *added* content is checked, so commits
that remove a leaked string are allowed. Matches are reported by pattern only;
the matched text is never echoed.
"""
from __future__ import annotations

import json
import os
import re
import shlex
import subprocess
import sys
import time
from pathlib import Path

PATTERNS_FILE = Path(os.environ.get("DOK3_LEAK_PATTERNS", Path.home() / ".config/dok3/public-leak-patterns.txt"))
CACHE_FILE = Path(os.environ.get("DOK3_LEAK_CACHE", Path.home() / ".cache/dok3/repo-visibility.json"))
CACHE_TTL = 24 * 3600
GITHUB_RE = re.compile(r"github\.com[:/]([\w.-]+/[\w.-]+?)(?:\.git)?/?$")


def load_patterns() -> list[re.Pattern[str]]:
    if not PATTERNS_FILE.is_file():
        return []
    out = []
    for line in PATTERNS_FILE.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            out.append(re.compile(line, re.IGNORECASE))
    return out


def run(args: list[str], cwd: str | None = None) -> str:
    try:
        return subprocess.run(args, cwd=cwd, capture_output=True, text=True, timeout=30).stdout
    except (OSError, subprocess.TimeoutExpired):
        return ""


def repo_is_public(slug: str) -> bool:
    """Visibility of a GitHub repo, cached for a day. Unknown counts as public."""
    cache: dict = {}
    if CACHE_FILE.is_file():
        try:
            cache = json.loads(CACHE_FILE.read_text())
        except ValueError:
            cache = {}
    hit = cache.get(slug)
    if hit and time.time() - hit["t"] < CACHE_TTL:
        return hit["v"] != "PRIVATE"
    vis = run(["gh", "repo", "view", slug, "--json", "visibility", "-q", ".visibility"]).strip() or "UNKNOWN"
    if vis != "UNKNOWN":
        cache[slug] = {"v": vis, "t": time.time()}
        CACHE_FILE.parent.mkdir(parents=True, exist_ok=True)
        CACHE_FILE.write_text(json.dumps(cache))
    return vis != "PRIVATE"


def github_slug(url: str) -> str | None:
    m = GITHUB_RE.search(url.strip())
    return m.group(1) if m else None


def remote_slug(cwd: str, remote: str = "origin") -> str | None:
    return github_slug(run(["git", "remote", "get-url", remote], cwd))


def scan(text: str, patterns: list[re.Pattern[str]]) -> list[str]:
    return sorted({p.pattern for p in patterns if p.search(text)})


def added_lines(diff: str) -> str:
    return "\n".join(l[1:] for l in diff.splitlines() if l.startswith("+") and not l.startswith("+++"))


def range_content(cwd: str, rng: list[str]) -> str:
    msgs = run(["git", "log", "--format=%B", *rng], cwd)
    diff = run(["git", "log", "-p", "--format=", "--no-color", *rng], cwd)
    return msgs + "\n" + added_lines(diff)


def push_ranges(cwd: str, remote: str, lines: list[str]) -> list[list[str]]:
    zero = "0" * 40
    ranges = []
    for line in lines:
        parts = line.split()
        if len(parts) != 4 or parts[1] == zero:
            continue
        local_sha, remote_sha = parts[1], parts[3]
        if remote_sha != zero:
            ranges.append([f"{remote_sha}..{local_sha}"])
        else:
            ranges.append([local_sha, "--not", f"--remotes={remote}"])
    return ranges


# ---------------------------------------------------------------- pre-push

def pre_push(argv: list[str]) -> int:
    patterns = load_patterns()
    remote, url = (argv + ["origin", ""])[:2]
    slug = github_slug(url)
    if not patterns or not slug or not repo_is_public(slug):
        return 0
    cwd = os.getcwd()
    hits: set[str] = set()
    for rng in push_ranges(cwd, remote, sys.stdin.read().splitlines()):
        hits.update(scan(range_content(cwd, rng), patterns))
    if hits:
        print(f"public-leak-guard: {slug} 는 공개 저장소입니다. 비공개 식별자 패턴이 발견되어 push 를 막습니다: "
              + ", ".join(sorted(hits)), file=sys.stderr)
        return 1
    return 0


# ---------------------------------------------------------------- Claude hook

def file_args(tokens: list[str], cwd: str) -> list[Path]:
    """Files whose content a gh/git command will publish (--body-file, -F x=@f, --input f)."""
    files = []
    for i, tok in enumerate(tokens):
        nxt = tokens[i + 1] if i + 1 < len(tokens) else ""
        if tok in ("--body-file", "-F", "--file", "--input", "--rawfile") and nxt:
            files.append(nxt.split("=@", 1)[-1].lstrip("@"))
        elif tok.startswith(("--body-file=", "--input=")):
            files.append(tok.split("=", 1)[1])
        elif "=@" in tok:
            files.append(tok.split("=@", 1)[1])
    out = []
    for f in files:
        p = Path(os.path.expanduser(f))
        p = p if p.is_absolute() else Path(cwd) / p
        if p.is_file() and p.stat().st_size < 5_000_000:
            out.append(p)
    return out


def gh_target(tokens: list[str], cwd: str) -> str | None:
    for i, tok in enumerate(tokens):
        if tok in ("-R", "--repo") and i + 1 < len(tokens):
            return tokens[i + 1]
        if tok.startswith("--repo="):
            return tok.split("=", 1)[1]
        m = re.match(r"/?repos/([\w.-]+/[\w.-]+)/", tok)
        if m:
            return m.group(1)
    return remote_slug(cwd)


HEREDOC_RE = re.compile(r"<<-?\s*['\"]?(\w+)['\"]?[^\n]*\n.*?\n\s*\1\b", re.DOTALL)
QUOTED_RE = re.compile(r"'[^']*'|\"(?:\\.|[^\"\\])*\"")
CMD_START = r"(?:^|[;&|(\n]|\$\()\s*(?:\w+=\S*\s+)*"


def skeleton(cmd: str) -> str:
    """The command with heredoc bodies and quoted strings blanked, for detection only."""
    return QUOTED_RE.sub("''", HEREDOC_RE.sub("<<EOF", cmd))


def check_bash(cmd: str, cwd: str, patterns: list[re.Pattern[str]]) -> tuple[list[str], str | None]:
    skel = skeleton(cmd)
    try:
        tokens = shlex.split(cmd, comments=False, posix=True)
    except ValueError:
        tokens = cmd.split()
    hits: set[str] = set()
    slug = None
    publishes = re.search(
        CMD_START + r"gh\s+(?:(pr|issue)\s+(?:create|edit|comment|review|close|reopen|merge)"
        r"|(release)\s+(?:create|edit|upload)|(gist)\s+(?:create|edit)|(repo)\s+(?:create|edit))\b",
        skel,
    )
    api_write = re.search(CMD_START + r"gh\s+api\b", skel) and re.search(
        r"(?:-X|--method)[\s=]*(?:POST|PATCH|PUT)|\s(?:-f|-F|--field|--raw-field|--input)[\s=]", cmd, re.IGNORECASE
    )
    if publishes or api_write:
        slug = gh_target(tokens, cwd)
        public = bool(publishes and publishes.group(3)) and "--public" in tokens
        if public or (slug and repo_is_public(slug)):
            hits.update(scan(cmd, patterns))
            for f in file_args(tokens, cwd):
                hits.update(scan(f.read_text(errors="ignore"), patterns))
    if re.search(CMD_START + r"git\s+(?:-[cC]\s+\S+\s+)*commit\b", skel):
        slug = remote_slug(cwd)
        if slug and repo_is_public(slug):
            hits.update(scan(added_lines(run(["git", "diff", "--cached", "--no-color"], cwd)), patterns))
            hits.update(scan(cmd, patterns))
            for f in file_args(tokens, cwd):
                hits.update(scan(f.read_text(errors="ignore"), patterns))
    m = re.search(CMD_START + r"git\s+(?:-[cC]\s+\S+\s+)*push\b", skel)
    if m:
        slug = remote_slug(cwd)
        if slug and repo_is_public(slug):
            upstream = run(["git", "rev-parse", "--abbrev-ref", "@{u}"], cwd).strip()
            rng = [f"{upstream}..HEAD"] if upstream else ["HEAD", "--not", "--remotes=origin"]
            hits.update(scan(range_content(cwd, rng), patterns))
    return sorted(hits), slug


def hook() -> int:
    data = json.load(sys.stdin)
    patterns = load_patterns()
    if not patterns:
        return 0
    tool = data.get("tool_name", "")
    tin = data.get("tool_input", {}) or {}
    cwd = data.get("cwd") or os.getcwd()
    hits: list[str] = []
    slug = None
    if tool == "Bash":
        cmd = tin.get("command", "")
        c = re.match(r"\s*cd\s+(\S+)\s*(&&|;)", cmd)
        if c:
            cwd = os.path.expanduser(c.group(1))
        hits, slug = check_bash(cmd, cwd, patterns)
    elif tool.startswith("mcp__gitlab__") and re.search(r"(create|update|comment)", tool):
        blob = json.dumps(tin, ensure_ascii=False)
        if "github" in blob.lower():
            hits, slug = scan(blob, patterns), "github target"
    if hits:
        reason = (f"public-leak-guard: 공개 GitHub 저장소({slug})로 나가는 내용에 비공개 식별자 패턴이 있습니다: "
                  + ", ".join(hits) + ". 회사·내부 프로젝트명·내부망 IP·로컬 경로를 일반 표현으로 바꾼 뒤 다시 시도하세요.")
        print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse",
                                                 "permissionDecision": "deny",
                                                 "permissionDecisionReason": reason}}, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "--pre-push":
        sys.exit(pre_push(sys.argv[2:]))
    sys.exit(hook())
