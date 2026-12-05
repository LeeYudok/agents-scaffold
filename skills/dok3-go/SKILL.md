---
name: dok3-go
description: Go 코드를 작성·리뷰·리팩터링하거나 에러 처리, 동시성, 테스트, net/http 서버, go:embed 를 다룰 때 사용한다. 순수 Go·zero-dependency·Rust 포팅 대비 규칙과, 규칙을 AST 검사기·baseline·변이 평가로 고정하는 품질 게이트도 다룬다. Go 1.22+ 기준.
---

# dok3-go

Go 코드가 대상이다. SQL·스키마는 `dok3-db` 와 엔진별 스킬(`dok3-pg`·`dok3-oracle`·`dok3-sqlite`),
프론트 산출물 내장의 빌드 순서는 `dok3-frontend-build` 가 맡는다.

이 문서는 **일반론을 적지 않는다.** 판단이 갈리는 지점, 자주 틀리는 곳, 최근 버전에서
바뀐 것만 담는다.

레포 지침(AGENTS.md)이 순수 Go·zero-dependency·Rust 포팅을 선언하면 §10 프로필이 이 문서의
다른 권고(§2 의 `context`·`errgroup` 등)보다 우선한다.

## 1. 에러

- **감싸서 올린다.** `fmt.Errorf("%s 열기 실패: %w", path, err)` — `%w` 여야
  `errors.Is`/`errors.As` 가 통한다. `%v` 로 감싸면 사슬이 끊긴다.
- **호출부가 분기해야 하는 실패는 센티널로 노출한다.** `var ErrNotFound = errors.New(...)`.
  문자열 비교로 분기하지 않는다.
- 메시지는 소문자로 시작하고 마침표를 붙이지 않는다. 한국어 메시지도 문장부호 없이 짧게.
- **로그와 반환을 동시에 하지 않는다.** 둘 다 하면 같은 실패가 여러 번 기록된다.
  최상위(핸들러·main)에서 한 번만 기록한다.
- `panic` 은 프로그래머 오류에만. 입력이 잘못된 것은 에러다.
- **error 자리에 nil 포인터를 돌려주지 않는다(typed nil).** `var e *MyErr; return e` 는
  호출부에서 `err != nil` 이 **참**이다. 인터페이스 값에 타입 정보가 남기 때문이다.
  실패가 없으면 리터럴 `nil` 을 반환한다.

```go
if errors.Is(err, chatdb.ErrNotFound) { ... }   // 분기
var perr *fs.PathError
if errors.As(err, &perr) { ... }                 // 타입 정보가 필요할 때
```

Go 1.26+ 는 `errors.AsType` 으로 변수 선언 없이 꺼낸다. `go.mod` 의 `go` 버전이 1.26 미만이면 `errors.As` 를 쓴다.

`go vet` 는 `go.mod` 보다 새로운 표준 라이브러리 API 를 쓰면 `requires go1.26 or later` 로 잡는다. 완료 조건의 `go vet` 가 그 확인을 겸한다.

```go
if perr, ok := errors.AsType[*fs.PathError](err); ok { ... }
```

## 2. 동시성 — 필요할 때만

goroutine 을 띄우기 전에 답한다: **누가 이걸 멈추는가? 결과는 누가 받는가?**
답이 없으면 만들지 않는다.

- **goroutine 의 수명은 호출부가 통제한다.** `context.Context` 를 첫 인자로 받고,
  종료 신호를 존중한다. 구조체 필드에 context 를 넣지 않는다.
- 채널은 작업이나 결과를 전달할 때, 뮤텍스는 여러 goroutine 이 읽고 쓰는 상태를 보호할 때 쓴다.
  둘을 함께 쓸 수 있다. 각 상태를 누가 소유하고 어떤 방식으로 보호하는지 분명히 한다.
