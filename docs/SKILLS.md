# agents-scaffold — 스킬

설치하면 어떤 스킬이 들어가는지, 스캐폴드 없이 스킬만 설치하려면 어떻게 하는지 정리한다. 시작은
[README](../README.ko.md). English: [SKILLS.en.md](SKILLS.en.md).

## 설치하면 들어가는 것

| 설치 | 스킬 | 서브에이전트 | 내용 |
|---|---|---|---|
| `--lang ko` (기본) | 27 | 20 | 워크플로 스킬(한국어)과 `dok3-*` 전문 스킬 18개, 그 에이전트 13개 |
| `--lang en` | 9 | 7 | 워크플로 스킬(영어) |
| 어느 쪽이든 `--with-personal-skills` | +13 | +4 | 메인테이너 환경 전용 스킬 |

**워크플로 스킬 9개**: `review`, `status`, `dok3-security-precheck`, `dok3-docs-sync`, `dok3-handoff`,
`dok3-memory-factcheck`, `dok3-skill-evolve`, `dok3-grill-me`, 그리고 `example-skill`. `example-skill` 은 스킬을 새로 만들 때
복제하는 템플릿이다.

**`dok3-*` 전문 스킬 18개**: `dok3-pg`, `dok3-oracle`, `dok3-sqlite`, `dok3-db`,
`dok3-go`, `dok3-react`, `dok3-typescript`, `dok3-frontend-build`, `dok3-cve-check`, `dok3-mobile-web-planner`,
`dok3-nextjs`, `dok3-blueprint`, `dok3-agents-yaml`, `dok3-writer-kr`, `dok3-visual-brief`, `dok3-pentest-report-kr`, `dok3-privacy-gate`, `dok3-system-architecture-diagram`. 한국어로 쓰여 있고 영어 오버레이가 없다.
그래서 `--lang en` 설치에는 넣지 않는다.

| 옵션 | 효과 |
|---|---|
| `--with-yd-skills` | 영어 설치에 `dok3-*` 18개와 그 에이전트를 넣는다 |
| `--no-yd-skills` | 한국어 설치에서 뺀다 |
| `--with-personal-skills` | 옵트인 13개도 설치한다. 특정 GitLab·호스트·ui.doksam.com·FinGuard·Hugo 블로그를 전제하므로 다른 환경에서는 쓰기 어렵다 |

선택은 `.claude/.scaffold.json` 에 기록되고, `--update` 는 같은 묶음을 유지한다. 스킬별 표와 작성 규약은
[.claude/skills/README.md](../.claude/skills/README.md) 에 있다.

