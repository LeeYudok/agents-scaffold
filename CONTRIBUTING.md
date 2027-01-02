# Contributing to agents-scaffold

Thanks for considering a contribution! agents-scaffold is a minimal `.claude/`
bootstrap template, not a running application — most contributions are Markdown
(rules, agent/skill definitions) and small shell scripts (hooks,
`bin/agents-scaffold.sh`, `presets/stacks/*/.claude/hooks/pre-commit.partial.sh`).
The easiest way to make a first contribution is a **new stack preset** — see
the section below and the issues labeled
[`good first issue`](https://github.com/LeeYudok/agents-scaffold/issues?q=is%3Aissue+is%3Aopen+label%3A%22good+first+issue%22).

## Workflow (GitHub)

1. **Issue first.** Open a GitHub issue before starting work, except for
   trivial typo fixes. Note the issue number — it should appear in the branch
   name, commits, and the pull request.
2. **Fork & branch**: `type/issue-<N>-<slug>`, where `type` is one of
   `feat`, `fix`, `chore`, `docs`. Example: `docs/issue-14-contributing-spec`.
3. **Commit messages** include the issue number, e.g.
   `docs: add preset spec (#14)`. Keep unrelated changes in separate commits.
4. **Run the tests locally** before opening a PR:

   ```bash
   # bats (bootstrap script + presets); install: https://bats-core.readthedocs.io
   bats tests/agents-scaffold.bats

   # python unit tests (hook/link-checker helpers)
   python3 -m unittest discover -s tests

   # bun unit tests (plugin contract, hook adapter, state, add-ons, context-guard)
   bun test tests/build-plugins.test.ts tests/hook-adapter.test.ts tests/helper-hooks.test.ts tests/state.test.ts tests/addons.test.ts tests/context-guard.test.ts

   # repository quality rubric score (Go / Bun)
   go run -C scripts/go .
   bun ./scripts/bun
   ```

   The writing checker uses Go 1.22+ and the standard library only. Its Python entry
   point delegates to the Go binary; set `CHECK_WRITING_BIN` to use an already built binary.
   Run `gofmt -l .`, `go vet ./...` and `go test ./...` in `skills/dok3-writer-kr/go`
   when changing the writing checker. Build artifacts belong in the user cache,
   not in the skill or plugin payload.

   The same suite runs in CI on every PR — a green run is required to merge.
5. **Pull request** against `main` with `Closes #<N>` in the description.
   Merging auto-closes the issue.
6. **Changelog and version.** A change users can notice gets a line under the unreleased heading of
   [CHANGELOG.md](CHANGELOG.md). A release bumps `SCAFFOLD_VERSION` in `bin/agents-scaffold.sh` to match the tag.
7. **Review.** Changes to `bin/agents-scaffold.sh`, `.claude/hooks/pre-commit.sh`,
   or any `pre-commit.partial.sh` get extra scrutiny — these are load-bearing
   for every repo that bootstraps from this template.

## What to change where

- **Core skeleton** (`.claude/agents/`, `.claude/commands/`, `.claude/hooks/`,
  `.agents/src/rules/common.md`, `.claude/skills/`, `AGENTS.md`): applies to every consuming repo regardless of stack. Changes
  here have the widest blast radius — keep them stack-agnostic.
- **Stack presets** (`presets/stacks/<stack>/`): opt-in, applied only when a repo
  selects that stack via `bin/agents-scaffold.sh --stack <name>`. See
  [docs/PRESET_SPEC.md](docs/PRESET_SPEC.md) for the required layout.
- **English overlay** (`presets/lang/en/`): the English mirror of the Korean
  originals. If you change a Korean rule/agent/skill, mirror the change in
  `presets/lang/en/` in the same PR (and vice versa). Executable scripts are
  written once and shared — do not duplicate them into the overlay. The exception is a hook whose output is prose
  for the agent (`compact-remind.sh`, `stop-memory-remind.sh`), which has an English copy in the overlay.
- **This repo's own memory** (`.claude/memory/*.md` other than `README.md` and `MEMORY.template.md`): maintainer
  notes for this repo. They are never installed (#80). Any other repo-only file you add under `.claude/` must be
  registered in `is_repo_private()` in `bin/agents-scaffold.sh`.
- **Skill plugins** (`plugins/`, `.claude-plugin/marketplace.json`): `plugins/*/skills/` and the skill lists in the plugin
  descriptions and READMEs are generated from `skills.yaml` (#234). After changing a `dok3-*` skill or
  dok3-handoff/dok3-docs-sync/dok3-memory-factcheck/dok3-skill-evolve, run `bun scripts/dev/build-plugins.ts` and commit
  the output with the change (#82; CI fails on drift).
- **Maintainer scripts** (`scripts/dev/`): CI and measurement tools. `scripts/` itself holds only user-facing tools.
- **Skill triggers** (`.claude/skills/<name>/tests/triggers.json`): a new visible skill needs at least three queries that
  should trigger it and three that should not (CI checks the format). `scripts/dev/eval-skill-triggers.py` runs them
  through `claude plugin eval`; it calls a model, so run it by hand after changing a `description` (#131).
- **Bootstrap script** (`bin/agents-scaffold.sh`): the only piece of logic that
  copies files, applies presets, and substitutes placeholders. Changes here
  affect every mode of consumption — test them with the bats suite.

## Contributing a new stack preset

1. Read [docs/PRESET_SPEC.md](docs/PRESET_SPEC.md) in full — it defines the
   required directory layout, `paths:` frontmatter rules, and the
   `pre-commit.partial.sh` contract (in particular: **never call `exit 0`**
   inside a partial — see the "Why partials must not `exit 0`" section, which
   documents a real regression).
2. Create `presets/stacks/<stack>/.agents/src/rules/<stack>.md` and, if the stack has an
   automatable build/lint/test step, `presets/stacks/<stack>/.claude/hooks/pre-commit.partial.sh`.
   A preset without a meaningful automated gate (e.g. `ops`) may omit the
   partial entirely.
3. Add the English rule file at `presets/lang/en/stacks/<stack>/.agents/src/rules/<stack>.md`.
4. Add a row to the stack preset table in `docs/OPTIONS.md` and `docs/OPTIONS.en.md`
   (rule file + pre-commit gate description).
5. Bootstrap a scratch repo with `bin/agents-scaffold.sh /tmp/scratch --stack
   <your-stack> --name scratch` and confirm:
   - the rule file lands at `.agents/src/rules/<stack>.md` with correct
     frontmatter `paths:`,
   - the partial is appended into `.claude/hooks/pre-commit.sh` after the
     `# --- STACK CHECKS` marker,
   - a deliberate build/lint failure in the scratch repo makes
     `git commit` exit non-zero, and a passing build commits cleanly,
   - combining your new stack with at least one existing stack still runs
     both gates.
6. Open an issue, then a branch/PR per the workflow above.

## Style

- Documentation is written in standard, professional Korean (`README.ko.md` and
  the Korean originals) or English (`README.md` and `presets/lang/en/`) —
  no emoji as icons or decoration, per this project's visual conventions.
  Contributing in English only is fine — maintainers will help with the
  Korean side if you can't.
- Shell scripts: `set -euo pipefail` at the top, POSIX-compatible where
  practical since presets run under whatever shell the consuming repo's CI
  provides.
