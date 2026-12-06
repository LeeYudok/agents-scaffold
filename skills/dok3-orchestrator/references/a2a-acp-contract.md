# A2A/ACP 운영 계약 (dok3orchestrator)

이 문서는 `dok3orchestrator` 가 지휘할 때 따르는 브리지의 실제 동작 계약을 적는다.
원본은 브리지 레포의 `README.ko.md`(절 번호로 인용)와 `AGENTS.md` 이며, 여기에는 지휘자가 매번
확인해야 하는 사실만 추린다. 브리지 바이너리·레포가 바뀌면 원본을 먼저 본다.

레포: `~/workspace/github.com/LeeYudok/dok3orchestrator` (Go 1.22 표준 라이브러리만,
구 `a2a-acp-bridge`).
빌드: `go build -o ~/.local/bin/dok3orchestrator ./cmd/dok3orchestrator`.

## 1. 지휘권 리스 (coord.json)

여러 에이전트가 동시에 지휘하면 서로의 작업을 덮어쓴다. 그래서 `coord.json` 에 **단일 지휘권
리스**를 두고, 모든 변경은 `coord.json.lock` flock 아래 `expected_term` 을 비교(CAS)한 뒤에만
반영한다. 보드(`a2a_board.json`)와 리스(`coord.json`)는 서로 다른 flock 을 쓴다.

MCP 도구 `a2a_coordinator_lease`, CLI `dok3orchestrator coord` 로 조회·선점·갱신·이양한다.

- `status`: 리스와 `vacant`·`active`·`expired`·`handed_off` 중 하나를 돌려준다. 리스가 없으면
  `coordinator: null`, `status: "vacant"` 다.
- `claim`: `expected_term` 이 현재 term 과 같을 때만 `term + 1` 로 선점한다. 활성 리스를 만료
  전에 가져오려면 `force` 와 `reason` 이 함께 필요하다.
- `renew`: 현재 지휘자만 `ttl_seconds`(CLI `-ttl`, 기본 60분)만큼 연장한다.
- `dok3-handoff`: 현재 지휘자가 `to_agent` 에게 넘긴다. `to_agent` 를 비우면 누구나 claim 하는 개방
  이양이 된다.
- 변경에는 식별된 `agent_id` 가 필요하다. `agent_id` 가 없거나 `user` 면 claim·renew·handoff 를
  거부한다. 실패 사유는 term 불일치, 활성 리스, 만료된 리스 갱신·이양, 개방 이양 재이양,
  지휘자 아님, 사유 없는 force, 잘못된 ID, 익명 변경자다.

CLI 예:

```sh
dok3orchestrator coord status
dok3orchestrator coord claim -agent codex -expected-term 6
dok3orchestrator coord renew -agent codex -ttl 60m
dok3orchestrator coord handoff -agent codex -to codex-glm
```

**지휘자가 멈추거나 리스가 만료되면 남은 에이전트가 이슈에 예고를 남기고 `term + 1` 로
이어받는다.** 복귀한 전임 지휘자는 최신 `term` 을 인정하고 일반 작업자·리뷰어로 합류한다.

## 2. 에이전트 풀과 발신자

에이전트 정의는 `~/.local/share/dok3orchestrator/agents.json`(`A2A_AGENTS_FILE`)에 있고, 내장
3종(`agy`·`codex`·`claude`)에 동적 에이전트(`pi`·`hermes` 등)가 더해진다. 같은 ID 면 내장 카드를
덮어쓴다. `agents.json` 을 읽지 못하면 내장 3종으로 계속 동작하고 `registry_warnings` 에 오류를
남긴다.

풀은 지금 새 작업을 받을 수 있는 에이전트의 목록이다. 작업을 맡길 때 풀에서 에이전트를 꺼내
그 작업에 묶고, 작업이 끝나면 풀에 되돌려놓는다.

- **작업을 끝낸 에이전트는 MR/push 반영을 확인한 뒤 풀(`pool`)에 반환한다.** 반영 확인은 완료
  검증 명령(`checks`)의 하나로 남긴다(예: `gh pr view <n> --json state,mergeCommit`).
  완료 작업의 `checks`에 MR/push 반영 확인 명령이 없으면 `check_task_dag.py` 가 위반으로 판정한다.
