# skills

agents-scaffold 의 범용 스킬 묶음이다. 스킬 본문은 한국어다.

<!-- skills:start — scripts/dev/build-plugins.ts 가 skills.yaml 에서 생성한다 -->
스킬 22개(skills.yaml 그룹 `common`):

- `dok3-docs-sync`
- `dok3-handoff`
- `dok3-memory-factcheck`
- `dok3-skill-evolve`
- `dok3-agents-yaml`
- `dok3-blueprint`
- `dok3-cve-check`
- `dok3-db`
- `dok3-frontend-build`
- `dok3-go`
- `dok3-mobile-web-planner`
- `dok3-nextjs`
- `dok3-oracle`
- `dok3-pentest-report-kr`
- `dok3-pg`
- `dok3-privacy-gate`
- `dok3-react`
- `dok3-sqlite`
- `dok3-system-architecture-diagram`
- `dok3-typescript`
- `dok3-visual-brief`
- `dok3-writer-kr`
<!-- skills:end -->

```bash
claude plugin marketplace add LeeYudok/agents-scaffold && claude plugin install skills@agents-scaffold
codex plugin marketplace add LeeYudok/agents-scaffold && codex plugin add skills@agents-scaffold
```

[Antigravity·OpenCode·Pi 설치](../../docs/SKILLS.md#antigravityopencodepi에서-플러그인-설치)

플러그인의 `skills/` 는 원본 `LeeYudok/skills` 의 `skills/<이름>/`(그룹 `common`) 에서 `scripts/dev/build-plugins.ts` 가 생성한 사본이다.
여기를 직접 고치지 말고 원본을 고친 뒤 다시 생성한다(CI 가 드리프트를 막는다). 프로젝트 규칙·훅·서브에이전트는
플러그인으로 배포되지 않는다 — 프로젝트에는 `bin/agents-scaffold.sh` 로 설치한다.
