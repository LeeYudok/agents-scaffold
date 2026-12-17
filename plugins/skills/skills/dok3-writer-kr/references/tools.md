# 도구 — 폐쇄망 반입, LLM 교정·요약, 흐름 지도

`SKILL.md` 의 "교정·요약·지도 도구" 절이 가리키는 상세 설명이다. 검사기 자체의 옵션은 `SKILL.md` 의 검사기 절에 있다.

## 폐쇄망·윈도우 — 빌드한 바이너리 쓰기

Go 가 없는 PC 는 릴리스에 올린 바이너리를 쓴다(#137). 릴리스마다 세 가지를 올린다.

| 파일 | 쓰는 곳 |
|---|---|
| `check-writing-windows-amd64.exe` | 윈도우 PC |
| `check-writing-linux-amd64` | 리눅스 서버 |
| `check-writing-darwin-arm64` | 맥(Apple Silicon) |

- 연결된 PC 에서 내려받아 `SHA256SUMS` 와 대조한 뒤 반입한다. 정적 바이너리라 설치할 것이 없다.
- bash 가 있으면 `CHECK_WRITING_BIN=/경로/check-writing` 만 지정하고 래퍼를 그대로 쓴다.
- 윈도우처럼 bash 가 없으면 실행 파일을 바로 부른다. 규칙 파일은 `CHECK_WRITING_RULES` 나 `--rules` 로 알려 준다.
- 글은 UTF-8 로 저장한다. BOM 은 있어도 된다. CP949 로 저장한 글은 종료 코드 2 로 알린다.

윈도우 `cmd`:

```bat
chcp 65001
set CHECK_WRITING_RULES=<스킬경로>\references\banned-expressions.md
check-writing-windows-amd64.exe 글.md
check-writing-windows-amd64.exe --source 원문.md --lines 3 요약.md
type 글.md | check-writing-windows-amd64.exe -
```

PowerShell:

```powershell
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$env:CHECK_WRITING_RULES = "<스킬경로>\references\banned-expressions.md"
.\check-writing-windows-amd64.exe 글.md
.\check-writing-windows-amd64.exe --profile acme --json 글.md
.\check-writing-windows-amd64.exe summarize 원문.md --lines 3
```

- `chcp 65001` 과 `OutputEncoding` 은 한글 출력이 깨지지 않게 한다. `--json` 출력을 파일로 받을 때는 필요 없다.
- PowerShell 5 의 파이프는 한글을 바꿔 보낼 수 있다. 표준 입력 대신 파일 경로를 준다.
- 프로필은 규칙 파일 옆 `profiles/` 폴더에서 찾는다. 스킬 폴더를 통째로 반입하면 따로 지정할 것이 없다.

릴리스에 없는 플랫폼은 연결된 환경에서 교차 빌드한다. 플랫폼을 주지 않으면 위 세 가지를 만든다.

```bash
bash <스킬경로>/scripts/build-binaries.sh <반입경로> linux/arm64
```

Go 변경은 `<스킬경로>/go` 에서 `gofmt -l .`(출력 없음), `go vet ./...`, `go test ./...` 로 검증한다.

## LLM 1차 교정 — `check-writing proofread`

한국어 교정은 Upstage Solar(`solar-pro4`)가 빠르고 정확하다. 2026-10-04 실측에서 금지 표현 8건을 1.5초 만에 0건으로 줄였다.

```bash
bash <스킬경로>/scripts/check-writing proofread 글.md -o 고친글.md
```

- 금지 표현 목록을 프롬프트에 넣어 고치고, 검사기에 오류가 남으면 그 목록을 붙여 한 번 더 고친다.
- 결과는 **교정 후보**다. 원문과 비교해 뜻·수치·이름이 바뀌지 않았는지 확인한 뒤에 쓴다. 바뀐 곳은 원문으로 되돌린다.
- 본문이 외부 API 로 나간다. 고객 데이터·비공개 문서는 보내지 않는다. 시크릿처럼 보이는 문자열이 있으면 보내지 않고 멈춘다.
- 키는 환경변수 `UPSTAGE_API_KEY`, 없으면 `~/workspace/.env.toml` 의 최상위나 `[llm]` 표에서 읽는다. 그 파일은 `키 = "값"` 줄만 읽는다. 키가 없으면 이 단계를 건너뛰고 직접 고친다.

폐쇄망에서는 OpenAI 호환 사내 엔드포인트를 부른다(#137). 교정과 요약 명령이 같은 환경변수를 읽는다.

| 환경변수 | 뜻 |
|---|---|
| `WRITER_LLM_BASE_URL` | 엔드포인트 주소. 예: `http://llm.internal:8000/v1`. 뒤에 `/chat/completions` 를 붙여 부른다 |
| `WRITER_LLM_MODEL` | 그 엔드포인트의 모델 이름 |
| `WRITER_LLM_API_KEY` | 키가 필요한 엔드포인트만 지정한다 |

- `WRITER_LLM_BASE_URL` 을 지정하면 Upstage 를 부르지 않는다. 지정하지 않으면 Upstage 를 부른다.
- `WRITER_LLM_MODEL` 은 필수다. 없으면 호출하지 않고 종료 코드 2 로 끝난다.
- `UPSTAGE_API_KEY` 는 사내 엔드포인트로 보내지 않는다. 키 없는 엔드포인트에는 인증 헤더를 붙이지 않는다.
- 시크릿 차단은 엔드포인트를 바꿔도 그대로다. 시크릿처럼 보이는 문자열이 있으면 어디로도 보내지 않는다.
- 모델마다 교정 품질이 다르다. 결과가 교정 후보라는 점은 같다. 원문과 비교한 뒤에 쓴다.

```bash
WRITER_LLM_BASE_URL=http://llm.internal:8000/v1 WRITER_LLM_MODEL=<모델> bash <스킬경로>/scripts/check-writing proofread 글.md
```

## LLM 요약 — `check-writing summarize`

```bash
bash <스킬경로>/scripts/check-writing summarize 원문.md                  # 세 줄 요약
bash <스킬경로>/scripts/check-writing summarize 원문.md --lines 1 --chat  # 채팅용 한 줄
bash <스킬경로>/scripts/check-writing summarize 원문.md -o 요약.md
```

- 줄마다 역할을 정해 요청한다. 세 줄이면 결론 → 핵심 근거·원인 → 할 일·미결이다.
- 요약을 검사기로 원문과 대조한다. 오류나 60자를 넘는 줄이 있으면 그 목록과 원문을 붙여 한 번 더 고친다.
- 그래도 줄 수가 넘치면 앞에서 `--lines` 줄만 남긴다. 줄 구성상 앞줄이 결론이다.
- 원문이 12,000자를 넘으면 단락 경계에서 나눠 부분 요약을 만든 뒤 합쳐 다시 요약한다. 대조는 원문 전체와 한다.
- 결과는 **요약 후보**다. 경고로 남은 수치와 "약"·"추정" 같은 단서가 원문과 같은지 확인한 뒤에 쓴다.
- 키·시크릿 차단·외부 전송 주의는 1차 교정과 같다. 원문이 컨텍스트를 많이 차지할 때 쓰면 좋다.

2026-11-13 합성 장애 보고서(370자)로 시험했다. 세 줄 요약은 호출 한 번, 3.7초에 끝났다.
원문 대조 오류와 경고는 0건이었다. 줄 역할을 정하기 전에는 한 줄에 100~290자로 원문을 다 담았다.
그래서 줄 역할과 예시를 프롬프트에 넣었다.

## 흐름 지도 검증 — `check-writing flow`

```bash
bash <스킬경로>/scripts/check-writing flow --check   # 지도에 빠진 것이 없는지 본다
bash <스킬경로>/scripts/check-writing flow --write   # flow.yaml 에서 flow.md 를 다시 만든다
```

- 지도는 단계, 갈림 조건, 단계마다 쓰는 도구와 문서 절, 도구의 옵션·환경변수·종료 코드를 담는다.
- 지도에 없는 절·옵션·환경변수·파일이 있으면 검증이 실패한다. 종료 코드는 1 이다.
- 스크립트에 옵션이나 환경변수를 더하면 지도에도 적는다. Go 파일을 더하면 그 파일을 쓰는 도구의 `source` 에 적는다. `SKILL.md` 에 절을 더하면 그 절을 쓰는 단계에 연결한다.
- `flow.md` 는 손으로 고치지 않는다. `flow.yaml` 을 고치고 `--write` 로 다시 만든다.
- Go 표준 라이브러리만 쓴다. `flow.yaml` 은 YAML 가운데 맵, 목록, 큰따옴표 문자열만 쓴다.
