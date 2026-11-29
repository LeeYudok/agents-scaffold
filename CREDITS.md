# Credits — third-party origins

agents-scaffold bundles or adapts work from the following open-source projects.
Thank you to their authors.

| What in this repo | Upstream | License |
|---|---|---|
| `.claude/skills/search-first/` (and its English mirror) — ported and adapted from the upstream skill of the same name | [affaan-m/ECC](https://github.com/affaan-m/ECC) | MIT |
| `docs/ECC_MANIFESTS.md` — an analysis of the upstream `manifests/` install architecture | [affaan-m/ECC](https://github.com/affaan-m/ECC) | MIT |
| `.claude/skills/dok3-grill-me/` — an original skill designed as an opt-in alternative to the upstream `brainstorming` skill; the surrounding workflow (plan → TDD → review) follows the upstream's process, and `docs/superpowers/specs/` uses its spec-writing format | [obra/superpowers](https://github.com/obra/superpowers) | MIT |
| `.claude/skills/yd-*/`, `presets/skills/personal/`, `.claude/agents/yd-*.md`, the current `dok3-handoff`·`dok3-docs-sync`·`dok3-memory-factcheck`·`dok3-skill-evolve`, `scripts/install-skills.sh` and the skill tests/workflows — merged from doksam-skills@67e5948 (same author); this repo is now the source of truth (#78). Notices: [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) | [leeyudok/doksam-skills](https://github.com/leeyudok/doksam-skills) | MIT (Copyright (c) 2026 dok123) |

If you notice a missing attribution, please open an issue.