- **취소 신호가 작업을 끝내는지 확인한다.** 채널 송수신이나 외부 호출이 취소 뒤에도 막혀 있지
  않은지 살핀다. 테스트는 취소 후 완료 채널이나 `WaitGroup` 으로 제한 시간 안에 goroutine 이 끝났는지 확인한다.
- `sync.WaitGroup` 은 `Add` 를 goroutine **밖에서** 부른다. 안에서 부르면 경합이다.
  Go 1.25+ 는 `wg.Go(func() { ... })` 가 `Add`·`Done` 을 대신해 이 실수가 생기지 않는다.
- **하나가 실패하면 나머지를 멈춰야 하면** `golang.org/x/sync/errgroup` 의
  `errgroup.WithContext` 를 쓴다. `WaitGroup` 은 에러를 모으지도, 취소하지도 않는다.
- **루프 안의 `defer` 는 함수가 끝날 때까지 실행되지 않는다.** 파일을 수백 개 여는 루프에서
  쓰면 핸들이 쌓인다. 반복마다 닫아야 하면 본문을 함수로 빼고 그 안에서 `defer` 한다.
- 루프 변수 캡처는 Go 1.22부터 반복마다 새 변수라 안전하다. **그 이전 버전 코드를
  손볼 때는** 여전히 확인한다.
- **테스트는 `-race` 로 돌린다.** 동시성 코드를 추가·수정했으면 필수다.

## 3. net/http — Go 1.22+ ServeMux

메서드와 경로 변수를 표준 mux 가 지원한다. 서드파티 라우터를 새로 들이기 전에 이걸로
충분한지 본다.

```go
mux.HandleFunc("GET /api/chat/refs/{ref}/rooms", h)
mux.HandleFunc("DELETE /api/chat/dbs/{db}", h)
// 핸들러에서
ref := r.PathValue("ref")
```

- 더 구체적인 패턴이 우선한다 — `/api/...` 를 등록해두면 `/` 폴백이 삼키지 않는다.
- 그 경로에 다른 메서드 패턴만 등록돼 있으면 405 를 돌려준다. 메서드 없는 `/` 나 `/api/` 폴백이 있으면 405 가 아니라 그 폴백이 받는다.
- **경로 변수는 디코딩된 값**이다. 파일명·경로로 쓸 거면 반드시 검증한다(§5).
- 서버에는 최소한 `ReadHeaderTimeout` 을 준다. 없으면 느린 헤더 공격에 매달린다.
- **요청 취소는 하위 작업까지 전달한다.** 핸들러에서 `r.Context()` 를 DB 조회, 외부 HTTP 요청,
  요청 범위의 워커에 넘긴다. 클라이언트가 요청을 취소한 뒤 하위 작업이 끝났는지 확인한다.
- **서버 종료에는 제한 시간을 둔다.** 새 컨텍스트에 제한 시간을 설정해 `Server.Shutdown` 을 호출한다.
  새 연결을 받지 않고 진행 중인 요청이 끝날 때까지 기다린다. 종료 오류와 시간 초과를 처리한다.
  별도로 시작한 워커는 소유자가 중단 신호를 보내고 종료까지 기다린다.
- 미들웨어는 핸들러를 감싸는 함수로. 인가처럼 빠뜨리면 안 되는 것은
  **라우팅 등록 지점에서 한 번에 걸리게** 만든다 — 핸들러 안에서 각자 검사하면 언젠가 빠진다.

```go
mux.HandleFunc("GET /api/x", requireAdmin(cfg, "X", handleX))
```

## 4. go:embed

- `//go:embed` 는 **같은 디렉터리 이하만** 가리킨다. `../` 로 못 올라간다.
  상위 폴더의 산출물을 넣으려면 **그 폴더 안에 embed 하는 패키지를 둔다.**
- 기본 패턴은 `.`·`_` 로 시작하는 파일을 건너뛴다. 포함하려면 `all:` 접두사.
- **패턴이 하나도 안 맞으면 컴파일 에러다.** 산출물을 커밋하지 않는 구조라면
  자리표시자를 하나 커밋하고 `//go:embed all:dist` 로 받는다.
