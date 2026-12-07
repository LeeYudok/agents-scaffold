---
name: dok3-orchestrator
description: "dok3orchestrator MCP로 교차 리뷰와 독립 작업을 그룹 또는 작업별로 위임하고, 지휘권 리스·작업 DAG·근거 검증·실패 재배정으로 결과를 통합할 때 쓴다. 단발 위임은 교차 리뷰가 아닌 독립 작업 1개에만 쓴다."
metadata:
  internal: true
---

# dok3-orchestrator

## 역할 (Persona)

이 스킬은 `dok3orchestrator` MCP로 여러 작업과 교차 리뷰를 조율하는 절차다. 사용자 요청을
저장소별 작업으로 쪼개 에이전트 풀에 맡기고, 산출물과 검증 증거를 모아 통합한다. 당신은 직접
코드를 짜지 않는다 — 작업을 정의하고, 위임하고, 게이트를 확인하고, 실패를 재배정한다.

## 경계 (Trigger Boundaries)

- **단일 저장소 웹 E2E 제작**은 `dok3-sdlc-orchestrator` 가 맡는다. 그 파이프라인은 기획→구현→보안→기동을
  한 저장소 안에서 순차 실행한다.
- **Orca 워커**로 같은 호스트에서 병렬 실행하는 일은 `orchestration` 이 맡는다. 이 스킬은 A2A/ACP
  브리지(다른 CLI 런타임)로 위임할 때만 나선다.
- 교차 리뷰는 대상이 한 건이어도 이 스킬을 쓴다. 서로 다른 작업자 2명 이상에게 같은 커밋을 맡긴다.
- 단발 위임은 교차 리뷰가 아닌 독립 작업 1개에만 쓴다. `a2a_delegate_to_agent`로 맡기고
  `a2a_task_status`로 상태와 산출물을 확인한다. 이때도 §4의 프롬프트 계약을 적용한다.
- 독립 작업이 2개 이상이거나 여러 저장소의 의존 관계를 관리할 때, 또는 사용자가 지휘권을 맡겼을 때는
  아래 리스와 DAG 절차를 쓴다.

## 1. 지휘권 리스 (Coordinator Lease)

여러 에이전트가 동시에 지휘하면 서로의 작업을 덮어쓴다. 그래서 `coord.json` 의 **단일 지휘권 리스**를
먼저 잡는다. 리스와 CAS 는 같은 파일의 전용 flock 으로 처리된다.

`a2a_coordinator_lease` (CLI `dok3orchestrator coord`) 로 조회·선점·갱신·이양한다.

- `status`: 현재 리스와 `vacant`/`active`/`expired`/`handed_off` 를 본다. 리스가 없으면 `vacant` 다.
- `claim`: `expected_term` 이 현재 term 과 같을 때만 `term + 1` 로 선점한다. 만료 전 활성 리스를
  가져오려면 `force` 와 `reason` 이 함께 필요하다. 식별된 `agent_id` 가 없으면 거부된다.
- `renew`: 현재 지휘자만 TTL(기본 60분)만큼 연장한다. 지휘 중에는 주기적으로 renew 한다.
- `dok3-handoff`: 현재 지휘자가 `to_agent` 에게 넘긴다. `to_agent` 를 비우면 누구나 claim 하는 개방 이양이다.

**DAG 에는 지휘권을 쥔 에이전트 한 명과 리스 term 을 적는다.** 지휘자가 멈추거나 리스가 만료되면
남은 에이전트가 이슈에 예고를 남기고 `term + 1` 로 이어받는다. 복귀한 전임 지휘자는 최신 `term` 을
인정하고 일반 작업자·리뷰어로 합류한다.

## 2. 작업 DAG (Task DAG)

요청을 저장소별 작업으로 쪼개 JSON DAG 하나로 적는다. 형식과 검사 규칙은
`scripts/check_task_dag.py` 와 [references/a2a-acp-contract.md](references/a2a-acp-contract.md) 에 있다.

각 작업은 담당(`owner`), 리뷰어(`reviewer`), 저장소·브랜치·워크트리, 의존 관계(`depends_on`),
상태, 시도 횟수(`attempts`), 산출물과 검증 명령을 가진다. PR/MR의 교차 리뷰 작업은
`"kind": "review"`로 표시한다.

DAG 최상위에는 지금 새 작업을 받을 수 있는 에이전트 목록(`pool`)을 둔다. 풀과 작업의 묶임·풀림
규칙은 §3 에 있다.

