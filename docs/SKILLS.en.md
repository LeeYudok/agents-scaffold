# agents-scaffold — skills

Which skills an install gets, and how to install the skills without the scaffold. Start at the
[README](../README.md). 한국어: [SKILLS.md](SKILLS.md).

## What an install gets

| Install | Skills | Subagents | Contents |
|---|---|---|---|
| `--lang en` | 9 | 7 | The workflow skills, in English |
| `--lang ko` (default) | 27 | 20 | The workflow skills in Korean plus 18 `dok3-*` expert skills and their 13 agents |
| either, with `--with-personal-skills` | +13 | +4 | skills tied to the maintainer's environment |

**The 9 workflow skills**: `review`, `status`, `dok3-security-precheck`, `dok3-docs-sync`, `dok3-handoff`,
`dok3-memory-factcheck`, `dok3-skill-evolve`, `dok3-grill-me`, and `example-skill` — a template to copy when you write your own.

**The 18 `dok3-*` expert skills**: `dok3-pg`, `dok3-oracle`, `dok3-sqlite`, `dok3-db`,
`dok3-go`, `dok3-react`, `dok3-typescript`, `dok3-frontend-build`, `dok3-cve-check`, `dok3-mobile-web-planner`,
`dok3-nextjs`, `dok3-blueprint`, `dok3-agents-yaml`, `dok3-writer-kr`, `dok3-visual-brief`, `dok3-pentest-report-kr`, `dok3-privacy-gate`, and `dok3-system-architecture-diagram`. They are written in Korean and have no
English overlay, which is why `--lang en` leaves them out.

| Option | Effect |
|---|---|
| `--with-yd-skills` | Add the 18 `dok3-*` skills (and their agents) to an English install |
| `--no-yd-skills` | Leave them out of a Korean install |
| `--with-personal-skills` | Also install the 13 opt-in skills. They assume a specific GitLab, hosts, ui.doksam.com, FinGuard and a Hugo blog, so they are not meant for other environments |

The choice is recorded in `.claude/.scaffold.json`, so `--update` keeps the same sets. The per-skill table and the
authoring rules are in [.claude/skills/README.md](../.claude/skills/README.md) (Korean).