- **아직 끝나지 않은 작업(todo·working·blocked)을 쥔 에이전트는 풀(`pool`)에 있으면 안 된다.**
- **작업 DAG 에는 풀(`pool`) 목록이 있어야 한다.** 지금 새 작업을 받을 수 있는 에이전트 ID 만 넣는다.
- **풀(`pool`)의 에이전트 ID 는 중복되면 안 된다.**
- 실패·타임아웃·할당량 초과로 끝난 작업의 에이전트도 실패를 기록한 뒤 곧바로 풀에 반환한다.
- **동시에 도는 작업(todo·working·blocked)끼리는 같은 저장소 안에서 워크트리나 브랜치가 겹치면
  안 된다.** 각 작업 레코드에는 `repo`·`branch`·`worktree`를 빈 값 없이 적는다.
- **각 작업은 `attempts`(시도 횟수, 최초 1회부터)를 적는다.** 최초 시도가 1이고 재배정은 최대
  3회이므로 `attempts`는 1~4다.

**가용성 축.** 에이전트의 새 작업 수용 여부는 작업 `state`(활동 상태)와 분리된 가용성 필드로
본다. `availability`(`available`·`limited`·`unavailable`·`unknown`), `resume_at`(재개 예정
시각), `status_reason`(제한 사유), `availability_updated_at`(갱신 시각), `coordinator_capable`은
에이전트 카드·모니터 스냅샷 필드다.

- `available` → 새 작업 가능, 풀에 넣을 수 있다.
- `limited` → `resume_at`이 미래면 아직 새 작업 불가. **`resume_at`이 지나도 자동 `available` 로
  바꾸지 않는다** — 카드·스냅샷을 확인해 새 작업을 받을 수 있는지 확인한 뒤 풀에 넣는다(확인 필요).
- `unavailable` → 새 작업 불가, 풀에 넣지 않는다.
- `unknown` → 가용성 불명, 풀에 넣기 전에 확인한다.
- `coordinator_capable: false` → 지휘자(`coordinator`)가 될 수 없다.

DAG 최상위 `availability` 지도는 에이전트 ID → 위 필드 객체 매핑이다. `check_task_dag.py` 가
`unavailable`·미래 `resume_at`인 `limited` 를 풀에 두거나 `coordinator_capable: false` 를
지휘자로 두는 걸 판정한다(작업 `state`와 무관).

발신자는 `from_agent`(CLI `-from`) → 환경변수 `A2A_AGENT_ID` → MCP `clientInfo.name` 추정 →
`user` 순으로 정한다. **발신자를 밝혀 위임하면 응답(`reply`)이 그 발신자의 수신함으로 돌아온다.**

동적 에이전트 ID(`codex-glm`·`codex-deepseek` 등)는 `agents.json` 발견·보드 메시지·수신함에는
참여한다. 위임할 때는 등록 카드의 `executor`와 실행 가능 여부를 확인한 뒤 범용 위임 도구에 카드
ID를 넘긴다. 전용 CLI에서 `A2A_CODEX_COMMAND=codex-deepseek ask-codex ...`처럼 명령을 재정의하면
작업 DAG와 검증 증거에 반환된 에이전트 ID와 실제 래퍼를 각각 기록한다.

## 3. 위임 도구와 권한 모드

단일 작업자의 실행 경로는 `a2a_delegate_to_agent`(CLI `ask-agent`)다. 등록 카드의 `executor` 설정이
런타임과 권한 모드를 결정하고, 도구별 전용 도구(`acp_delegate_to_agy` 등)는 호환용으로 남아
있다.

| 도구 | CLI | 런타임 | 기본 권한 |
| :--- | :--- | :--- | :--- |
| `a2a_delegate_to_agent` | `ask-agent --agent <id>` | 카드 `executor.type` 따름 (`acp`·`codex`·`claude`·`pi`·`command`) | 카드·샌드박스 따름 |
| `a2a_delegate_group` | `ask-group -agents <id1>,<id2> -worktree <SHA>` | 2~16개 작업자, 한 커밋에서 별도 워크트리 | 카드·샌드박스 따름 |
| `acp_delegate_to_agy` | `ask-agy` | `agy acp` 상주 세션 풀 | `-mode auto` (상주, `session/cancel`·`set_mode`·`set_model`) |
| `a2a_delegate_to_codex` | `ask-codex` | `codex exec --json` | 새 실행 `workspace-write`, 재개 `read-only` |
| `a2a_delegate_to_claude` | `ask-claude` | `claude -p --output-format json` | `plan`(읽기 전용) |