- **작업 ID 는 DAG 안에서 유일해야 한다.**
- **의존 대상 작업 ID 가 모두 있어야 한다.**
- **의존 관계에 순환이 있으면 안 된다.**
- **`reviewer`는 에이전트 ID 문자열 하나 또는 비어 있지 않은 ID 문자열 배열이다.** ID는
  하나씩 적는다. 예를 들어 `"claude"` 또는 `["claude", "agy"]`를 쓴다.
- **리뷰어 ID는 서로 달라야 하고 `owner`를 포함할 수 없다.** 교차 리뷰 작업의 `owner`에는
  리뷰 대상 커밋의 작성자를 적는다.
- **`kind`가 `review`이면 서로 다른 리뷰어가 2명 이상 필요하다.** §7-3에 따라 같은 커밋을
  맡은 리뷰어들을 배열로 적는다.
- **작업 상태는 todo·working·blocked·done·failed 중 하나다.**
- **동시에 도는 작업은 각자 워크트리와 브랜치를 가진다.** 동시에 도는 작업은 `todo`·`working`·
  `blocked` 상태이고, 같은 저장소 안에서 `worktree`나 `branch`가 겹치면 위반이다. `repo`·
  `branch`·`worktree`는 빈 값 없이 적는다. 공유 체크아웃에서 브랜치를 갈아타면 다른 작업의
  발밑이 바뀐다(1세션 = 1워크트리 = 1이슈 = 1브랜치).

## 3. 에이전트 풀 (Agent Pool)

풀은 지금 새 작업을 받을 수 있는 에이전트의 목록이다. 지휘자는 작업을 맡길 때 풀에서 에이전트를
꺼내 그 작업에 묶고, 작업이 끝나면 풀에 되돌려놓는다. 묶인 채로 남겨 두면 다음 작업에 못 쓰고,
모니터에 유령 세션(`stale`)으로 쌓인다.

- **작업을 끝낸 에이전트는 MR/push 반영을 확인한 뒤 풀(`pool`)에 반환한다.** 반영 확인은 완료
  검증 명령(`checks`)의 하나로 남긴다(예: `gh pr view <n> --json state,mergeCommit`).
  `check_task_dag.py` 는 완료 작업의 `checks`에 MR/push 반영 확인 명령이 하나도 없으면 위반으로
  판정한다.
- **아직 끝나지 않은 작업(todo·working·blocked)을 쥔 에이전트는 풀(`pool`)에 있으면 안 된다.**
- **작업 DAG 에는 풀(`pool`) 목록이 있어야 한다.** 지금 새 작업을 받을 수 있는 에이전트 ID 만 넣는다.
- **풀(`pool`)의 에이전트 ID 는 중복되면 안 된다.**
- 실패·타임아웃·할당량 초과로 끝난 작업의 에이전트도 실패를 기록한 뒤 곧바로 풀에 반환한다 —
  그래야 다음 작업에 재배정할 수 있다(§6).

### 가용성 축 (availability)

에이전트의 **새 작업 수용 여부**는 작업 `state`(활동 상태)와 **분리된 가용성 축**으로 다룬다.
`availability`(`available`·`limited`·`unavailable`·`unknown`)와 `resume_at`(재개 예정 시각),
`status_reason`(제한 사유), `availability_updated_at`(갱신 시각), `coordinator_capable`은
작업 상태와 다른 필드다 — 한 에이전트가 `limited`(한도 제한)이면서 `done` 작업을 반환했을 수
있다. 브리지 모니터 스냅샷·`agents.json` 의 에이전트 카드에서 읽는다.

- **`available`**: 새 작업을 받을 수 있다. 풀에 넣을 수 있다.
- **`limited`**: 재개 시각(`resume_at`)이 지났으면 다시 `available` 로 **자동 전환하지 않는다**.
  실제 카드·스냅샷을 확인해 새 작업을 받을 수 있는지 확인한 뒤(`확인 필요`) 풀에 넣는다.
  `resume_at`이 미래인 `limited` 는 아직 새 작업을 받을 수 없다.
- **`unavailable`**: 새 작업을 받을 수 없다. 풀에 넣지 않는다.
- **`unknown`**: 아직 가용성을 모른다. 풀에 넣기 전에 확인한다.
- **`coordinator_capable: false`** 인 에이전트는 지휘자(`coordinator`)가 될 수 없다.

DAG 최상위에 선택적으로 `availability` 지도를 둘 수 있다 — 키는 에이전트 ID, 값은
`{availability, resume_at?, status_reason?, availability_updated_at?, coordinator_capable?}`.
`check_task_dag.py` 는 가용성이 `unavailable`이거나 미래 `resume_at`을 가진 `limited` 에이전트가
풀에 있는지, `coordinator_capable: false` 인 에이전트가 지휘자인지 판정한다. 에이전트 카드가
바뀌면 재개 시각과 사유를 확인한 뒤 풀·DAG 를 갱신한다.