Skills live once in `.agents/skills/` (the path Codex and Antigravity read) and Claude Code reads the same files
through the symlink `.claude/skills -> ../.agents/skills`. See
[OPTIONS.en.md](OPTIONS.en.md#harness---harness) for the copy mode used where symlinks are unavailable.

## Install from the GitHub marketplace

Add the same GitHub marketplace to Claude Code or Codex, then install the plugins you need.

| Plugin ID | Contents |
|---|---|
| `skills@agents-scaffold` | 22 general-purpose development, database, planning, documentation and security skills |
| `review@agents-scaffold` | PR review and CI failure analysis skills with read-only GitHub MCP |
| `toolbox@agents-scaffold` | 13 skills for the maintainer’s environment |
| `context-guard@agents-scaffold` | Session context threshold alerts and `/dok3-handoff` guidance hooks and rules |

```bash
claude plugin marketplace add LeeYudok/agents-scaffold
claude plugin install skills@agents-scaffold

codex plugin marketplace add LeeYudok/agents-scaffold
codex plugin add skills@agents-scaffold
```

Claude Code uses the new skill namespace, for example `/skills:dok3-pg`. Refresh the marketplace to pick up the rename map from `yd-skills` to `skills` and from `yd-skills-personal` to `toolbox`. If an old ID is still installed, install its replacement and disable the old plugin. This manual path also works for clients that do not migrate names. [Claude Code plugin renames](https://code.claude.com/docs/en/plugins/host-marketplace#rename-or-remove-a-plugin)

The review plugin uses a GitHub token with read access supplied through `GITHUB_MCP_TOKEN`. The scaffold installer places `AGENTS.md`, stack rules and the Git pre-commit checks. [Review setup](../plugins/review/README.md)

## Install plugins in Antigravity, OpenCode, and Pi

Clone the public [agents-scaffold repository](https://github.com/LeeYudok/agents-scaffold) and select the bundle you want. The examples install `skills`. Replace the folder name with `review` or `toolbox` to install those bundles.

| Tool | Project setup |
|---|---|
| Antigravity | Copy `plugins/skills` to `.agents/plugins/skills` in the target repository and reopen the workspace. For a user installation, run `agy plugin install /path/to/agents-scaffold/plugins/skills`. |
| OpenCode 2.4 | Add `"/path/to/agents-scaffold/plugins/skills"` to the `plugins` array in the project's `opencode.json`, then restart the session. |
| Pi 1.8 | In a target repository you trust, run `pi install --local --approve /path/to/agents-scaffold/plugins/skills`. If Pi asks whether to trust the project in the next session, approve it. |

`review` uses GitHub's read-only MCP server on all three tools. Enter a token when enabling the plugin in Antigravity. Set `GITHUB_MCP_TOKEN` in the runtime environment for OpenCode and Pi. In Pi, use the session's `/mcp` command to inspect the server registered by the extension. [Antigravity plugins](https://antigravity.google/docs/cli/plugins/) · [OpenCode V2 plugin API](https://github.com/anomalyco/opencode/blob/v2.4.5/packages/plugin/src/promise/plugin.ts) · [Pi packages](https://docs.pi.dev/latest/packages)

Antigravity 1.5.25 loads up to 24,000 bytes of a skill body. For skills flagged by the validator, read the package's `SKILL.md` directly when you need the full procedure.

## Install with the `skills` CLI

[vercel-labs/skills](https://github.com/vercel-labs/skills) finds this repo's skills (`.claude/skills/` plus the
plugin marketplace) and installs the ones you pick into any agent it supports:

```bash
npx skills add LeeYudok/agents-scaffold                            # pick from the 23 general skills
npx skills add LeeYudok/agents-scaffold --skill dok3-cve-check -a claude-code
INSTALL_INTERNAL_SKILLS=1 npx skills add LeeYudok/agents-scaffold  # also the scaffold-only and personal ones
```

The 23 are the 6 workflow skills that run on their own plus the 17 `dok3-*` skills. `review` and `dok3-security-precheck`
need the scaffold's subagents and `example-skill` is a template, so the three are hidden from the CLI
(`metadata.internal`) and come with the installer. `.claude/skills/` holds the Korean originals; the English
versions of the workflow skills come with a `--lang en` install.

## Offline or for development: `install-skills.sh`

The skill source of truth is [LeeYudok/skills](https://github.com/LeeYudok/skills). This repo's `skills/` is a copy pulled in by `scripts/sync-skills.sh`, so edit skills there (#183).

Clone this repo and run `scripts/install-skills.sh`. It symlinks the skills into `~/.claude/skills`,
`~/.agents/skills` and `~/.gemini/config/skills`, and supports `--personal`, `--copy` and `--project <dir>`.
The repo's `skills/` is the single source, and each runtime reads it from these paths (#181, checked against
official docs on 2026-11-29).

| Runtime | Path it reads |
|---|---|
| Claude Code | `~/.claude/skills/` |
| Codex | `~/.agents/skills/` |
| Antigravity (agy) | `~/.gemini/config/skills/` |
| Pi | `~/.agents/skills/` |
| OpenCode | `~/.agents/skills/` and `~/.claude/skills/` (compatibility paths, no config needed) |
| Hermes | `skills.external_dirs` in `~/.hermes/config.yaml`; the installer registers `~/.agents/skills` |

The `SKILL.md` at the end of each link is a real file. Codex skips a symlinked `SKILL.md`, so
`.skills-dist/skills/<name>` points at the whole source skill folder, and the per-runtime agent adapters are
generated separately under `.skills-dist/agents/<name>/`.

For Antigravity globals the two tools use different paths: `skills` 1.7.6 writes to
`~/.gemini/antigravity-cli/skills`, while `install-skills.sh` uses `~/.gemini/config/skills`
([vercel-labs/skills#1483](https://github.com/vercel-labs/skills/pull/1483) would align them).

## Skill quality checks

- **Spec limits**: `tests/test_skill_contracts.py` checks `name` (equal to the directory, at most 64 characters),
  `description` (at most 1024 characters), `SKILL.md` (under 500 lines) and `references/` (one level deep) in CI (#130).
  Move detail into `references/` when a skill grows.
- **Trigger evals**: every visible skill keeps `tests/triggers.json` with queries that should and should not trigger it
  (#131). `tests/test_skill_triggers.py` checks the format in CI. The evaluation itself calls a model, so it is run by hand.

```bash
python3 scripts/dev/eval-skill-triggers.py --dry-run             # build the cases only (no model calls)
python3 scripts/dev/eval-skill-triggers.py --skill dok3-cve-check  # one skill
python3 scripts/dev/eval-skill-triggers.py -j 4 --max-cost-usd 15
```

The runner bundles all visible skills into a temporary plugin and passes it to `claude plugin eval`
(Claude Code 2.1.269 or later). Measured on 2026-11-15: about $0.07 per case; 187 of the 210 cases ran and 169 were
correct (90%). Of the 18 misses, 17 were a skill that did not trigger, and `search-first` triggered on 1 of its 5 queries.
After changing a description, rerun that skill with `--skill` and compare.