스킬 원본은 `.agents/skills/` 한 곳이다(Codex·Antigravity 가 읽는 경로). Claude Code 는 심볼릭 링크
`.claude/skills -> ../.agents/skills` 로 같은 파일을 읽는다. 링크를 만들 수 없는 환경의 사본 모드는
[OPTIONS.md](OPTIONS.md#하네스---harness) 를 본다.

## GitHub 마켓플레이스에서 설치

Claude Code와 Codex에서 같은 GitHub 마켓플레이스를 추가한다. 필요한 플러그인을 개별 설치한다.

| 설치 ID | 구성 |
|---|---|
| `skills@agents-scaffold` | 범용 개발·DB·기획·문서·보안 스킬 22개 |
| `review@agents-scaffold` | PR 리뷰·CI 실패 분석 스킬과 읽기 전용 GitHub MCP |
| `toolbox@agents-scaffold` | 메인테이너 작업 환경용 스킬 13개 |
| `context-guard@agents-scaffold` | 세션 컨텍스트 임계치 감지·핸드오프(`/dok3-handoff`) 유도 훅·규칙 |

```bash
claude plugin marketplace add LeeYudok/agents-scaffold
claude plugin install skills@agents-scaffold

codex plugin marketplace add LeeYudok/agents-scaffold
codex plugin add skills@agents-scaffold
```

Claude Code에서 범용 스킬 호출명은 `/skills:dok3-pg`처럼 바뀐다. 마켓플레이스를 갱신하면 `yd-skills → skills`, `yd-skills-personal → toolbox` 이름 이전 매핑을 받는다. 예전 이름이 설치 목록에 남아 있으면 새 이름으로 설치한 뒤 기존 플러그인을 끈다. 이름 이전을 지원하지 않는 클라이언트에서도 이 방법을 쓴다. [Claude Code 이름 이전](https://code.claude.com/docs/en/plugins/host-marketplace#rename-or-remove-a-plugin)

리뷰 플러그인은 GitHub 읽기 권한이 있는 `GITHUB_MCP_TOKEN`으로 연결한다. `AGENTS.md`, 스택 규칙, Git 커밋 검사는 스캐폴드 설치기가 배치한다. [리뷰 설치 안내](../plugins/review/README.md)

## Antigravity·OpenCode·Pi에서 플러그인 설치

공개 [agents-scaffold 저장소](https://github.com/LeeYudok/agents-scaffold)를 클론한 뒤 설치할 묶음의 경로를 선택한다. 아래 예시는 `skills`를 설치한다. `review`나 `toolbox`도 같은 방식으로 설치한다.

| 도구 | 프로젝트에서 쓰는 방법 |
|---|---|
| Antigravity | `plugins/skills` 폴더를 대상 저장소의 `.agents/plugins/skills`에 복사하고 작업공간을 다시 연다. 사용자 범위 설치는 `agy plugin install /path/to/agents-scaffold/plugins/skills`를 사용한다. |
| OpenCode 2.4 | 대상 저장소의 `opencode.json`에서 `plugins` 배열에 `"/path/to/agents-scaffold/plugins/skills"`를 추가하고 세션을 다시 연다. |
| Pi 1.8 | 신뢰할 수 있는 대상 저장소에서 `pi install --local --approve /path/to/agents-scaffold/plugins/skills`를 실행한다. Pi가 다음 세션에서 프로젝트 신뢰 여부를 물으면 승인한다. |

`review`는 세 도구 모두 GitHub의 읽기 전용 MCP를 사용한다. Antigravity에서는 플러그인을 켤 때 토큰을 입력하고, OpenCode와 Pi에서는 런타임 환경에 `GITHUB_MCP_TOKEN`을 제공한다. Pi 확장이 등록한 MCP는 세션의 `/mcp`에서 확인한다. [Antigravity 플러그인](https://antigravity.google/docs/cli/plugins/) · [OpenCode V2 플러그인 API](https://github.com/anomalyco/opencode/blob/v2.4.5/packages/plugin/src/promise/plugin.ts) · [Pi 패키지](https://docs.pi.dev/latest/packages)

Antigravity 1.5.25는 긴 스킬 본문을 24,000바이트까지 읽는다. 검증기에서 본문 길이 경고가 나오는 스킬은 전체 절차가 필요한 경우 패키지의 `SKILL.md`를 직접 읽는다.

## `skills` CLI 로 설치

[vercel-labs/skills](https://github.com/vercel-labs/skills) 가 이 레포의 스킬(`.claude/skills/` 와 플러그인
마켓플레이스)을 찾아, 고른 것만 지원하는 에이전트에 설치한다.

```bash
npx skills add LeeYudok/agents-scaffold                            # pick from the 23 general skills
npx skills add LeeYudok/agents-scaffold --skill dok3-cve-check -a claude-code
INSTALL_INTERNAL_SKILLS=1 npx skills add LeeYudok/agents-scaffold  # also the scaffold-only and personal ones
```

23개는 단독으로 도는 워크플로 스킬 6개와 `dok3-*` 17개다. `review`·`dok3-security-precheck` 는 스캐폴드 서브에이전트가
있어야 돌고 `example-skill` 은 템플릿이라, 이 셋은 CLI 에서 숨기고(`metadata.internal`) 설치 스크립트로만 받는다.
`.claude/skills/` 에 있는 것은 한국어 원본이다. 워크플로 스킬의 영어판은 `--lang en` 설치로 받는다.

## 폐쇄망·개발용: `install-skills.sh`

스킬 원본은 [LeeYudok/skills](https://github.com/LeeYudok/skills) 다. 이 리포의 `skills/` 는 `scripts/sync-skills.sh` 로 받아온 사본이라, 스킬 수정은 그 리포에서 한다(#183).

이 레포를 clone 해 `scripts/install-skills.sh` 를 실행한다. `~/.claude/skills`·`~/.agents/skills`·
`~/.gemini/config/skills` 에 심볼릭 링크를 만들고, `--personal`·`--copy`·`--project <dir>` 를 지원한다.
원본은 레포의 `skills/` 하나이고, 런타임마다 아래 경로로 같은 원본을 읽는다(#181, 2026-11-29 공식 문서 기준).

| 런타임 | 읽는 경로 |
|---|---|
| Claude Code | `~/.claude/skills/` |
| Codex | `~/.agents/skills/` |
| Antigravity (agy) | `~/.gemini/config/skills/` |
| Pi | `~/.agents/skills/` |
| OpenCode | `~/.agents/skills/`·`~/.claude/skills/` (호환 경로, 설정 불필요) |
| Hermes | `~/.hermes/config.yaml` 의 `skills.external_dirs` — 설치 스크립트가 `~/.agents/skills` 를 등록한다 |

링크 끝의 `SKILL.md` 는 실제 파일이다. Codex 는 심링크된 `SKILL.md` 파일을 건너뛰기 때문에, `.skills-dist/skills/<이름>`
은 원본 스킬 폴더를 통째로 가리키고 런타임별 에이전트 어댑터는 `.skills-dist/agents/<이름>/` 에 따로 만든다.

Antigravity 전역 설치 경로는 두 도구가 서로 다르다. `skills` 1.7.6 은 `~/.gemini/antigravity-cli/skills` 에 쓰고
`install-skills.sh` 는 `~/.gemini/config/skills` 를 쓴다
([vercel-labs/skills#1483](https://github.com/vercel-labs/skills/pull/1483) 이 들어가면 같아진다).

## 스킬 품질 검사

- **규격 한도**: `tests/test_skill_contracts.py` 가 `name`(폴더명과 같고 64자 이하), `description`(1024자 이하),
  `SKILL.md`(500줄 미만), `references/`(한 단계)를 CI 에서 검사한다(#130). 길어지면 상세 내용을 `references/` 로 옮긴다.
- **발동 평가**: 노출 스킬마다 `tests/triggers.json` 에 발동해야 하는 질문과 발동하면 안 되는 질문을 둔다(#131).
  형식은 `tests/test_skill_triggers.py` 가 CI 에서 검사한다. 실제 평가는 모델을 호출하므로 손으로 돌린다.

```bash
python3 scripts/dev/eval-skill-triggers.py --dry-run             # 케이스만 만든다(모델 호출 없음)
python3 scripts/dev/eval-skill-triggers.py --skill dok3-cve-check  # 한 스킬만
python3 scripts/dev/eval-skill-triggers.py -j 4 --max-cost-usd 15
```

실행기는 노출 스킬 전부를 임시 플러그인으로 묶어 `claude plugin eval`(Claude Code 2.1.269 이상)에 넘긴다.
2026-11-15 실측에서 한 건에 약 0.07달러가 들었다. 210건 가운데 187건을 돌려 169건이 맞았다(90%).
틀린 18건 가운데 17건은 발동하지 않은 경우였고, `search-first` 는 5건 중 1건만 발동했다.
description 을 고친 뒤에는 그 스킬만 `--skill` 로 다시 돌려 비교한다.
