# context-guard

장기 세션이 컨텍스트 한계(기본 1M 토큰)에 가까워지기 전에 `transcript` 크기 기반으로 임계치를 감지하고, `/dok3-handoff`로 재개 상태를 남긴 뒤 `/compact` 또는 새 세션(`/new`·`/clear`)으로 전환하도록 유도하는 독립 플러그인이다.

## 3층 역할 분리

1. **훅 (`scripts/context-guard.ts`)**: `transcriptPath` / `transcript_path` 바이트 크기로 추정 토큰을 계산해 1차 주의(40%)·2차 강력 권고(75%) 버킷마다 **세션당 1회만** 경고를 주입한다.
2. **규칙 (`rules/AGENTS.md`)**: 경고를 받았을 때 작업 경계에서 멈추고 `dok3-handoff` 작성 후 세션 전환을 제안하는 최소 원칙을 둔다.
3. **스킬 (`dok3-handoff`)**: 기존 핸드오프 스킬을 그대로 사용해 재개 상태(이슈 URL 또는 `HANDOFF.md`+`HANDOFF.yaml`)를 남기고 이어받는다.

## `compact-remind.sh`와의 역할 구분

| 구성 요소 | 이벤트 | 시점 | 역할 |
|---|---|---|---|
| `plugins/context-guard` | AGY `PreInvocation` / Claude `UserPromptSubmit` | 컴팩트 전(임계치 도달) | 40%·75% 버킷당 1회 경고 주입 및 핸드오프 유도 |
| `plugins/context-guard` | Claude `PreCompact` | 컴팩트 직전 | 디바운싱 상태 초기화 및 스냅샷 안내 |
| `.agents/src/hooks.json` (`compact-remind.sh`) | `SessionStart(compact)` | 컴팩트 직후 | 압축 요약 누락 점검 및 `.claude/memory/` 기록 유도 |

## 설치 및 on/off

전제: `bun` 런타임이 `PATH`에 있어야 한다.

### Antigravity (AGY)

```bash
# 전역 설치
agy plugin install /path/to/agents-scaffold/plugins/context-guard

# on / off
agy plugin disable context-guard
agy plugin enable context-guard
```

프로젝트 단위로만 쓰려면 `plugins/context-guard` 폴더를 대상 저장소의 `.agents/plugins/context-guard`에 복사하고 작업공간을 다시 연다.

### Claude Code

```bash
# 마켓플레이스 추가 후 전역 설치
claude plugin marketplace add LeeYudok/agents-scaffold
claude plugin install context-guard@agents-scaffold

# on / off
claude plugin disable context-guard@agents-scaffold
claude plugin enable context-guard@agents-scaffold
```

## 환경 변수

| 변수 | 기본값 | 설명 |
|---|---|---|
| `CONTEXT_GUARD_MAX_TOKENS` | `1000000` | 기준 컨텍스트 윈도우 크기(토큰) |
| `CONTEXT_GUARD_BYTES_PER_TOKEN` | `4` | `transcript` 바이트당 추정 토큰 비율 |
| `CONTEXT_GUARD_WARN_PCT` | `40` | 1차 주의 임계치(%) |
| `CONTEXT_GUARD_CRITICAL_PCT` | `75` | 2차 강력 권고 임계치(%) |
| `CONTEXT_GUARD_STATE_FILE` | AGY: `<artifactDirectoryPath>/scratch/.hook_state.json`<br>Claude: `$XDG_STATE_HOME/context-guard/hook_state.json` | 디바운싱 상태 파일 경로 오버라이드 |