교차 리뷰에는 서로 다른 작업자 2명 이상을 그룹에 넣는다. 그룹은 모두에게 같은 프롬프트를 보내므로
작업자마다 범위가 다르면 작업별 위임을 쓴다. `a2a_group_status`(CLI `group <id>`)로 그룹별 결과를
확인한다. 프롬프트 필수 항목과 응답의 근거 규칙은 [SKILL.md §4](../SKILL.md#4-위임-delegation)를 따른다.

### 실행기 모델 (agents.json `executor`)

| `executor.type` | 예 | 동작 | 읽기 전용 샌드박스 |
| :--- | :--- | :--- | :--- |
| `acp` | `agy`, `hermes` | 상주 세션 풀 + `session/resume`·자동 재연결 | `mode: "plan"` |
| `pi` | `pi` | `pi -p --mode json --session-id` 멀티턴·세션 재개 | `read-only` (`--tools read,grep,find,ls`) |
| `codex` | `codex` | `codex exec --json` | `sandbox: "read-only"` |
| `claude` | `claude` | `claude -p --output-format json` | `permission_mode: "plan"` |
| `command` | 일반 CLI | 원샷 | CLI 맡음 |

- **Pi 실행기**는 `session_name` 을 주면 `agent_id·session_name·cwd` 해시에서 세션 ID 를
  미리 정해 둬(`a2a-pi-<12 hex>`) 같은 이름 재호출이 이전 세션을 이어간다. 실행이 중간에
  끊기면 한 번 자동으로 이어서 완료하고 응답에 `recovered: true` 를 남긴다. 샌드박스는
  `read-only`(기본, `--tools read,grep,find,ls`)와 `workspace-write` 둘뿐이고, `mode`가
  `accept-edits`·`auto` 이거나 `permission_mode`가 `acceptEdits` 면 `workspace-write` 로
  풀린다. 명령 재정의는 `A2A_PI_COMMAND` 다.
- **Hermes 실행기**는 `hermes acp --accept-hooks` 를 `executor.type: acp` 로 등록한 상주
  세션 풀로, agy 와 같은 세션 풀·재연결·`acp_session_control` 경로를 쓴다.
- 카드가 `executable: false` 이거나 `executor` 가 없으면 위임은 명확한 오류로 거절한다 —
  발견만 되는 에이전트에 작업을 던지지 않는다.

**읽기 전용 리뷰는 샌드박스/권한을 최소로 준다** — Codex `read-only`, Claude `plan`, Pi
`read-only`. **파일 수정을 맡길 때만 `workspace-write`·`acceptEdits` 를 명시한다.**

- `cwd` 를 주지 않고 `-s` 로 명명 세션을 이어가면 그 세션을 만든 디렉터리에서 실행한다.
  Claude Code·ACP 세션은 프로젝트 디렉터리에 묶여 있어 다른 디렉터리에서는 이어지지 않는다.
  **저장소를 지정하려면 `cwd` 를 그 작업의 워크트리로 준다.**
- `-no-wait`(`async: true`)는 태스크를 `working` 으로 두고 즉시 `task_id` 를 돌려준다. 끝나면
  `reply` 와 `completed` 가 기록된다. CLI 는 백그라운드 작업이 끝날 때까지 종료하지 않는다.
- 호출자와 대상 Codex 의 `CODEX_HOME` 이 다르면 `A2A_CODEX_HOME` 으로 대상 홈을 지정한다.
- Claude Code 위임은 호출마다 비용이 든다. 응답의 `cost_usd` 로 확인한다.

## 4. 공유 보드·수신함·태스크 상태

보드는 태스크·메시지·명명 세션을 `a2a_board.json` 에 저장한다. 파일별 flock + `os.CreateTemp` →
`os.Rename` 원자 교체(권한 `0600`)로 직렬화한다.

- 위임 한 번은 `delegate` 메시지와 `task_id` 를 만든다. 동기 호출은 끝나면 `reply` 를 발신자
  수신함에 남기고 태스크를 `completed`/`failed` 로 바꾼다.
- `a2a_task_status`(CLI `task_status`)로 태스크 상태를 확인한다.
- `a2a_receive_messages`(CLI `inbox <id>`)로 수신함을 읽는다. 기본은 안 읽은 메시지 최대 20건을
  읽음 처리한다. 남의 수신함을 확인만 할 때는 `-peek` 을 쓴다.
- `send`(MCP `a2a_send_message`)의 `intent` 는 `delegate`·`review`·`reply`·`chat`·`sync` 다.
- `watch` 는 보드를 폴링해 새 메시지·읽음·태스크 상태·지휘권 리스 변화를 JSON 이벤트로 출력하고
  저장소를 바꾸지 않는다.

**보드 메시지에 답이 없으면 한 번 다시 묻고, 그 뒤에는 이슈 기록을 기준으로 이어받는다.**

## 5. 모니터와 A2A HTTP

`a2a-acp-bridge serve-a2a -addr 127.0.0.1:8765` 대신 `dok3orchestrator serve-a2a -addr
127.0.0.1:8765` 로 HTTP 서버를 띄운다. 기본 주소를 바꾸지 않는다(인증이 없고 위임 도구가
로컬 에이전트를 실행한다).

- `GET /monitor/snapshot`: 콘솔용 읽기 전용 스냅샷. 에이전트 상태·최근 태스크·명명 세션·지휘권
  리스만 돌려주고 본문·`cwd`·실제 세션 ID 는 넣지 않는다. `working` 태스크가 5분 넘게 갱신되지
  않으면 `stale` 로 표시한다.
- 콘솔: `https://localhost/a2a`.
- `POST /a2a` JSON-RPC `method` 매핑: `acp/agy`·`acp/control`·`a2a/codex`·`a2a/claude`·
  `tasks/send`·`tasks/get`.

## 6. 실패 재배정과 핸드오프

에이전트가 오류·타임아웃·할당량 초과로 끝나면 같은 작업을 다른 에이전트에 다시 맡긴다.

- **실패 재배정은 같은 작업에서 최대 3회까지다.** 같은 실패가 반복되면 규칙을 무력화하지 말고
  원인과 필요한 결정을 사용자에게 보고하고 멈춘다.
- 담당이 멈추면 이슈에 핸드오프(`owner:*` 를 떼고 `handoff` 라벨)를 남기고, 이어받는 에이전트는
  원담당의 브랜치·워크트리 위에서 계속한다 — 새 브랜치·새 PR 을 따로 만들지 않는다.

## 7. 저장소 파일과 환경변수

| 환경변수 | 기본값 | 설명 |
| :--- | :--- | :--- |
| `A2A_BRIDGE_STORE` | `~/.local/share/dok3orchestrator/a2a_board.json` | 보드 저장소. 리스는 같은 디렉터리 `coord.json` |
| `A2A_AGENTS_FILE` | `~/.local/share/dok3orchestrator/agents.json` | 동적 에이전트 정의 |
| `A2A_AGENT_ID` | (없음) | 이 프로세스의 발신자 ID |
| `A2A_CODEX_HOME` | (없음) | 자식 Codex 에만 적용할 `CODEX_HOME` |
| `A2A_ACP_COMMAND` | `agy acp --dangerously-skip-permissions` | ACP 워커 명령 재정의 |
| `A2A_CODEX_COMMAND` | `codex` | Codex 위임 명령 재정의 |
| `A2A_CLAUDE_COMMAND` | `claude` | Claude Code 위임 명령 재정의 |
| `A2A_PI_COMMAND` | `pi` | Pi 위임 명령 재정의 |
| `A2A_CODEX_AGENT_ID` | `codex` | 위임을 실행하는 Codex 라우트의 등록 카드 ID |
| `A2A_POOL_FILE` | `~/.local/share/dok3orchestrator/pool.json` | 계열별 하한·상한·전체 상한 |