- 내장 여부를 런타임에 확인해 안내를 띄운다. 빈 화면보다 원인 추적이 훨씬 빠르다.

```go
//go:embed all:dist
var dist embed.FS

func Built() bool { _, err := fs.Stat(Assets(), "index.html"); return err == nil }
```

SPA 를 서빙한다면 **정적 파일에 없는 경로는 404 가 아니라 index.html** 을 돌려줘야
새로고침·직접 접속이 동작한다.

## 5. 입력 검증

- **Go 1.24+ 는 `os.Root` 로 디렉터리 밖 접근을 막는다.** `os.OpenRoot(dir)` 로 연 루트의
  메서드는 `..` 이나 심볼릭 링크로 루트 밖을 가리키는 경로를 거절한다. 아래 `Base`·
  `EvalSymlinks` 수동 검사보다 빠뜨릴 곳이 적다. `go.mod` 가 1.24 미만일 때만 수동 검사를 쓴다.
- **파일명은 `filepath.Base` 로 정규화**하고, 남은 값에 구분자가 있으면 거절한다.
  경로 조작은 여기서 끊는다.
- 경로를 받는 기능은 절대 경로 여부·확장자·**심볼릭 링크를 푼 뒤**(`filepath.EvalSymlinks`)
  허용 범위를 검사한다. 링크는 검사 우회의 표준 수법이다.
- 업로드는 `io.LimitReader` 로 상한을 두고, 넘으면 지운다. 상한이 없으면 디스크를 채우는
  것만으로 서비스가 멈춘다.
- 형식만 맞고 내용이 아닌 파일을 걸러내려면 **실제로 열어서 판정**한다.
- **사용자가 준 URL 을 서버가 가져오면 SSRF 다.** 호스트를 IP 로 풀어 사설·루프백·링크로컬
  (`169.254.169.254` 같은 메타데이터 주소)을 거절한다. 리다이렉트도 같은 검사를 거친다
  (`http.Client.CheckRedirect`). 이름만 검사하면 DNS 를 바꿔 우회한다.
- 토큰·세션 ID·비밀번호 재설정 코드는 `crypto/rand` 로 만든다. `math/rand` 는 예측된다.

## 6. 테스트

- **테이블 주도**가 기본. 케이스마다 이름을 주고 실패 메시지에 넣는다.
- 실패 메시지는 `got = X, 원하는 값 Y` 형태로 **무엇이 왜 틀렸는지** 드러낸다.
- `t.TempDir()`·`t.Chdir()`·`t.Cleanup()` 을 쓴다. 수동 정리는 실패 경로에서 새어나간다.
- HTTP 는 `httptest.NewServer` + 실제 mux 로 **인가까지 함께** 검증한다.
  핸들러 함수만 직접 부르면 미들웨어가 빠져 "권한 없이도 되는" 회귀를 못 잡는다.
- **보안 요건은 반드시 테스트로 고정한다** — 권한 없는 접근이 403 인지, 주입 시도가 거부되는지,
  민감 자산이 다른 API 로 새지 않는지. 문서에만 적힌 규칙은 다음 리팩터링에서 사라진다.
- 외부 자원이 필요한 통합 테스트는 환경변수로 opt-in 하고 없으면 `t.Skip`.

```go
if got != want {
    t.Errorf("%s: 방 수 = %d, 원하는 값 %d", tc.name, got, want)
}
```

실습은 `dok3search`의 **개발 가이드 → Go**에서 `Learn Go with Tests`의 Context, HTTP 핸들러,
시간 테스트 편을 찾는다. 시간 테스트 편의 `testing/synctest` 는 Go 1.25 이상에서 쓴다.

## 7. API 표면

- 반환 타입은 **호출부가 다뤄야 할 만큼만** 노출한다. 내부 구조체를 그대로 JSON 으로
  내보내지 않는다 — 필드가 늘면 조용히 새어나간다. DTO 를 따로 둔다.
