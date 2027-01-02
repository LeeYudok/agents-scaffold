# 평가 기준 (Evaluation Rubric)

[English](EVALUATION.en.md) | 한국어

`agents-scaffold` 저장소의 품질과 외부 채택 준비도를 측정하는 공식 100점 루브릭입니다.
기계로 검증할 수 있는 모든 항목은 [scripts/go/](../scripts/go/) (Go) 및 [scripts/bun/](../scripts/bun/) (Bun/TypeScript) 채점기로 오프라인 채점합니다.

## 실행 방법

```bash
# Go 채점기 (stdlib 전용)
go run -C scripts/go .
go run -C scripts/go . --json
go run -C scripts/go . --min-score 85

# Bun 채점기 (외부 패키지 0)
bun ./scripts/bun
bun ./scripts/bun --json
bun ./scripts/bun --min-score 85
```

- `--min-score N`을 넘기면 총점이 `N` 미만일 때 exit `1`로 실패합니다.
- 외부 네트워크나 비밀 값이 필요 없습니다. 두 구현은 동일한 점수·JSON 스키마를 반환하며 `tests/score-repo.test.ts`에서 동치성을 검증합니다.

## 등급 구간

| 점수 | 등급 | 의미 |
| :---: | :---: | :--- |
| 90–100 | **A** | Production-Ready — 외부 팀 도입과 릴리스 기준을 충족 |
| 80–89 | **B** | Strong — 핵심 가드레일·테스트는 탄탄하며 일부 정합성/릴리스 항목 보완 필요 |
| 70–79 | **C** | Functional — 동작은 하지만 자동 검증이나 문서 정합성 공백 존재 |
| < 70 | **D** | Needs Work — 외부 배포 전 주요 결함 해결 필요 |

## 세부 배점 (총 100점)

### 1. 아키텍처·강제선 (20점)

| 항목 | 배점 | 확인 기준 |
| :--- | :---: | :--- |
| OOB git pre-commit 게이트 | 6 | `.claude/hooks/pre-commit.sh` 존재 및 `.env` 차단 포함 |
| 중립 원본 → 하네스 어댑터 | 5 | `.agents/src/` 원본과 `harnesses/` 어댑터(`claude`, `codex`, `agy`, `pi`, `omp`) 구조 |
| 멱등·비파괴 수명주기 | 5 | `bin/agents-scaffold.sh`에 `--dry-run`, `--update`, `--uninstall`, `.scaffold.json` 지원 |
| 폐쇄망·Windows 대응 | 4 | `bin/agents-scaffold.cmd`, `scripts/make-offline-bundle.sh`, `docs/OFFLINE_INSTALL*.md` 구비 |

### 2. 테스트·CI·자동 검증 (20점)

| 항목 | 배점 | 확인 기준 |
| :--- | :---: | :--- |
| 핵심 테스트 스위트 | 6 | `tests/*.bats`, `tests/test_*.py`, `tests/*.test.ts`, `tests/smoke-install.sh` 구비 |
| 크로스 플랫폼 CI | 5 | `.github/workflows/test.yml`에 Linux, macOS bash 3.2, Windows 잡 존재 |
| 정적 분석 CI | 5 | `.github/workflows/test.yml`에 `shellcheck`, `ruff`, `actionlint` 포함 |
| 자동 드리프트 게이트 | 4 | `check-doc-numbers.py`, `check-related-repos.py`, `knowledge_graph.py --check`, `build-plugins.ts --check` 통과 |

### 3. 실측 기반 신뢰도 (15점)

| 항목 | 배점 | 확인 기준 |
| :--- | :---: | :--- |
| 매트릭스 정합성 | 5 | `python3 scripts/dev/check-harness-matrix.py --no-expiry` 통과 |
| 하네스 커버리지 | 6 | `harnesses/addons.ts`의 CLI 지원 하네스 중 `docs/harness-matrix.json` 등재 비율 |
| `full` 등급 만료 정책 | 4 | `full_max_age_days` 설정 + `.github/workflows/harness-matrix.yml` + 현재 만료 없음 |

### 4. 문서화·정합성·온보딩 (20점)

| 항목 | 배점 | 확인 기준 |
| :--- | :---: | :--- |
| 다국어 README·운영 문서 | 6 | `README.{md,ko.md,zh.md,ja.md}`, `OPTIONS`, `INTERNALS`, `TROUBLESHOOTING`, `SKILLS`, `OFFLINE_INSTALL`, `PRESET_SPEC` 구비 |
| 문서 수치·링크 무결성 | 6 | `check-doc-numbers.py`, `knowledge_graph.py --check`, `check-related-repos.py` 통과 |
| 메타데이터·드리프트 위생 | 4 | `AGENTS.yaml`에 `harnesses` 포함, `docs/INTERNALS*.md`·`docs/index.html`에 구 `yd-*` 표기 없음, `CONTRIBUTING.md`에 옛 `.claude/skills/dok3-writer-kr` 경로 없음 |
| 외부·LLM 발견성 | 4 | `docs/llms.txt`, `docs/index.html` 존재 및 모든 지원 하네스 언급 |

### 5. 보안·안전성·거버넌스 (15점)

| 항목 | 배점 | 확인 기준 |
| :--- | :---: | :--- |
| 오픈소스 거버넌스 | 4 | `LICENSE`, `SECURITY.md`, `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md` 구비 |
| 핀·무결성 검증 설치 | 4 | `bin/agents-scaffold.sh`와 `SECURITY.md`에 `AGENTS_SCAFFOLD_REF`, `AGENTS_SCAFFOLD_SHA256` 지원 |
| CI 보안 위생 | 4 | `.github/workflows/test.yml`에 `persist-credentials: false` 및 `permissions: contents: read` |
| 에이전트 안전 기본값 | 3 | `.claude/settings.json`에 `deny` 규칙 존재 및 `pre-commit.sh` 시크릿 차단 |

### 6. 릴리스·운영 성숙도 (10점)

| 항목 | 배점 | 확인 기준 |
| :--- | :---: | :--- |
| 이슈·PR 템플릿 | 3 | `.github/ISSUE_TEMPLATE/` 및 `.github/PULL_REQUEST_TEMPLATE.md` 구비 |
| CHANGELOG·릴리스 워크플로 | 3 | `CHANGELOG.md` 및 `.github/workflows/release.yml` 구비 |
| 정식 릴리스 태그 | 4 | `SCAFFOLD_VERSION`과 일치하는 `v<버전>` git 태그 존재 시 4점, 미발행 시 1점 |

## 원칙

- 감점을 피하기 위해 기준을 완화하지 않습니다.
- 실측하지 않은 하네스 항목은 `pass`로 적지 않습니다.
- 점수 산출기는 외부 크롤러 지표(스타 수, 포크 수)가 아니라 저장소 내부의 검증 가능한 사실만 평가합니다.
