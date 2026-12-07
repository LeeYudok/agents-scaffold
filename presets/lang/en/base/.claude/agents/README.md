# agents/ — AI teammates (subagent definitions)

Task-specialized subagents. Each agent = one markdown file. Frontmatter:

| Field | Purpose |
|---|---|
| `name` | Agent name |
| `description` | When to delegate (auto-selection criteria) |
| `tools` | Accessible tools (comma-separated) |
| `model` | `sonnet`/`opus`/`haiku`/`inherit` (parent session's model) or a full model ID. Match tier to workload — mechanical scans/bulk repetition=haiku, general implementation/review=sonnet, deep judgment/security=opus |
| `memory` | `user`/`project`/`local` — cross-session context learning |
| `maxTurns` | Max turns before stopping |

Recommend the `{{PROJECT_NAME}}-ag-*` prefix for newly created agents. Bundled example: `code-reviewer.md`.

**`dok3-*` agents (#78)**: entry points to the `dok3-*` skills of the same name — the behavior rules live only in the
skill's `SKILL.md`, and the agent body just tells the agent to follow that skill. The 13 default agents
(`dok3-blueprint`, `dok3-db`, `dok3-frontend-build`, `dok3-go`, `dok3-mobile-web-planner`, `dok3-nextjs`,
`dok3-oracle`, `dok3-pg`, `dok3-react`, `dok3-sqlite`, `dok3-writer-kr`, `dok3-visual-brief`, `dok3-cve-check`) live here; the 4 opt-in ones
(`dok3-doksam-ui`, `dok3-finguard`, `dok3-script-editor`, `dok3-sdlc-orchestrator`) live in `presets/skills/personal/.claude/agents/`
and are added with `--with-personal-skills`. The installer copies both sets to `.agents/src/agents/`, and the Codex/agy
versions are generated from them by the rules below.

**Generated for Codex and agy (#64)**: with `--harness codex|agy|all`, files from `.agents/src/agents/` are generated as Codex
`.codex/agents/<name>.toml` (`developer_instructions` = the body) and agy `.agents/agents/<name>.md` (`name` and
`description` only). Edit project agent definitions under `.agents/src/agents/`. `name` and `description` must be
one-line values, and a body containing `'''` is skipped for Codex. `tools`, `model` and `memory` are Claude Code only
(agy drops an agent that has them, so the generated files leave them out).

When calling agents from a Workflow script, intensity can also be tuned with `effort`
(low~max) in addition to `model` — see `workflows/README.md`.