- 슬라이스를 돌려줄 때 빈 결과는 `nil` 대신 빈 슬라이스로. JSON 에서 `null` 과 `[]` 는 다르다.
- **`append` 결과는 원본과 배열을 공유할 수 있다.** 용량이 남아 있으면 `b := append(a, x)` 뒤에
  `b` 를 고치면 `a` 도 바뀐다. 받은 슬라이스를 늘려서 돌려줄 때는 `slices.Clone` 으로 먼저 복사한다.
- 인터페이스는 **쓰는 쪽에서** 정의한다. 구현 쪽에 미리 만들어두지 않는다.
- 문서 주석은 이름으로 시작한다: `// Search 는 ...`.

## 8. 완료 조건

- `gofmt -l` 출력 없음, `go vet ./...` 통과
- `go test ./...` 통과 (동시성 변경이 있으면 `-race` 포함)
- 새 엔드포인트·기능에 인가·검증 테스트가 있다
- 에러가 `%w` 로 감싸져 있고, 분기 대상은 센티널로 노출한다
- 외부 입력(파일명·경로·ID)이 검증 후에만 쓰임
- 레포에 단일 검증 진입점(§9, 예: `go run ./scripts/go/buildcheck`)이 있으면 그 한 줄이 통과

## 9. 기준을 기계로 고정한다

AI 에이전트가 코딩하면 문서 규칙은 모델마다 지켜지는 정도가 다르다. 판정할 수 있는 규칙은
검사기로 옮긴다. 그러면 어떤 모델이 쓰든 같은 기준을 통과해야 해서 결과가 한곳으로 모인다.
아래는 narak-go 의 `scripts/go/rulecheck` 에서 검증한 설계다.

- **검사기는 `go/parser`·`go/ast` 만으로 짠다.** 외부 린터 없이 폐쇄망에서도 돈다.
- **허용 목록 방식, 모르면 가장 엄격하게.** 디렉터리를 영역(예: core·adapter·tool)으로 나누고
  영역별 허용 import 를 둔다. 분류에 없는 새 디렉터리는 가장 엄격한 영역으로 본다.
- **기존 위반은 사유가 있어야 하는 baseline 에 둔다.** 같은 파일에서 여러 번 나오면 `xN` 으로
  개수를 적는다. 개수를 넘으면 실패(NEW)다. 줄었는데 목록이 그대로여도 실패(STALE)다.
  그래서 목록은 실제 값으로 계속 내려간다.
- **baseline 은 기준 브랜치 대비 동결한다.** 항목이 늘거나 개수가 커지면 실패(GROWN)다.
  그러지 않으면 에이전트가 위반을 승인 목록에 넣어 통과시킨다.
    - 예외는 새 규칙을 도입하며 기존 위반을 한 번 등록할 때뿐이다. baseline 에 `@rules` 줄로
      규칙 목록을 선언하고, 그 목록은 검사기가 구현한 규칙과 정확히 같아야 한다. 기준 브랜치의
      `@rules` 에 없던 규칙만 항목을 추가할 수 있다.
    - "기준 baseline 에 항목이 하나도 없는 규칙은 새 규칙"으로 판정하면 안 된다. 위반 0건인
      규칙이 그대로 구멍이 된다.
- **문법 판정은 위치까지 본다.** `any` 는 타입 위치(필드·변수 타입·composite literal·
  type assertion·`make`/`new` 인자·`any(x)` 변환)에서만 센다. 이름이 `any` 인 지역 변수는
  타입이 아니다. 제네릭 제약 `[T any]` 는 동적 값이 아니라서 세지 않는다.
  `interface{}` 는 메서드가 0개인 `*ast.InterfaceType` 노드로 잡는다(위치와 무관하게 항상 타입이다).
- **출력은 결정적이고 종료 코드는 셋으로 나눈다.** 0 통과, 1 위반, 2 검사 불능(파싱 실패·
  잘못된 baseline). 검사 불능을 통과로 처리하지 않는다.
