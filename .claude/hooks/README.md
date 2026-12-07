# hooks/ — 자동 실행 규칙 (훅 스크립트)

이벤트(도구 호출 전/후 등)에 harness가 자동 실행. "항상/매번 X" 자동화는 여기 둬야 강제된다.
이벤트와 스크립트의 연결은 런타임 중립 원본 `.agents/src/hooks.json` 에 쓴다(#201). `settings.json` 의 `hooks` 블록은
그 원본에서 생성되므로 직접 고치지 않는다 — 원본을 고친 뒤 `--update` 하거나 아래 `sync-claude` 를 실행한다.

**종료코드 규약**: `exit 2` = 동작 차단(block), `exit 0` = 허용.

동봉: `pre-commit.sh` — 커밋 전 검증 골격. 스택 프리셋(springboot)이 빌드 검증을 append.
스크립트는 실행권한(`chmod +x`) 필요.

- `pre-commit.sh` 훅에는 `"onFailure": "block"`(Claude Code v2.1.295+)이 걸려 있다 — 스크립트 경로 오류·크래시 때
  커밋을 통과시키지 않고 막는다. 그래도 하네스 훅은 조기 피드백이고, 강제선은 `.git/hooks` + CI 다 (#72).
- `compact-remind.sh` (SessionStart, matcher `compact`) — 컨텍스트 압축 직후 재진입 사실 정리·메모리 기록을 유도한다.
  stdout 이 모델 컨텍스트에 들어간다. `PreCompact` 는 prompt 타입 훅을 지원하지 않아 예전 PreCompact prompt 훅은
  실행된 적이 없다 (#72).

## instinct-lite (세션 관찰 → 습관 추출)

ECC continuous-learning-v2 의 경량판. 백그라운드 관찰자 없이 훅 2개로 구성:

- `observe-lite.sh` (PostToolUse, Bash|Edit|Write) — 툴 호출을 `.claude/memory/observations/<session>.jsonl`
  에 압축 기록(시크릿 마스킹, 세션당 2MB 상한, 7일 자동 정리, 비커밋).
- `stop-memory-remind.sh` (Stop) — 세션당 1회 메모리 저장 리마인드. 관찰 로그가 20줄 이상이면
  반복 패턴(에러 반복 해결·사용자 교정·반복 워크플로)을 `instinct_*.md` 메모리로 추출하도록 유도.

instinct 포맷은 [../memory/README.md](../memory/README.md) 참고.

## 하네스 훅 어댑터 (#65 #201)

`hook-adapter.py` 가 `.agents/src/hooks.json` 에서 Claude `settings.json` 의 `hooks`·Codex `.codex/hooks.json`·agy `.agents/hooks.json` 을
생성하고(`--harness codex|agy|all`), 실행 때 하네스 입력을 Claude 형식으로 바꿔 이 디렉터리의 스크립트를 그대로 부른다.
원본 형식(`event`·`tools`·`when`·`run` 등)은 `hook-adapter.py` 머리 주석에 있다.

- 생성: `python3 .claude/hooks/hook-adapter.py emit <claude|codex|agy> .agents/src/hooks.json`,
  Claude 반영은 `python3 .claude/hooks/hook-adapter.py sync-claude .agents/src/hooks.json .claude/settings.json`.
- `--update` 는 `settings.json` 의 `hooks` 가 원본과 다르면 백업한 뒤 다시 쓴다. 원본이 없는 옛 설치는 `settings.json` 의 훅을
  원본으로 옮긴다(`import`).

- 옮기는 것: `PostToolUse`(Bash·Edit·Write → Codex `Bash`·`apply_patch`, agy `run_command`·`write_to_file` 등), `Stop`.
  Codex 는 `SessionStart`·`UserPromptSubmit` 도 옮긴다.
- 옮기지 않는 것: `PreToolUse`(커밋 게이트는 `.git/hooks`), prompt 타입 훅, matcher 가 걸린 비-툴 이벤트(`SessionStart` `compact` 등, #72).
- `python3` 가 필요하다. 프로젝트 경로는 `CLAUDE_PROJECT_DIR` 로 채워 준다.
- Codex 는 프로젝트 신뢰 + 훅 정의 신뢰(`/hooks`) 뒤에만 실행한다. agy 는 신뢰 확인 없이 실행한다.
