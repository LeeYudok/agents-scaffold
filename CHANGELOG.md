# Changelog

Notable changes to agents-scaffold. Versions follow [Semantic Versioning](https://semver.org/); the version is
`SCAFFOLD_VERSION` in `bin/agents-scaffold.sh` and matches the release tag.

## 1.0.0 — 2027-01-02

First tagged release. Everything before it shipped from `main` without a version.

### Added
- Replaced the `hermes` harness with `omp` (oh-my-pi), generating `.omp/rules/*.md` and `.omp/agents/*.md` from `.agents/src/` (#256).
- Added `--with-dok3-skills` / `--no-dok3-skills` as primary flags while keeping `--with-yd-skills` / `--no-yd-skills` as aliases.
- Added the official 100-point evaluation rubric (`docs/EVALUATION.md`, `docs/EVALUATION.en.md`) and offline scorers (`scripts/go`, `scripts/bun`).
- Fixed `--uninstall` leaving an empty `.opencode/` directory behind.
- `dok3-a2a-orchestrator` / `dok3-orchestrator`: coordinates multi-repo work across the A2A/ACP agent pool — a single coordinator
  lease with CAS failover, a task DAG validated by `scripts/check_task_dag.py` (unique IDs, dependency
  existence, cycle detection, finished dependencies, owner ≠ reviewer, active worktree/branch
  isolation, merge evidence, retry attempts, evidence hashes), worktree isolation, cross-agent
  verification evidence and bounded failure reassignment. It defers single-repo web E2E to
  `dok3-sdlc-orchestrator` and same-host Orca workers to `orchestration` (#161).
- `dok3-visual-brief`: builds a one-page, diagram-first brief (HTML) for business plans and approval documents from a
  single `brief.json` — a layered architecture diagram, a metro-style flow map, comparison rows, a schedule and decision
  cards drawn as SVG, three curated palettes, and `check_brief.py` for contrast, hue count, text size and missing
  diagrams (#153).
- `dok3-writer-kr`: warning-level and per-sentence count rules drawn from five more style guides, notation profiles
  (`--profile`, `references/profiles/`), an OpenAI-compatible endpoint for proofreading and summaries
  (`WRITER_LLM_BASE_URL`), and prebuilt `check-writing` binaries for Windows, Linux and macOS on each release (#137).
- `dok3-writer-kr`: twelve writing tasks (issue, notice, incident report, meeting summary) with a scorer and a blind
  comparison sheet, to measure whether text written with the skill is better than text written without it (#139).
- `dok3-writer-kr`: `references/flow.yaml` maps every step, branch, tool option and environment variable of the skill;
  `scripts/flow_map.py --check` fails when a section, option, variable or file is missing from the map, and
  `--write` renders `references/flow.md` (Mermaid diagrams and step tables) from it (#143).
- `--version`, `--list-stacks`, `--dry-run` and `--uninstall`.
- `.claude/.scaffold.json` records the choices made at install time (forge, stacks, language, harness, skill sets).
- `--with-yd-skills` / `--no-yd-skills`. English installs (`--lang en`) no longer receive the Korean-only `dok3-*` expert skills by default.
- An install summary with next steps (fill in `AGENTS.md`, check the gate, commit).
- `AGENTS_SCAFFOLD_REF` accepts tags; `AGENTS_SCAFFOLD_SHA256` verifies the downloaded template.
- `SECURITY.md`, `CODE_OF_CONDUCT.md`, a release workflow that publishes the offline bundle with `SHA256SUMS`.
- Contract tests for the agentskills limits: `name` equals the directory and is at most 64 characters, `description` is at most
  1024 characters, `SKILL.md` stays under 500 lines. `dok3-handoff` and `dok3-mobile-web-planner` moved their templates to `references/`.
- `dok3-writer-kr` checker: paragraph and list rules (repeated sentence endings, sentence-initial conjunctions, a colon
  opening a list, bound nouns, bold-prefixed list items), a third severity `참고` that never changes the exit code, and an
  optional `--morph` pass that runs only when kiwipiepy is installed.
- Trigger queries (`tests/triggers.json`) for the 21 visible skills and `scripts/dev/eval-skill-triggers.py`, a manual runner
  that scores them with `claude plugin eval`.

### Changed
- `--update` replays the recorded choices (or infers them for older installs) and compares against that result,
  so forge/stack presets, the English overlay and `pre-commit.sh` are compared instead of being skipped or reverted.
- An unknown `--stack` is an error that lists the available stacks. It used to warn and exit 0.
- The git hook is written where git actually runs it: worktrees, submodules and `core.hooksPath` are handled,
  and `--update` wires a missing hook.
- The generated `settings.json` denies more variants (`rm -fr`, `git push -f`, nested `.env`, editing `.env`)
  and asks before `git reset --hard` and `git push --force-with-lease`.

### Fixed
- Re-running the installer overwrote an edited `AGENTS.md`. It is now saved as `AGENTS.md.bak-<timestamp>`.
- Re-running the installer spliced each stack gate into `pre-commit.sh` again, so it ran twice per commit.
- An option without its value printed `unbound variable`.