- **실제 레포 검사를 `go test ./...` 에 연결한다**(`TestRepoConforms`). 검사기를 따로 실행하지
  않아도 테스트 단계에서 막힌다.
- **평가기 자체를 검증한다.**
    - 위반을 하나씩 주입한 테이블 테스트로, 정확히 그 위반 하나만 나오는지 확인한다.
    - 변이 평가 실행기를 레포에 둔다. 검사기의 안전 장치를 하나씩 망가뜨려 자체 테스트가
      모두 실패하는지 본다.
    - 이 실행기는 원본 테스트가 먼저 통과하는지 확인한다. 변이 대상 문자열이 정확히 한 번
      나오는지도 확인한다. 검사기를 고치면 변이 목록 갱신이 강제된다.
- **평가기는 실행기와 분리한다.** 검사기·baseline·에이전트 지침·CI 설정을 게이트 파일로
  지정한다. 에이전트는 이슈가 명시할 때만 이 파일들을 고치고, 사람이 리뷰·머지한다.
- **검증 진입점은 하나로 둔다.** 진입점은 `scripts/go/buildcheck` 같은 Go 프로그램이다.
  gofmt 검사 → vet → `CGO_ENABLED=0` build → test → 규칙 검사(baseline 동결) → 변이 평가를 실행한다.
  하위 go 명령은 `GOPROXY=off GOSUMDB=off` 로 돌린다. CI YAML 은 이 한 줄만 부른다.
  GitLab, Forgejo, 폐쇄망 러너가 같은 판정을 하고, 포지를 옮길 때 YAML 만 바꾼다.

### 고수가 먼저 보는 것

리뷰에서 지적받기 전에 기계로 잡을 수 있는 것부터 없앤다.

- **구식 관용구.** gopls 의 modernize 분석기가 잡는 것을 남기지 않는다. `for i := 0; i < n; i++` 는
  `for i := range n`(1.22), 맵 복사 루프는 `maps.Copy`(1.21), `strings.Split` 결과를 순회만 하면
  `strings.SplitSeq`(1.24)로 바꾼다.
- **외부 입력을 파싱하는 함수는 퍼즈 테스트를 둔다**(`testing.F`). 파일 포맷 디코더가
  대표적이다. 패닉·무한 루프·과다 할당을 잡는다. 실패 입력은 `testdata/fuzz/<Name>/` 에
  저장되고, 이후 `go test` 가 시드로 다시 돌린다.
- **핫패스는 벤치마크를 둔다.** Go 1.24+ 는 `for b.Loop() { ... }` 를 쓴다.

## 10. 프로필: 순수 Go + Rust 포팅 대비

레포가 이 프로필을 선언하면 적용한다. 목적은 코드를 Rust 로 1:1 에 가깝게 옮길 수 있게 하는 것이다.

- **의존성.** `go.mod` 에 `require` 가 없고 cgo 를 쓰지 않는다. `errgroup`(`golang.org/x/sync`) 대신
  `sync.WaitGroup` 과 에러 채널을 쓴다.
- **표준 라이브러리도 영역별로 나눈다.**
    - core(핵심 엔진): Rust std 에 대응물이 있는 패키지만 쓴다.
    - 포맷 컨테이너(`archive/zip`·`encoding/xml`·`compress/flate` 등): 포팅할 때 교체할 지점이다.
      사용처를 헬퍼 하나로 모은다.
    - adapter(MCP·HTTP 클라이언트 등 I/O): `encoding/json`·`net/http`·`os/exec` 를 허용한다.
    - tool(`cmd/`·`scripts/`): 제한하지 않는다.
- **Rust 대응.**