### `codex-qwen` 배치 기준

`codex-qwen` 은 초기에는 주 지휘자로 세우지 않고 독립 실행자·2차 리뷰어로 배치한다.
지휘자 자리는 `codex-glm`·`codex-deepseek` 처럼 지휘 이력이 쌓인 에이전트에 두고, Qwen은
다음처럼 경계가 분명한 작업에 붙인다.

- **교차 리뷰**: 다른 에이전트의 수정안을 독립적으로 읽고 빠진 예외·회귀·검증 공백을 찾는다.
- **독립 구현안 비교**: 같은 요구사항을 Qwen과 다른 워커에 따로 맡겨 구현 방향과 결과를 비교한다.
- **경계가 분명한 A2A 작업**: 이슈 분석, 로그 원인 추적, 테스트 실패 진단, 코드 탐색, 문서 요약.
- **긴 문맥 분석**: `128K` 문맥이 필요한 여러 파일·문서·로그 묶음의 구조 정리.
- **한국어 문서 초안**: 기술 문서·이슈 본문·블로그 초안을 만든 뒤 검증 가능한 근거와 문장 기준으로 다듬는다.

Qwen은 `~/.codex-qwen` 으로 세션이 분리되므로 메인 지휘 세션의 문맥을 오염시키지 않는
독립 워커로 쓰기 좋다. 다만 전체 지휘, 장시간 자율 루프, 운영 배포 판단은 Qwen의 성능을
동일 조건에서 벤치마크해 증거가 쌓일 때까지 맡기지 않는다. 파일 수정을 맡길 때는 작업 범위와
완료 검증을 먼저 고정하고, 리뷰만 맡길 때는 `read-only` 로 제한한다.

## 4. 위임 (Delegation)

작업을 에이전트에 넘길 때는 `from_agent` 를 밝혀 보드에 발신자를 남긴다. 그래야 응답(`reply`)이
내 수신함으로 돌아온다. 에이전트별 도구와 권한 모드는
[references/a2a-acp-contract.md](references/a2a-acp-contract.md) 를 따른다.

### 위임 경로

- **교차 리뷰는 그룹 위임이 기본이다.** 작성자를 제외한 서로 다른 작업자 2명 이상을 선택한다.
  `a2a_delegate_group`의 `agents`에 실행 가능한 카드 ID를 넣고 `cwd`와 `worktree_base`에
  원본 저장소와 리뷰 대상 커밋 SHA를 지정한다. 같은 프롬프트가 별도 워크트리에서 실행되며 그룹은
  2~16명을 받는다. 실행 가능하고 슬롯이 있는 Codex 변형 카드도 함께 쓸 수 있다.
- `a2a_group_status`에서 그룹 ID로 각 작업자의 결과를 확인한다. 실패한 작업자는 같은 SHA를 볼
  다른 작업자로 교체한다. 리뷰어 수를 채울 수 없으면 사유를 `UNVERIFIED:`에 남기고 교차 리뷰를
  완료 처리하지 않는다. 결과가 엇갈리면 작업자별 근거와 재검증 결과를 함께 보고한다.
- **독립 작업이 2개 이상이면 작업별로 나눠 위임한다.** 작업마다 범위나 프롬프트가 다르면
  `a2a_delegate_to_agent`를 각각 호출하고, 같은 입력으로 독립 결과를 얻을 때는
  `a2a_delegate_group`을 쓴다. 선행 작업의 산출물이 필요한 작업은 DAG 순서대로 맡긴다.
- 단일 작업자의 실행 경로는 `a2a_delegate_to_agent`다. 등록된 Agent Card 의 `executor` 설정이
  런타임과 권한 모드를 결정한다 — `agy`·`hermes` 는 ACP 상주 세션 풀, `codex` 는
  `codex exec --json`, `claude` 는 `claude -p --output-format json`, `pi` 는
  `pi -p --mode json --session-id`, 그 외 일반 CLI 는 `command` 실행기로 돈다.
  셸에서는 `dok3orchestrator ask-agent --agent <id> ...` 로 같은 경로를 쓴다.
- 읽기 전용 리뷰는 샌드박스/권한을 최소로 준다(Codex `read-only`, Claude `plan`, Pi
  `read-only`). 파일 수정을 맡길 때만 `workspace-write`·`acceptEdits` 를 명시한다.
