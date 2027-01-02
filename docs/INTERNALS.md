# agents-scaffold — 내부 구조

생성되는 `.claude/` 트리와 설계 패턴. 개요는 [README](../README.ko.md) 참조.

## 무엇이 들어있나

```
.claude/
  agents/
    security-audit.md   12-item P0/P1 보안 그레프 스캔
    db-migration.md     DDL 안전성 검증 + 롤백 SQL 생성
    sdlc-developer.md   최소 범위 구현 에이전트 (SDLC 역할 분리)
    sdlc-tester.md      AC/TC 테스트 작성 에이전트
    sdlc-verifier.md    파이프라인 실행·리포트 에이전트
    agent-evolve.md     자기개선 메타 에이전트 — 실행 피드백으로 agents/*.md 자동 개선
    dok3-*.md             dok3-* 스킬 에이전트 13개 (#78) — 원본 실파일, Codex·agy 용은 여기서 생성
  commands/            (Claude Code 에서는 레거시 — 슬래시 커맨드가 skills 로 통합됨)
    sonar.md            SonarQube 분석 (CE task 폴링, sqp_/squ_ 구분)
    sdlc-cycle.md       5단계 SDLC 자동화
    knowledge-graph.md  .claude 지식 그래프 재생성 + 깨진 링크 체크
  hooks/
    pre-commit.sh       pre-commit 게이트 골격 (스택 partial 진입점)
    post-edit-format.sh PostToolUse(Edit|Write) → 자동 포맷
    post-test-notify.sh PostToolUse(Bash, *test*) → 터미널 알림
    stop-memory-remind.sh Stop hook → 세션-once 메모리 리마인드
    compact-remind.sh     SessionStart(compact) hook → 압축 직후 재진입 정리 리마인드
    cc-check.ts         PostToolUse(Bash, git commit) → CC > 15 경고
  memory/
    MEMORY.md           auto-memory 인덱스 (SSOT)
    README.md           메모리 타입·운용 규칙
  rules/
    common.md           P0/P1/P2 우선순위 체계 + 공통 워크플로 (항상 로드)
    security.md         시크릿/인증 P0 + 록아웃·관리자 주입 규칙 (paths 스코프)
    testing.md          기능당 1테스트, mock 단위 우선, 사용자 관점 어설션
    data.md             데이터 스크립트 규칙 — 대량 스테이징 금지, 인코딩 명시
    README.md           paths 스코프 로드 + 룰 작성 원칙
  skills/
    dok3-skill-evolve/       자기개선 메타 스킬 (Learned warnings 패턴)
    status/             멀티스택 상태 체크
    review/             code-reviewer + security-audit 래퍼
    dok3-memory-factcheck/   메모리 사실 검증 — 코드·DB·이슈 대조로 stale 정정
    dok3-security-precheck/  감사 대비 보안 사전점검 → 이슈 → 병렬 수정
    dok3-docs-sync/          문서 현행화 — 주장별 사실 대조 + 다국어 짝 파일 동시 갱신
    dok3-handoff/            세션 핸드오프 — 트래커가 있으면 이슈 본문, 없으면 HANDOFF.md
    dok3-*/             범용 전문 스킬 18개 (DB·Go·React·TS·빌드·화면설계·글쓰기·CVE 점검·그림 중심 결재 문서 등, 한국어 전용)
  workflows/            (Claude Code 는 /<name> 커맨드로 목록에 올린다 — 실행은 명시 호출로만)
    rules-audit.js      저장형 Workflow 예제 — 스캔/검증/수정, 머지는 사람 게이트
  scripts/              (자동 로드 아님 — 명시 호출로만 실행)
    knowledge_graph.py  .claude 생태계 그래프 + --check 깨진 링크 게이트
    personal-layer.sh   개인 추가 지침 AGENTS.<NAME>.md 를 세 하네스에 켜고 끈다 (#92)
  settings.json         hooks 와이어링 + deny 기본값
  .scaffold.json        설치 선택 기록(forge·스택·언어·하네스·스킬 묶음) — --update / --uninstall / --dry-run 이 읽는다 (#104)
AGENTS.md               프로젝트 브레인 — 규칙 SSOT (P0/P1/P2 + 워크플로)
AGENTS.yaml             기계 판독용 짝 — 설치 때 presets/agents-yaml/ 템플릿에서 생성, 있으면 보존 (#199)
scripts/check-agents-yaml.sh  AGENTS.yaml 검증기 — dok3-agents-yaml 스킬 사본 그대로 설치 (#199)
presets/                프리셋 조각 (복사 덮어쓰기 방식, #81 에서 종류별로 묶음)
  stacks/<stack>/       스택별 조각 (rules + pre-commit.partial.sh + AGENTS.partial.md) — nextjs·bun·ops 등
  forge/github/         GitHub forge — gh, PR, `Closes #N` 자동 클로즈
  forge/gitlab/         GitLab forge — glab, MR, `Closes #N` 자동 클로즈(머지 후 확인)
  agents-yaml/          설치용 AGENTS.yaml 템플릿(AGENTS.yaml 한국어·AGENTS.en.yaml 영어, 키 동일) (#199)
  lang/en/              영어 오버레이 (base/·forge/<forge>/·stacks/<stack>/) — 아래 `--lang` 참조
  skills/personal/      옵트인 스킬 13개·에이전트 4개 — `--with-personal-skills` 때만 머지 (#78)
bin/                    agents-scaffold.sh 부트스트랩 스크립트
harnesses/              하네스 어댑터(claude·codex·agy·pi·omp) 및 상태/애드온 관리자(state.ts·addons.ts)
plugins/                플러그인 skills · review · toolbox · context-guard (#82, #242) — skills·toolbox 는 원본 사본(build-plugins.ts)
.claude-plugin/         marketplace.json — Claude Code·Codex 공용 마켓플레이스 (#82)
scripts/                사용자용 — install-skills.sh(스킬 전역 설치)·make-offline-bundle.sh(폐쇄망 번들)
  dev/                  메인테이너·CI 전용 — run-skill-tests.sh·check-harness-matrix.py·spike-*-contract.sh·build-plugins.ts
                        (scripts/ 전체가 설치 대상이 아니며 in-place 설치 후 self-clean)
```

## 이 레포 메인테이너 규칙 (#197)

루트 `AGENTS.md` 는 설치 때 사용자 프로젝트로 복사되는 **템플릿**이다. 이 레포에서만 통하는 사실은 거기 넣지 않고 여기와 `AGENTS.yaml`(레포 전용, 설치되지 않음 — 타깃에는 `presets/agents-yaml/` 템플릿과 검증기가 대신 깔리고, in-place 설치는 이 파일을 템플릿으로 바꾼다, #199)에 둔다. 구성요소·경로·명령이 바뀌면 둘을 함께 고치고 `scripts/check-agents-yaml.sh` 로 검증한다. 날짜·버전 값은 따옴표로 감싼다.

- **스킬 원본은 LeeYudok/skills (#183).** `skills/`·`.claude/agents/dok3-*.md`·`presets/skills/personal/.claude/agents/`·`scripts/install-skills.sh`·`tests/test_install_skills.sh` 는 [LeeYudok/skills](https://github.com/LeeYudok/skills) 의 동기화 사본이다. 여기서 고치지 않는다 — skills 리포에서 고치고 머지하면 `Sync skills` 워크플로(매일·수동)가 동기화 PR 을 연다. 로컬에서 바로 맞추려면 `scripts/sync-skills.sh`, 차이만 보려면 `--check`. 받아온 커밋은 `.skills-upstream` 에 남는다.
- **관련 레포 주소는 `docs/related-repos.json` (#195).** dotfiles·skills 주소를 한 번만 정의한다(`AGENTS.yaml` 의 `x-related_repos` 도 같은 값). 원본을 옮기면 `url` 을 바꾸고 옛 주소를 `previous_urls` 에 넣은 뒤 `python3 scripts/dev/check-related-repos.py` 로 남은 옛 링크를 찾아 고친다. CI(`test.yml`)도 같은 검사를 돌린다.
- **외부 스킬**은 설치·커밋하지 않는다. 후보는 `skills/EXTERNAL-SKILLS.md`.

## 주요 패턴

- **P0/P1/P2 우선순위**: `common.md` + `AGENTS.md` 에 정의. P0 = 보안/시크릿/데이터 파괴, 예외 없음.
- **SDLC 역할 분리**: developer/tester/verifier 에이전트 + `/sdlc-cycle` 자동화 명령.
- **skill-evolve / agent-evolve**: 실수에서 "Learned warnings" 추가하는 자기개선 패턴. skill-evolve는 `.claude/skills/*.md`, agent-evolve는 `.claude/agents/*.md` 대상.
- **메모리 SSOT**: `.claude/memory/`(시스템 기본 경로 미사용). 타입접두 `project_`/`feedback_`/`reference_`/`user_`.
- **paths 스코프 룰**: frontmatter `paths:` 로 해당 파일 작업 시에만 자동 로드.
- **멀티에이전트 격리**: 병렬 서브에이전트 파일 동시수정 → `isolation: "worktree"`.
- **설치 순서**: 베이스 복사 → forge 프리셋 → 스택 프리셋 → (`--with-personal-skills`) `presets/skills/personal` → `--lang en` 오버레이 → `{{PROJECT_NAME}}` 치환(`*/skills/dok3-*/*` 는 제외 — planner 템플릿 자리표시자 보존) → `.agents/skills` 로 이동·`.claude/skills` 링크 → Codex·agy 에이전트 생성.
- **선택 기록과 재현 비교**: 설치는 선택을 `.claude/.scaffold.json` 에 쓴다. `--update`·`--uninstall`·`--dry-run` 은 그 선택으로 임시 디렉터리에 다시 설치하고, 프로젝트를 그 결과와 파일 단위로 비교한다. 베이스만이 아니라 프리셋·영어 오버레이·`pre-commit.sh` 까지 비교한다(#104). 파일이 없으면 프로젝트에서 선택을 추론한다.
- **스킬 테스트**: 스킬마다 `tests/test_*.py` 와 `tests/claims.json` 을 둔다. `scripts/dev/run-skill-tests.sh` 가 스킬별로 돌리고, `tests/test_skill_contracts.py` 가 claims 형식·참조 경로·트리거 중복을 검사한다.
