# agents-scaffold — internals

The generated `.claude/` tree and the design patterns behind it. Start at the [README](../README.md).

## What's inside

```
.claude/
  agents/
    security-audit.md   12-item P0/P1 security grep scan
    db-migration.md      DDL safety check + rollback SQL generation
    sdlc-developer.md    minimal-scope implementation agent (SDLC role split)
    sdlc-tester.md        AC/TC test-writing agent
    sdlc-verifier.md      pipeline execution + report agent
    agent-evolve.md       self-improving meta agent — refines agents/*.md from run feedback
    dok3-*.md               13 agents for the dok3-* skills (#78) — real source files; Codex/agy versions are generated from them
  commands/              (legacy on Claude Code — slash commands merged into skills)
    sonar.md             SonarQube analysis (CE task polling, sqp_/squ_ token handling)
    sdlc-cycle.md         5-stage SDLC automation
    knowledge-graph.md    regenerate the .claude knowledge graph + broken-link check
  hooks/
    pre-commit.sh         pre-commit gate skeleton (stack partial entry point)
    post-edit-format.sh   PostToolUse(Edit|Write) → auto-format
    post-test-notify.sh   PostToolUse(Bash, *test*) → terminal notification
    stop-memory-remind.sh Stop hook → once-per-session memory reminder
    compact-remind.sh     SessionStart(compact) hook → re-entry reminder right after compaction
    cc-check.py            PostToolUse(Bash, git commit) → warn if CC > 15
  memory/
    MEMORY.md              auto-memory index (SSOT)
    README.md               memory type/usage rules
  rules/
    common.md               P0/P1/P2 priority tiers + common workflow (always loaded)
    security.md              secrets/auth P0 + lockout/admin-seeding rules (paths-scoped)
    testing.md               test-per-feature, mock-first units, user-perspective assertions
    data.md                  data-script rules — no bulk staging, explicit encodings
    README.md                paths-scoped loading + rule-authoring principles
  skills/
    dok3-skill-evolve/            self-improving meta skill ("Learned warnings" pattern)
    status/                   multi-stack status check
    review/                   code-reviewer + security-audit wrapper
    dok3-memory-factcheck/         memory fact-check — verify claims against code/DB/issues, correct stale
    dok3-security-precheck/        pre-audit security sweep → issues → parallel fixes
    dok3-docs-sync/                doc currency — claim-by-claim verification + parallel-language sync
    dok3-handoff/                  session dok3-handoff — issue body when a tracker exists, HANDOFF.md otherwise
    yd-*/                     15 general skills — 13 moved from doksam-skills + dok3-cve-check (#79) + dok3-visual-brief (#153) (DB, Go, React, TS, builds, screen design, writing, CVE checks; Korean only)
  workflows/             (Claude Code lists them as /<name> commands — they run only when invoked)
    rules-audit.js           stored Workflow example — scan/verify/repair with human merge gate
  scripts/               (not auto-loaded — invoked explicitly)
    knowledge_graph.py       .claude ecosystem graph + --check broken-link gate
    personal-layer.sh        turns a personal AGENTS.<NAME>.md layer on/off for all three harnesses (#92)
  settings.json               hook wiring + default deny rules
  .scaffold.json              install choices (forge, stacks, lang, harness, skill sets) — read by --update / --uninstall / --dry-run (#104)
AGENTS.md                 project brain — rule SSOT (P0/P1/P2 + workflow)
AGENTS.yaml               machine-readable companion — generated from the presets/agents-yaml/ template, kept if present (#199)
scripts/check-agents-yaml.sh  AGENTS.yaml validator — verbatim copy from the dok3-agents-yaml skill (#199)
presets/                  preset fragments (copy-overwrite model, grouped by kind in #81)
  stacks/<stack>/         per-stack fragments (rules + pre-commit.partial.sh + AGENTS.partial.md) — nextjs, bun, ops, ...
  forge/github/           GitHub forge — gh, PRs, `Closes #N` auto-close
  forge/gitlab/           GitLab forge — glab, MRs, `Closes #N` auto-close (verify after merge)
  agents-yaml/            installable AGENTS.yaml templates (AGENTS.yaml Korean, AGENTS.en.yaml English, same keys) (#199)
  lang/en/                English overlay (base/, forge/<forge>/, stacks/<stack>/) — see `--lang` below
  skills/personal/        opt-in bundle: 12 skills + 4 agents, merged only with `--with-personal-skills` (#78)
bin/                      agents-scaffold.sh bootstrap script
plugins/                  skill plugins yd-skills and yd-skills-personal (#82) — skills/ is a copy generated from the source (build-plugins.py)
.claude-plugin/           marketplace.json — one marketplace for Claude Code and Codex (#82)
scripts/                  user-facing — install-skills.sh (global skill install), make-offline-bundle.sh (offline bundle)
  dev/                    maintainer/CI only — run-skill-tests.sh, check-harness-matrix.py, spike-*-contract.sh, build-plugins.py
                          (scripts/ is never installed and is self-cleaned after an in-place install)
tests/                    bats regression suite for the bootstrap script
```

## Key patterns

- **P0/P1/P2 priority tiers**: defined in `common.md` + `AGENTS.md`. P0 = security/secrets/data destruction, no exceptions.
- **SDLC role split**: developer/tester/verifier agents + the `/sdlc-cycle` automation command.
- **skill-evolve / agent-evolve**: a self-improvement pattern that appends "Learned warnings" from mistakes. `dok3-skill-evolve` targets `.claude/skills/*.md`, `agent-evolve` targets `.claude/agents/*.md`.
- **Memory SSOT**: `.claude/memory/` (the system default path is not used). Type prefixes: `project_`/`feedback_`/`reference_`/`user_`.
- **Paths-scoped rules**: frontmatter `paths:` auto-loads a rule only while working on matching files.
- **Multi-agent isolation**: when parallel subagents may touch the same file concurrently, use `isolation: "worktree"`.
- **Install order**: base copy → forge preset → stack presets → (`--with-personal-skills`) `presets/skills/personal` → `--lang en` overlay → `{{PROJECT_NAME}}` substitution (skips `*/skills/dok3-*/*` to keep the planner template's placeholder) → move to `.agents/skills` and link `.claude/skills` → emit Codex/agy agents.
- **Recorded choices, staged compare**: an install writes its choices to `.claude/.scaffold.json`. `--update`, `--uninstall` and `--dry-run` replay them into a temporary directory and compare the project against that result file by file — presets, the English overlay and `pre-commit.sh` included — instead of comparing against the base alone (#104). Without the file, the choices are inferred from the project.
- **Skill tests**: each skill carries `tests/test_*.py` and `tests/claims.json`. `scripts/dev/run-skill-tests.sh` runs them per skill; `tests/test_skill_contracts.py` checks the claims format, referenced paths and trigger overlap.