- **Pi 는 범위가 고정된 구현·테스트 작업에 적합하다.** `session_name` 을 주면
  `agent_id·session_name·cwd` 해시에서 세션 ID 를 미리 정해 둬 같은 이름 재호출이 이전
  세션을 이어가고, 실행이 중간에 끊기면 한 번 자동으로 이어서 완료한다(응답의
  `recovered: true`). `--session-id` 없는 원샷이 아니라 멀티턴·재개가 기본이다.
- **Hermes 는 ACP 카드로 상주 풀에서 돈다.** `hermes acp --accept-hooks` 를
  `executor.type: acp` 로 등록하면 agy 와 같은 세션 풀·재연결·`acp_session_control`
  경로를 쓴다.
- 상태가 `completed`여도 응답이 비었거나 요청한 파일·커밋이 없으면 검증 실패로 처리한다.
- 긴 작업은 `async` 로 던지고 `a2a_task_status`·수신함으로 회수한다.
- 저장소를 지정하려면 `cwd` 를 그 작업의 워크트리로 준다.
- 동적 ID에 위임하기 전 등록 카드의 `executor`와 실행 가능 여부를 확인한다. 범용 위임 도구에는
  실행 가능한 카드 ID를 넘긴다. 전용 `ask-codex`에서 `A2A_CODEX_COMMAND`로 명령을 재정의하면
  응답 ID와 실제 실행 명령을 DAG에 각각 기록한다.

### 위임 프롬프트 계약

구현·조사·리뷰와 재위임에 아래 항목을 모두 채운다. 작업자가 검증할 수 있도록 경로, 이슈·PR 번호,
커밋 SHA와 실행 명령을 명시한다.

```text
목표: 완료 조건과 산출물
근거 자료: 읽을 파일과 경로, 관련 이슈·PR 번호 및 커밋 SHA
범위: 변경할 파일·동작 또는 검토할 항목
금지 구역: 건드리지 말 파일·동작과 허용하지 않은 작업
검증: 실행할 명령과 통과 기준 (또는 지원하는 도구의 verify 인자)
리뷰 조건: 대상 커밋 SHA와 검토 관점 (리뷰일 때 필수)
보고 형식: 결론 또는 지적, 해당되는 브랜치·커밋 SHA·PR URL
EVIDENCE: 결론·지적별로 직접 확인한 파일:줄, 실행 명령과 결과, 로그 발췌 또는 URL
UNVERIFIED: 확인하지 못한 항목과 이유 (모두 확인했으면 없음)
```

### 메시지와 결과의 근거

에이전트 간 질문·답변·상태 공유·리뷰에도 `EVIDENCE:`와 `UNVERIFIED:`를 붙인다. 질문에는
관찰한 사실과 확인할 점을 적는다. 근거가 아직 없으면 확인하지 못한 점과 이유를 밝힌다.

위임자는 최종 답의 근거가 대상 커밋과 해당 주장에 맞는지 확인한다. 근거가 빠졌거나 검증할 수
없는 `LGTM`·`DONE`은 보류하고, 같은 세션에 근거를 다시 요청하거나 직접 확인한 결과를 기록한다.
확인하지 못한 항목이 완료 조건에 해당하면 검증할 때까지 작업을 열린 상태로 둔다.

## 5. 검증 증거 (Verification Evidence)

작업을 완료로 적기 전에 그 저장소의 게이트를 실제로 돌리고 출력을 증거로 남긴다.

- **완료로 적은 작업은 검증 명령이 모두 exit_code 0 이어야 한다.** 빌드 성공만으로 통과가 아니다.
- **완료로 적은 작업은 산출물 경로와 64자리 소문자 hex sha256 이 있어야 한다.** 해시는 검증기가 다시 대조한다.
- **앞 작업이 끝나지 않았으면 뒤 작업을 완료로 적을 수 없다.** 완료(`done`) 작업의 선행 작업이
  `done`이 아니면 위반이다.
- **미구현·추가 예정 표기가 남은 기록은 완료가 아니다.**

기록이 SKILL.md 의 규칙을 지켰는지는 검증기가 판정한다. 최종 보고 전에 반드시 돌린다.
해시는 `check_task_dag.py hash <경로>` 로 구한다.

```sh
python3 <스킬경로>/scripts/check_task_dag.py <dag.json> --root <워크스페이스> --verify-files
```

- **위반이 없으면 0, 있으면 1, 입력을 읽지 못하면 2 를 낸다.**
- **기록 파일을 읽지 못하면 검증기는 exit 2 를 낸다.** 이것도 통과가 아니다.
- 검증기가 exit 0 일 때만 "DAG 를 다 통과했다" 고 보고한다.

## 6. 실패 재배정 (Failure Reassignment)

에이전트가 오류·타임아웃·할당량 초과로 끝나면 같은 작업을 다른 에이전트에 다시 맡긴다.