| Rust | Go 에서 지킬 것 | 기계 판정 |
| :--- | :--- | :--- |
| 소유권 | 순환 참조 대신 슬라이스 + 인덱스, 데이터 소유자는 하나 | 리뷰 |
| `Option<T>` | `(v, ok)`. 결과가 전부 `nil` 인 return 금지 | 가능 |
| `Result<T, E>` + enum | 패키지 에러 타입 + `Kind`, `errors.Is`/`As`. `err.Error()` 문자열 비교 금지 | 비교만 가능 |
| `enum` | `Kind` 태그 + 구조체. `any`·`interface{}` 타입·type switch 금지 | 가능 |
| trait | 메서드 1~3개 인터페이스 | 리뷰 |
| `static`/`include_bytes!` | 전역 변수·`init()` 금지. 예외는 `//go:embed` 와 변경하지 않는 테이블 | `init()` 만 가능 |
| `panic!` 없는 라이브러리 | core·adapter 에서 `panic` 금지 | 가능 |
| `thread` + `mpsc` | 공유 상태 대신 채널, 고정 개수 워커 풀, `context` 최소화(done 채널) | 리뷰 |

- type switch 예외: case 가 전부 `xml.*` 타입이면 허용한다(`xml.Token` API 가 강제한다).
  adapter 의 JSON-RPC 페이로드에도 `any` 를 허용한다.
- **기존 레포에 적용할 때는 import 를 전수 조사해 허용 목록을 만든다.** 일반 초안을 그대로
  붙이면 안 된다. narak-go 에서 일반 초안에는 `archive/zip`·`encoding/xml`·`encoding/binary` 가
  빠져 있었다. 그대로 적용했다면 핵심 엔진 전체가 위반이 됐다.
- 전역 변수 규칙은 문법만으로 불변 테이블과 일반 전역 변수를 구분할 수 없다. 기계 판정에서 빼고
  리뷰로 남긴다.

## 11. 이 문서의 단언 재현

```bash
python3 .claude/skills/dok3-go/scripts/verify_go_claims.py
```

위 단언 가운데 툴체인 동작에 관한 것(typed nil, `%w`/`%v`, 루프 변수, ServeMux, `go:embed`,
`defer`, `append`, `os.Root`, `go vet` 의 버전 검사)을 임시 모듈에서 `go run`·`go build`·`go vet` 으로
재현한다. 하나라도 다르면 exit 1 이고, Go 가 없으면 사유를 찍고 건너뛴다. 언어 의미는 `go.mod`
의 `go` 줄이 정하므로 재현도 그 줄을 단언의 일부로 둔다. Go 를 올린 뒤 돌려 보고, 다르면 문서를 고친다.
단언과 테스트의 대응은 `tests/claims.json` 이 갖는다. CI 는 `.github/workflows/go-claims.yml`.

## Learned warnings

- (2026-12-05) 규칙 검사기가 `any` 를 식별자 이름으로 세면 `any := false` 같은 지역 변수까지 위반으로 잡는다. 타입 위치에서만 센다 (narak-go #4, LeeYudok/skills#308).
- (2026-12-05) baseline 을 기준 브랜치 대비 동결하자 새 규칙을 도입하며 기존 위반을 등록하는 정당한 변경까지 막혔다. 그렇다고 "기준에 항목이 없는 규칙은 새 규칙"으로 풀면 위반 0건 규칙이 구멍이 된다. `@rules` 선언으로 구분한다 (narak-go #3).
- (2026-12-05) `GOPROXY=off GOSUMDB=off` 에서 로컬 Go 가 `go.mod` 의 `go` 버전보다 낮으면 툴체인 자동 다운로드 검증이 실패한다(`checksum database disabled by GOSUMDB=off`). 해당 버전을 설치하거나 받아 둔 툴체인을 `GOTOOLCHAIN=local` 로 쓴다.
- (2026-12-05) 구버전 Go 로 빌드한 `govulncheck` 는 새 버전 Go 문법의 패키지를 읽지 못하고 `package requires newer Go version` 을 낸다. 오류가 나도 종료 코드가 0 이라 "취약점 없음"으로 오인하기 쉽다. 현재 Go 로 `go install golang.org/x/vuln/cmd/govulncheck@<버전>` 을 다시 해 쓴다.
