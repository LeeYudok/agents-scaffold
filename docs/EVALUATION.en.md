# Evaluation Rubric

English | [한국어](EVALUATION.md)

Official 100-point rubric for measuring the quality and external adoption readiness of `agents-scaffold`.
Every checkable item is scored offline by [scripts/go/](../scripts/go/) (Go) and [scripts/bun/](../scripts/bun/) (Bun/TypeScript).

## Usage

```bash
# Go scorer (stdlib only)
go run -C scripts/go .
go run -C scripts/go . --json
go run -C scripts/go . --min-score 85

# Bun scorer (zero external packages)
bun ./scripts/bun
bun ./scripts/bun --json
bun ./scripts/bun --min-score 85
```

- Pass `--min-score N` to fail with exit code `1` when the total score is below `N`.
- Requires no network access or secrets. Both implementations emit identical scores and JSON schemas, verified by `tests/score-repo.test.ts`.

## Grades

| Score | Grade | Meaning |
| :---: | :---: | :--- |
| 90–100 | **A** | Production-Ready — meets external adoption and release standards |
| 80–89 | **B** | Strong — solid guardrails and tests, minor drift or release gaps |
| 70–79 | **C** | Functional — works, but has automation or documentation gaps |
| < 70 | **D** | Needs Work — fix key gaps before wider external release |

## Scoring Breakdown (100 points)

### 1. Architecture & Enforcement (20 pts)

| Check | Points | Criteria |
| :--- | :---: | :--- |
| OOB git pre-commit gate | 6 | `.claude/hooks/pre-commit.sh` exists and blocks staged `.env` files |
| Neutral source → harness adapters | 5 | `.agents/src/` source plus `harnesses/` adapters (`claude`, `codex`, `agy`, `pi`, `omp`) |
| Reversible, idempotent lifecycle | 5 | `bin/agents-scaffold.sh` supports `--dry-run`, `--update`, `--uninstall`, `.scaffold.json` |
| Air-gapped & Windows readiness | 4 | `bin/agents-scaffold.cmd`, `scripts/make-offline-bundle.sh`, `docs/OFFLINE_INSTALL*.md` |

### 2. Testing, CI & Automated Checks (20 pts)

| Check | Points | Criteria |
| :--- | :---: | :--- |
| Core test suites | 6 | `tests/*.bats`, `tests/test_*.py`, `tests/*.test.ts`, `tests/smoke-install.sh` |
| Cross-platform CI | 5 | `.github/workflows/test.yml` covers Linux, macOS bash 3.2, and Windows |
| Static analysis CI | 5 | `.github/workflows/test.yml` runs `shellcheck`, `ruff`, and `actionlint` |
| Drift gates | 4 | `check-doc-numbers.py`, `check-related-repos.py`, `knowledge_graph.py --check`, `build-plugins.ts --check` pass |

### 3. Evidence-Based Trust (15 pts)

| Check | Points | Criteria |
| :--- | :---: | :--- |
| Matrix consistency | 5 | `python3 scripts/dev/check-harness-matrix.py --no-expiry` passes |
| Harness coverage | 6 | Fraction of CLI harnesses in `harnesses/addons.ts` recorded in `docs/harness-matrix.json` |
| `full`-tier expiry policy | 4 | `full_max_age_days` policy + `.github/workflows/harness-matrix.yml` + not currently expired |

### 4. Documentation, Consistency & Onboarding (20 pts)

| Check | Points | Criteria |
| :--- | :---: | :--- |
| Multilingual README & core docs | 6 | `README.{md,ko.md,zh.md,ja.md}`, `OPTIONS`, `INTERNALS`, `TROUBLESHOOTING`, `SKILLS`, `OFFLINE_INSTALL`, `PRESET_SPEC` |
| Numbers & link integrity | 6 | `check-doc-numbers.py`, `knowledge_graph.py --check`, `check-related-repos.py` pass |
| Metadata & drift hygiene | 4 | `AGENTS.yaml` includes `harnesses`, no stale `yd-*` skill names in `docs/INTERNALS*.md`/`docs/index.html`, no stale `.claude/skills/dok3-writer-kr` path in `CONTRIBUTING.md` |
| External & LLM discoverability | 4 | `docs/llms.txt` and `docs/index.html` exist and reflect all supported harnesses |

### 5. Security, Safety & Governance (15 pts)

| Check | Points | Criteria |
| :--- | :---: | :--- |
| Open-source governance | 4 | `LICENSE`, `SECURITY.md`, `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md` |
| Pinned & verified install | 4 | `AGENTS_SCAFFOLD_REF` and `AGENTS_SCAFFOLD_SHA256` in `bin/agents-scaffold.sh` and `SECURITY.md` |
| CI security hygiene | 4 | `persist-credentials: false` and `permissions: contents: read` in `.github/workflows/test.yml` |
| Safe agent defaults | 3 | `deny` rules in `.claude/settings.json` plus secret blocking in `pre-commit.sh` |

### 6. Release & Operational Maturity (10 pts)

| Check | Points | Criteria |
| :--- | :---: | :--- |
| Issue & PR templates | 3 | `.github/ISSUE_TEMPLATE/` and `.github/PULL_REQUEST_TEMPLATE.md` |
| Changelog & release workflow | 3 | `CHANGELOG.md` and `.github/workflows/release.yml` |
| Tagged release matching version | 4 | Git tag `v<SCAFFOLD_VERSION>` exists (4 pts) vs unreleased (1 pt) |

## Principles

- Never weaken a check just to raise the score.
- Never mark an unmeasured harness capability as `pass`.
- The scorer measures verifiable repository facts, not external vanity metrics like star counts.