- **실패 재배정은 같은 작업에서 최대 3회까지다.** 같은 실패가 반복되면 규칙을 무력화하지 말고
  원인과 필요한 결정을 사용자에게 보고하고 멈춘다.
- **각 작업은 `attempts`(시도 횟수, 최초 1회부터)를 적는다.** `attempts`가 없으면 재배정 횟수를
  검증할 수 없다. 최초 시도가 1이고, 재배정은 최대 3회이므로 `attempts`는 1~4다.
- 담당이 멈추면 이슈에 핸드오프(`owner:*` 를 떼고 `handoff` 라벨)를 남기고, 이어받는 에이전트는
  원담당의 브랜치·워크트리 위에서 계속한다 — 새 브랜치·새 PR 을 따로 만들지 않는다.
- 보드 메시지에 답이 없으면 한 번 다시 묻고, 그 뒤에는 이슈 기록을 기준으로 이어받는다.

## 7. 완료 조건 (Definition of Done)

1. 지휘권 리스를 보유했고, 작업 DAG 의 모든 작업이 `done` 이다.
2. `check_task_dag.py` 가 exit 0 이다(모든 검증 명령 exit 0, 산출물 해시 일치).
3. 각 PR/MR에 이슈 번호가 있고, 작성자를 제외한 서로 다른 작업자 2명 이상이 같은 커밋을 검토했다. 리뷰 결론의 근거를 확인했고 발견한 문제를 해소했다.
4. 건너뛴 단계와 잔여 위험(추측으로 채운 값, mock 으로 남긴 경로)이 최종 보고에 있다.

## 저장소 지도

메인·관련 저장소의 역할, 검증 명령, 워크트리 규칙은 [references/repo-map.md](references/repo-map.md) 에 있다.
작업을 어느 저장소에 맡길지 정할 때 먼저 그 표를 본다.

## Learned warnings

- (2026-12-02) dok3orchestrator PR #94 재리뷰를 한 세션에만 맡기고 근거 형식을 주지 않아
  근거 없는 LGTM을 받았다. 같은 SHA를 독립 리뷰어 2명 이상에게 맡기고 직접 확인한 근거로
  결론을 대조한다 (skills #300).

- (2026-11-29) 브리지에 Hermes ACP·Pi 실행기와 공통 위임 경로(`a2a_delegate_to_agent`·
  `ask-agent`)가 붙은 뒤에도 스킬이 "동적 ID 는 직접 실행 불가, 실행기는
  `agy`·`codex`·`claude` 뿐" 이라는 옛 계약을 남겨 뒀다. 실행기 종류는 등록 카드의
  `executor` 설정이 결정하고, Pi 는 원샷이 아니라 멀티턴·재개 러너다 — 계약 문서와
  단언 테스트로 박았다(agents-scaffold#165 → 이 이슈).
- (2026-11-29) 에이전트가 `limited`(한도 도달)인데도 작업 상태만 보고 풀에 넣어 새 작업을
  받아줄 수 있는 에이전트로 착각했다. `resume_at`이 지나면 자동 `available` 로 바꾸는 실수를
  막으려고 가용성(`availability`)을 작업 `state` 와 분리하고, 풀·지휘자 규칙과
  `check_task_dag.py` 의 교차 판정으로 박았다(agents-scaffold#163 → 이 이슈).
- (2026-11-22) 작업을 끝낸 에이전트를 풀에 반환하지 않고 묶어 둬서, 콘솔(`/a2a`)에 유령
  세션(`codex-glm-2..6`·`codex-llmgw-*` `stale`)이 쌓였다. 그래서 `pool` 목록과 반환 규칙을
  §3 에 넣고, `check_task_dag.py` 가 이를 검사하게 했다.
- (2026-11-22) 교차 리뷰에서 검증기가 SKILL.md 의 완료 선행조건·워크트리 격리·MR/push 반영
  확인·재배정 상한을 실제로 강제하지 않는 구멍이 나왔다. 규칙을 문서에만 두지 말고
  `check_task_dag.py` 의 필수 검증과 음성 테스트로 함께 박는다 (#161).
- (2026-11-22) `agents.json` 에 `codex-glm`·`codex-deepseek` 가 보여도 MCP/CLI 위임 도구가
  그 ID 를 직접 실행하는 것은 아니었다. 동적 Codex 래퍼는
  `A2A_CODEX_COMMAND=codex-deepseek ask-codex ...` 처럼 CLI 환경변수로 실행하고, 반환된
  `agent: codex` 와 실제 래퍼 이름을 증거에 따로 적는다 (#161).
