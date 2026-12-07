# agents/ — AI 팀원 (서브에이전트 정의)

작업 특화 서브에이전트. 각 에이전트 = 마크다운 1파일. frontmatter:

| 필드 | 용도 |
|---|---|
| `name` | 에이전트 이름 |
| `description` | 언제 위임할지(자동 선택 기준) |
| `tools` | 접근 가능 도구(쉼표 구분) |
| `model` | `sonnet`/`opus`/`haiku`/`inherit`(부모 세션 상속) 또는 전체 모델 ID. 작업 강도별 차등 — 기계적 스캔·대량 반복=haiku, 일반 구현·리뷰=sonnet, 심층 판단·보안=opus |
| `memory` | `user`/`project`/`local` — 세션 간 컨텍스트 학습 |
| `maxTurns` | 중단 전 최대 턴 |

신규 생성 시 `{{PROJECT_NAME}}-ag-*` prefix 권장. 동봉 예시: `code-reviewer.md`.

**`dok3-*` 에이전트 (#78)**: 같은 이름의 `dok3-*` 스킬로 들어가는 입구다 — 행동 규칙은 스킬의 `SKILL.md` 에만 있고,
에이전트 본문은 그 스킬을 따르라고만 적는다. 기본 13개(`dok3-blueprint`·`dok3-db`·`dok3-frontend-build`·
`dok3-go`·`dok3-mobile-web-planner`·`dok3-nextjs`·`dok3-oracle`·`dok3-pg`·`dok3-react`·
`dok3-sqlite`·`dok3-writer-kr`·`dok3-visual-brief`·`dok3-cve-check`)는 여기에, 옵트인 4개(`dok3-doksam-ui`·`dok3-finguard`·`dok3-script-editor`·
`dok3-sdlc-orchestrator`)는 `presets/skills/personal/.claude/agents/` 에 있고 `--with-personal-skills` 때 들어온다.
설치기는 두 동기화 사본을 `.agents/src/agents/`에 모은다.

**Codex·agy 용 생성물 (#64)**: `--harness codex|agy|all` 이면 `.agents/src/agents/`의 원본을 Codex `.codex/agents/<이름>.toml`
(`developer_instructions` = 본문)과 agy `.agents/agents/<이름>.md`(`name`·`description` 만)로 생성한다. 프로젝트 에이전트는 `.agents/src/agents/`에서 수정한다. `name`·`description` 은 한 줄 값이어야 하고, 본문에 `'''` 가 있으면 Codex 용은 건너뛴다.
`tools`·`model`·`memory` 는 Claude Code 전용이다(agy 는 이 필드가 있으면 에이전트를 빼므로 생성물에 넣지 않는다).

Workflow 스크립트에서 에이전트를 부를 땐 `model` 외에 `effort`(low~max)로도 강도를
조절할 수 있다 — `workflows/README.md` 참조.
