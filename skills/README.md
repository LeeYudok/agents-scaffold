# skills/ — 스킬 원본

스킬마다 폴더 하나(`skills/<이름>/`)를 한 단계에 평탄하게 둔다. 그룹은 루트 리포 루트 `skills.yaml` 에서만 정한다(#272).

```
skills/<이름>/
├── SKILL.md      # frontmatter name(폴더명과 같게)·description(트리거) + 핵심 절차
├── scripts/      # (옵션) 스킬이 실행하는 스크립트
├── references/   # (옵션) 무거운 참조 자료 — 필요할 때만 읽는다
└── tests/        # (옵션) test_*.py, claims.json
```

새 스킬은 리포의 `templates/example-skill/` 을 복제해 만들고 `skills.yaml` 에 이름을 더한다.

## common — 기본 설치 (22개)

| 스킬 | 에이전트 | 설명 |
|---|---|---|
| [dok3-docs-sync](dok3-docs-sync/SKILL.md) | — | 문서 현행화(docs-sync) — 코드·구성이 바뀐 뒤(디렉터리 삭제·이동, 포트·명령·의존성 변경, 큰 리팩터링 머지) 에이전트 지침(AGENTS.md·CLA… |
| [dok3-handoff](dok3-handoff/SKILL.md) | — | 세션을 끊고 다음 세션에 넘기거나, 넘겨받은 핸드오프를 이어받을 때 사용한다. |
| [dok3-memory-factcheck](dok3-memory-factcheck/SKILL.md) | — | 에이전트 영속 메모리를 실제 근거(코드·DB·이슈 트래커·파일시스템)와 대조해 낡은 기억을 교정하고 죽은 기억을 아카이브 후보로 보고하는 감사 스킬. |
| [dok3-skill-evolve](dok3-skill-evolve/SKILL.md) | — | 사용자 피드백이나 에이전트의 실패 사례를 이 저장소 스킬의 SKILL.md 규칙으로 반영하는 메타 스킬. |
| [dok3-agents-yaml](dok3-agents-yaml/SKILL.md) | — | 저장소의 에이전트 지침을 사람용 AGENTS.md + 기계 판독용 AGENTS.yaml + 검증기 scripts/check-agents-yaml.sh 세 파일로 … |
| [dok3-blueprint](dok3-blueprint/SKILL.md) | ○ | 프로젝트의 구조·기록 흐름·구현 현황·남은 작업을 JSONL 데이터로 적고 bun+Vite+React 청사진 화면(localhost:5173/blueprint/)… |
| [dok3-cve-check](dok3-cve-check/SKILL.md) | ○ | pnpm 프로젝트 의존성의 알려진 취약점(CVE·GHSA·악성 패키지 MAL)을 점검하고 보완할 때 사용한다. |
| [dok3-db](dok3-db/SKILL.md) | ○ | 엔진과 무관한 관계형 설계를 다룰 때 사용한다 |
| [dok3-frontend-build](dok3-frontend-build/SKILL.md) | ○ | pnpm 워크스페이스와 Vite 빌드를 설정·정비하거나, 의존성·락파일·번들 크기·폐쇄망 self-host 문제를 다룰 때 사용한다. |
| [dok3-go](dok3-go/SKILL.md) | ○ | Go 코드를 작성·리뷰·리팩터링하거나 에러 처리, 동시성, 테스트, net/http 서버, go:embed 를 다룰 때 사용한다. |
| [dok3-mobile-web-planner](dok3-mobile-web-planner/SKILL.md) | ○ | 사용자가 모바일 웹/앱의 기획서 / 화면설계서 / 스토리보드(storyboard) / 와이어프레임(wireframe) / IA / 화면기획을 요청할 때 도메인 불… |
| [dok3-nextjs](dok3-nextjs/SKILL.md) | ○ | dok3-mobile-web-planner의 Storyboard와 Business Rules를 동작하는 웹앱으로 구현할 때 사용한다. |
| [dok3-oracle](dok3-oracle/SKILL.md) | ○ | Oracle Database 에서 SQL·PL/SQL 을 작성하거나 PostgreSQL 에서 옮겨 올 때, 빈 문자열 NULL·DATE 시각·VARCHAR2 바이… |
| [dok3-pentest-report-kr](dok3-pentest-report-kr/SKILL.md) | — | 모의해킹·침투테스트·취약점 점검 결과(개별 finding 목록이나 보안 점검 도구의 findings JSON)를 한국어 종합 보안 점검 보고서로 조립한다. |
| [dok3-pg](dok3-pg/SKILL.md) | ○ | PostgreSQL 고유 동작(timestamptz·numeric·실행계획·잠금을 잡는 ALTER·CREATE INDEX CONCURRENTLY·VACUUM·직렬… |
| [dok3-privacy-gate](dok3-privacy-gate/SKILL.md) | — | 공개 전 Git 변경과 텍스트에서 인증정보, 개인 PC 경로, 내부 호스트·IP를 검사한다. 자동 검사에는 Bun이 필요하다. |
| [dok3-react](dok3-react/SKILL.md) | ○ | React 컴포넌트를 설계·구현·리팩터링하거나 상태 관리, useEffect 남용, 리렌더 성능, 접근성 문제를 다룰 때 사용한다. |
| [dok3-sqlite](dok3-sqlite/SKILL.md) | ○ | SQLite 파일을 직접 읽고 쓰거나, 읽기 전용 조회·WAL·잠금·마이그레이션·동적 테이블명 주입 같은 SQLite 고유 문제를 다룰 때 사용한다. |
| [dok3-system-architecture-diagram](dok3-system-architecture-diagram/SKILL.md) | — | 참조 이미지·요구사항으로 편집 가능한 시스템 구성도 SVG 를 만든다(네트워크 구역·서버·DB·연결선). |
| [dok3-typescript](dok3-typescript/SKILL.md) | — | TypeScript 코드를 작성·리뷰할 때 타입 경계, 비동기 상태, DOM 접근, strict 설정을 점검한다. |
| [dok3-visual-brief](dok3-visual-brief/SKILL.md) | ○ | 사업계획서·결재 문서·제안서·현황 보고를 그림 중심 한 페이지(HTML)로 만든다. |
| [dok3-writer-kr](dok3-writer-kr/SKILL.md) | ○ | doksam 스타일 한국어 글쓰기·교정·요약 — 의미가 전달되는 논리적 단문, 번역투·군더더기 제거, 주장마다 |

## personal — doksam 환경 전용 옵트인(`--personal`) (12개)

프로젝트 설치(agents-scaffold)에 들어가지 않을 수 있어 링크하지 않는다.

| 스킬 | 에이전트 | 설명 |
|---|---|---|
| `dok3-orchestrator` | — | dok3orchestrator MCP 로 여러 저장소·여러 에이전트(Pi·Codex·Claude·Hermes·Antigravity)에 걸친 작업을 쪼개 위임하고… |
| `dok3-hugo-tech-blog` | — | Write, expand, validate, and safely publish Korean Hugo technical-course chapters in the d… |
| `dok3-agents-mem` | — | 에이전트 메모리·전역 지침·설정을 GitLab agents-mem 레포에 백업하고 되돌린다. |
| `dok3-claude-auth-sync` | — | 한 PC 에서 claude login 으로 다시 인증한 Claude Code 로그인을, 사용자가 등록해 둔 다른 PC·서버에도 똑같이 맞춘다. |
| `dok3-doksam-ui` | ○ | doksam 프로젝트의 UI 를 만들거나 수정할 때, 사용자가 "ui.doksam.com 참고" / "doksam-ui" / "독삼 표준 UI" 라고 말할 때, … |
| `dok3-finguard` | ○ | FinGuard CLI로 소스코드 취약점을 점검하고 심각도 기반 보안 게이트와 제한된 수정·재검증 루프를 수행할 때 사용한다. |
| `dok3-git-ship` | — | GitLab 레포에 에이전트(Claude Code·Codex·Antigravity)가 작업을 올리는 절차 — 이슈 등록, batch/<agent>-<날짜>-<8자… |
| `dok3-git-sync` | — | 여러 호스트(맥·server1·doksam 등)에 클론해 둔 같은 저장소를 맞춘다 |
| `dok3-naver-blog` | — | Playwright MCP 로 네이버 블로그(SmartEditor ONE)에 글을 올리고 관리한다 |
| `dok3-script-editor` | ○ | 시연·데모 영상의 내레이션 대본(md 표)을 웹 에디터로 고치고, 줄별 음성 합성(OmniVoice)·시각 맞춤·장면 렌더·배경음 믹싱·장면 클립까지 레포 설정(… |
| `dok3-sdlc-orchestrator` | ○ | 사용자가 "홈페이지 만들어줘" 등 단일 요청으로 서비스 전체 제작을 원할 때 기획(dok3-mobile-web-planner), 구현(dok3-nextjs), 보… |
| `dok3-session-recording` | — | 사용자가 "녹음시작" / "녹음 시작" / "강의 녹음" / "회의 녹음" / "전사 시작" 이라고 하거나, 실시간 강의·회의·교육 세션의 녹음과 요약을 요청할 … |

## scaffold — agents-scaffold 프로젝트 설치 전용 (4개)

| 스킬 | 에이전트 | 설명 |
|---|---|---|
| [dok3-grill-me](dok3-grill-me/SKILL.md) | — | 사용자가 /dok3-grill-me 를 호출하거나 아이디어·기능 요청·스펙을 구현 전에 굽고(grill)·압박 검증하고·심문해 달라고 할 때 사용. |
| [dok3-review](dok3-review/SKILL.md) | — | 코드 변경사항 전체 리뷰. |
| [dok3-security-precheck](dok3-security-precheck/SKILL.md) | — | 외부 보안팀 코드 검사 전 자체 사전점검. |
| [dok3-status](dok3-status/SKILL.md) | — | 프로젝트 상태 한눈에 보기. |

## 작성 규약

- 테스트 가능한 단언은 `tests/claims.json` 에 `{id, kind, rule, test}` 로 적는다. `rule` 은 SKILL.md 나 `references/*.md` 에 글자 그대로 있어야 한다.
- 스킬 테스트는 레포 루트에서 `scripts/run-skill-tests.sh [스킬명]` 으로 돌린다.
- `tests/test_skills_manifest.py` 가 `skills.yaml` 과 폴더가 1:1 인지 검사한다.
- description 트리거가 다른 스킬과 겹치면 경계(“X 는 Y 가 맡는다”)를 적어 가른다.
- 외부 스킬 목록은 이 리포의 `skills/EXTERNAL-SKILLS.md`.
