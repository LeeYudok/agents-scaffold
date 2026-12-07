# hooks/ — Automation rules (hook scripts)

The harness runs these automatically on events (before/after tool calls, etc.). "Always/every time do X" automation must live here to be enforced.
Events are wired to scripts in the runtime-neutral source `.agents/src/hooks.json` (#201). The `hooks` block in
`settings.json` is generated from it, so do not edit it by hand — edit the source, then run `--update` or `sync-claude` below.

**Exit code convention**: `exit 2` = block the action, `exit 0` = allow.

Included: `pre-commit.sh` — pre-commit verification skeleton. Stack presets (e.g. springboot) append build verification.
Scripts need execute permission (`chmod +x`).

- The `pre-commit.sh` hook sets `"onFailure": "block"` (Claude Code v2.1.295+) — a wrong path or a crashing script blocks
  the commit instead of letting it through. Harness hooks are still early feedback; the enforcement line is `.git/hooks` + CI (#72).
- `compact-remind.sh` (SessionStart, matcher `compact`) — right after context compaction, prompts a re-entry check and
  memory write. Its stdout goes into the model's context. `PreCompact` does not support prompt-type hooks, so the old
  PreCompact prompt hook never ran (#72).

## instinct-lite (session observation → habit extraction)

A lightweight version of ECC continuous-learning-v2. No background observer — just two hooks:

- `observe-lite.sh` (PostToolUse, Bash|Edit|Write) — compactly logs tool calls to
  `.claude/memory/observations/<session>.jsonl` (secret masking, 2MB cap per session, auto-pruned after 7 days, not committed).
- `stop-memory-remind.sh` (Stop) — reminds once per session to save memory. If the observation log has
  20+ lines, it also prompts extraction of recurring patterns (repeated error fixes, user corrections, repeated workflows)
  into `instinct_*.md` memories.

See [../memory/README.md](../memory/README.md) for the instinct format.

## Harness hook adapters (#65 #201)

`hook-adapter.py` generates the `hooks` of Claude `settings.json`, Codex `.codex/hooks.json` and agy `.agents/hooks.json`
from `.agents/src/hooks.json` (`--harness codex|agy|all`), and at run time converts the harness input to Claude format and
calls the scripts in this directory unchanged. The source format (`event`, `tools`, `when`, `run`, ...) is documented in the
header of `hook-adapter.py`.

- Generate: `python3 .claude/hooks/hook-adapter.py emit <claude|codex|agy> .agents/src/hooks.json`; apply to Claude with
  `python3 .claude/hooks/hook-adapter.py sync-claude .agents/src/hooks.json .claude/settings.json`.
- `--update` rewrites the `hooks` of `settings.json` after a backup when it differs from the source. Older installs without
  the source get their `settings.json` hooks migrated into it (`import`).

- Carried over: `PostToolUse` (Bash/Edit/Write → Codex `Bash`/`apply_patch`, agy `run_command`/`write_to_file`, ...) and
  `Stop`. Codex also gets `SessionStart` and `UserPromptSubmit`.
- Not carried over: `PreToolUse` (the commit gate lives in `.git/hooks`), prompt-type hooks, and non-tool events with a matcher (`SessionStart` `compact`, #72).
- Needs `python3`. The project path is provided as `CLAUDE_PROJECT_DIR`.
- Codex runs them only after project trust plus hook-definition trust (`/hooks`). agy runs them without a trust prompt.
