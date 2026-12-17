package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
)

// LLM 교정·요약 (#331). 실제 API 는 부르지 않는다. 호출은 가짜 함수나 로컬 httptest 서버가 받는다.

// isolateLLM 은 HOME 을 임시 폴더로 바꾸고 키 환경변수를 비운다. 실제 키 파일을 읽거나 실제 API 를 부르지 않게 한다.
func isolateLLM(t *testing.T) string {
	t.Helper()
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("USERPROFILE", home)
	for _, name := range []string{"UPSTAGE_API_KEY", "WRITER_LLM_BASE_URL", "WRITER_LLM_MODEL", "WRITER_LLM_API_KEY"} {
		t.Setenv(name, "")
	}
	return home
}

var noNetwork completer = func(string, string, int) (string, error) {
	return "", errors.New("네트워크 호출 금지")
}

type llmRun func(args []string, rules string, stdin io.Reader, stdout, stderr io.Writer, override completer) int

// runLLM 은 글을 파일로 써서 명령을 돌린다. (종료 코드, 표준 출력, 표준 오류)
func runLLM(t *testing.T, command llmRun, text string, fake completer, args ...string) (int, string, string) {
	t.Helper()
	path := writeFile(t, t.TempDir(), "in.md", text)
	var stdout, stderr bytes.Buffer
	code := command(append(args, path), rulesPath, strings.NewReader(""), &stdout, &stderr, fake)
	return code, strings.TrimSpace(stdout.String()), stderr.String()
}

func TestSecretIsNotSent(t *testing.T) {
	isolateLLM(t)
	t.Setenv("UPSTAGE_API_KEY", "x")
	code, _, errOut := runLLM(t, proofread, "토큰은 glpat-abcdefghijklmnop 이다.", noNetwork)
	if code != 2 || !strings.Contains(errOut, "보내지 않는다") {
		t.Errorf("exit %d %s", code, errOut)
	}
}

func TestCheckerFailureIsReportedWithoutNetwork(t *testing.T) {
	isolateLLM(t)
	t.Setenv("UPSTAGE_API_KEY", "x")
	path := writeFile(t, t.TempDir(), "in.md", "본문이다.")
	var stdout, stderr bytes.Buffer
	code := proofread([]string{path}, filepath.Join(t.TempDir(), "missing.md"), strings.NewReader(""), &stdout, &stderr, noNetwork)
	if code != 2 || !strings.Contains(stderr.String(), "missing.md") {
		t.Errorf("exit %d %s", code, stderr.String())
	}
}

func TestMissingKey(t *testing.T) {
	isolateLLM(t)
	code, _, errOut := runLLM(t, proofread, "본문이다.", noNetwork)
	if code != 2 || !strings.Contains(errOut, "UPSTAGE_API_KEY") {
		t.Errorf("exit %d %s", code, errOut)
	}
}

func TestUpstageKeyFromEnvToml(t *testing.T) {
	home := isolateLLM(t)
	for text, want := range map[string]string{
		"# 키 파일\n[llm]\nUPSTAGE_API_KEY = \"from-table\" # 주석\n":                     "from-table",
		"UPSTAGE_API_KEY = 'top-level'\n\n[llm]\nUPSTAGE_API_KEY = \"from-table\"\n": "top-level",
		"[other]\nUPSTAGE_API_KEY = \"elsewhere\"\n":                                 "",
	} {
		writeFile(t, home, "workspace/.env.toml", text)
		if got, err := upstageKey(); err != nil || got != want {
			t.Errorf("%q: got %q %v, want %q", text, got, err, want)
		}
	}
	writeFile(t, home, "workspace/.env.toml", "UPSTAGE_API_KEY = \"unterminated\n")
	if _, err := upstageKey(); err == nil || !strings.Contains(err.Error(), ".env.toml") {
		t.Errorf("깨진 키 파일은 위치와 함께 알린다: %v", err)
	}
}

func TestDocStyleFollowsMajorityEnding(t *testing.T) {
	for text, want := range map[string]string{
		"설치는 두 가지입니다. 심링크를 만듭니다. 결과는 백필이 늦다.": stylePolite,
		"백필이 늦다. 쿼리가 느리다. 설치합니다.":             stylePlain,
		"```\n코드\n```": styleDoc,
	} {
		if got := docStyle(text); got != want {
			t.Errorf("%q: %q", text, got)
		}
	}
}

func TestRetryWhenErrorsRemain(t *testing.T) {
	isolateLLM(t)
	t.Setenv("UPSTAGE_API_KEY", "x")
	var calls []string
	fake := func(_, user string, _ int) (string, error) {
		calls = append(calls, user)
		if len(calls) == 1 {
			return "백필 작업에 있어서 늦다.", nil
		}
		return "백필 작업이 늦다.", nil
	}
	code, out, errOut := runLLM(t, proofread, "백필 작업에 있어서 늦어지고 있는 중이다.", fake)
	if len(calls) != 2 || !strings.Contains(calls[1], "에 있어서") {
		t.Fatalf("오류가 남으면 그 목록을 붙여 한 번 더 고친다: %q", calls)
	}
	if code != 0 || out != "백필 작업이 늦다." {
		t.Errorf("exit %d %q %s", code, out, errOut)
	}
}

func TestProofreadWritesOutputFile(t *testing.T) {
	isolateLLM(t)
	t.Setenv("UPSTAGE_API_KEY", "x")
	output := filepath.Join(t.TempDir(), "fixed.md")
	code, out, _ := runLLM(t, proofread, "본문이다.", func(string, string, int) (string, error) { return "본문이다.", nil }, "-o", output)
	if code != 0 || out != "" || readFileT(t, output) != "본문이다.\n" {
		t.Errorf("exit %d stdout %q", code, out)
	}
}

// 요약 (#118)

const llmSource = "2026-11-14 에 `closed_at` 인덱스를 추가한다(#418). 하루 4,000건씩 약 153일이 걸린다."

func TestSummarySecretIsNotSent(t *testing.T) {
	isolateLLM(t)
	t.Setenv("UPSTAGE_API_KEY", "x")
	code, _, errOut := runLLM(t, summarize, "토큰 ghp_abcdef 이다.", noNetwork)
	if code != 2 || !strings.Contains(errOut, "보내지 않는다") {
		t.Errorf("exit %d %s", code, errOut)
	}
}

func TestSummaryMissingKey(t *testing.T) {
	isolateLLM(t)
	if code, _, errOut := runLLM(t, summarize, "본문이다.", noNetwork); code != 2 || !strings.Contains(errOut, "UPSTAGE_API_KEY") {
		t.Errorf("exit %d %s", code, errOut)
	}
}

func TestLinesMustBePositive(t *testing.T) {
	isolateLLM(t)
	t.Setenv("UPSTAGE_API_KEY", "x")
	if code, _, errOut := runLLM(t, summarize, "본문이다.", noNetwork, "--lines", "0"); code != 2 || !strings.Contains(errOut, "--lines") {
		t.Errorf("exit %d %s", code, errOut)
	}
}

func TestRetryOnSourceErrorsThenKeepFirstLines(t *testing.T) {
	isolateLLM(t)
	t.Setenv("UPSTAGE_API_KEY", "x")
	var systems, users []string
	fake := func(system, user string, _ int) (string, error) {
		systems, users = append(systems, system), append(users, user)
		if len(users) == 1 {
			return "- 2026-11-15 에 인덱스를 추가한다(#419).\n- 둘째다.\n- 셋째다.\n- 넷째다.", nil
		}
		return "- 2026-11-14 에 인덱스를 추가한다(#418).\n- 하루 4,000건씩 약 153일이 걸린다.\n- 셋째다.\n- 넷째다.", nil
	}
	code, out, errOut := runLLM(t, summarize, llmSource, fake)
	if len(users) != 2 {
		t.Fatalf("오류가 남으면 한 번 더 고친다: %d번", len(users))
	}
	if !strings.Contains(systems[0], "결론") || !strings.Contains(users[1], "#419") || !strings.Contains(users[1], llmSource) {
		t.Errorf("줄 역할은 시스템 지시에, 오류와 원문은 재시도에 넣는다\n%s\n%s", systems[0], users[1])
	}
	want := "- 2026-11-14 에 인덱스를 추가한다(#418).\n- 하루 4,000건씩 약 153일이 걸린다.\n- 셋째다."
	if code != 0 || out != want {
		t.Errorf("exit %d\n%s\n%s", code, out, errOut)
	}
}

func TestEmptySummaryRetriesAndIsNeverSuccess(t *testing.T) {
	isolateLLM(t)
	t.Setenv("UPSTAGE_API_KEY", "x")
	replies := func(texts ...string) completer {
		return func(string, string, int) (string, error) {
			text := texts[0]
			texts = texts[1:]
			return text, nil
		}
	}
	if code, out, errOut := runLLM(t, summarize, llmSource, replies("", "")); code != 1 || out != "" || !strings.Contains(errOut, "빈 요약") {
		t.Errorf("빈 요약은 성공이 아니다: exit %d %q %s", code, out, errOut)
	}
	if code, out, errOut := runLLM(t, summarize, llmSource, replies("", "- 인덱스를 추가한다.")); code != 0 || out != "- 인덱스를 추가한다." {
		t.Errorf("재시도로 채우면 성공이다: exit %d %q %s", code, out, errOut)
	}
}

func TestLongSourceIsSummarizedInParts(t *testing.T) {
	isolateLLM(t)
	t.Setenv("UPSTAGE_API_KEY", "x")
	saved := chunkChars
	chunkChars = 60
	t.Cleanup(func() { chunkChars = saved })
	var calls []string
	fake := func(_, user string, _ int) (string, error) {
		calls = append(calls, user)
		return "- 단락을 요약했다.", nil
	}
	text := strings.Join([]string{strings.Repeat("첫째 단락이다. ", 4), strings.Repeat("둘째 단락이다. ", 4), strings.Repeat("셋째 단락이다. ", 4)}, "\n\n")
	if code, _, errOut := runLLM(t, summarize, text, fake); code != 0 {
		t.Fatalf("exit %d %s", code, errOut)
	}
	if len(calls) != 4 || !strings.Contains(calls[0], "1/3") || !strings.Contains(calls[3], "부분별로 요약한") {
		t.Errorf("부분 3번과 합치기 1번이어야 한다: %q", calls)
	}
}

func TestChunksKeepTextWithinLimit(t *testing.T) {
	text := strings.Join([]string{strings.Repeat("가", 30), strings.Repeat("나", 30), strings.Repeat("다", 150)}, "\n\n")
	parts := chunks(text, 70)
	for _, part := range parts {
		if n := len([]rune(part)); n > 70 {
			t.Errorf("%d자 묶음이 있다", n)
		}
	}
	if strings.ReplaceAll(strings.Join(parts, ""), "\n", "") != strings.ReplaceAll(text, "\n", "") {
		t.Error("나눈 글을 이으면 원문이어야 한다")
	}
}

// 엔드포인트 (#137). 로컬 httptest 서버가 요청을 받는다.

type recorded struct {
	path, auth, model string
}

func fakeEndpoint(t *testing.T, reply string) (*httptest.Server, *[]recorded) {
	t.Helper()
	var mu sync.Mutex
	var seen []recorded
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			Model string `json:"model"`
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
		mu.Lock()
		seen = append(seen, recorded{r.URL.Path, r.Header.Get("Authorization"), body.Model})
		mu.Unlock()
		_ = json.NewEncoder(w).Encode(map[string]any{"choices": []any{map[string]any{"message": map[string]any{"content": reply}}}})
	}))
	t.Cleanup(server.Close)
	return server, &seen
}

func TestBaseURLReplacesUpstage(t *testing.T) {
	isolateLLM(t)
	server, seen := fakeEndpoint(t, "백필 작업이 늦다.")
	t.Setenv("WRITER_LLM_BASE_URL", server.URL+"/v1/")
	t.Setenv("WRITER_LLM_MODEL", "qwen")
	t.Setenv("UPSTAGE_API_KEY", "upstage-key")
	code, out, errOut := runLLM(t, proofread, "백필 작업이 늦어지고 있는 중이다.", nil)
	if code != 0 || out != "백필 작업이 늦다." {
		t.Fatalf("exit %d %q %s", code, out, errOut)
	}
	if len(*seen) == 0 {
		t.Fatal("사내 엔드포인트를 불러야 한다")
	}
	for _, r := range *seen {
		if r.path != "/v1/chat/completions" || r.auth != "" || r.model != "qwen" {
			t.Errorf("Upstage 키를 다른 호스트로 보내지 않는다: %+v", r)
		}
	}
}

func TestBaseURLSendsItsOwnKey(t *testing.T) {
	isolateLLM(t)
	server, seen := fakeEndpoint(t, "백필 작업이 늦다.")
	t.Setenv("WRITER_LLM_BASE_URL", server.URL+"/v1")
	t.Setenv("WRITER_LLM_MODEL", "qwen")
	t.Setenv("WRITER_LLM_API_KEY", "internal")
	if code, _, errOut := runLLM(t, proofread, "백필 작업이 늦다.", nil); code != 0 || (*seen)[0].auth != "Bearer internal" {
		t.Errorf("exit %d %+v %s", code, *seen, errOut)
	}
}

func TestBaseURLRequiresModel(t *testing.T) {
	isolateLLM(t)
	server, seen := fakeEndpoint(t, "")
	t.Setenv("WRITER_LLM_BASE_URL", server.URL)
	if code, _, errOut := runLLM(t, proofread, "본문이다.", nil); code != 2 || !strings.Contains(errOut, "WRITER_LLM_MODEL") || len(*seen) != 0 {
		t.Errorf("exit %d %s %+v", code, errOut, *seen)
	}
}

func TestSecretIsBlockedOnCustomEndpoint(t *testing.T) {
	isolateLLM(t)
	server, seen := fakeEndpoint(t, "")
	t.Setenv("WRITER_LLM_BASE_URL", server.URL)
	t.Setenv("WRITER_LLM_MODEL", "qwen")
	for _, command := range []llmRun{proofread, summarize} {
		if code, _, errOut := runLLM(t, command, "토큰은 glpat-abcdefghijklmnop 이다.", nil); code != 2 || !strings.Contains(errOut, "보내지 않는다") {
			t.Errorf("exit %d %s", code, errOut)
		}
	}
	if len(*seen) != 0 {
		t.Errorf("요청이 나갔다: %+v", *seen)
	}
}

func TestDefaultEndpointIsUpstage(t *testing.T) {
	isolateLLM(t)
	server, seen := fakeEndpoint(t, "백필 작업이 늦다.")
	saved := upstageAPI
	upstageAPI = server.URL + "/v1/chat/completions"
	t.Cleanup(func() { upstageAPI = saved })
	t.Setenv("UPSTAGE_API_KEY", "upstage-key")
	if code, _, errOut := runLLM(t, proofread, "백필 작업이 늦다.", nil); code != 0 {
		t.Fatalf("exit %d %s", code, errOut)
	}
	if r := (*seen)[0]; r.auth != "Bearer upstage-key" || r.model != upstageModel {
		t.Errorf("%+v", r)
	}
	if saved != "https://api.upstage.ai/v1/chat/completions" {
		t.Errorf("기본 엔드포인트가 바뀌었다: %s", saved)
	}
}

func TestSummaryUsesCustomEndpointWithoutKey(t *testing.T) {
	isolateLLM(t)
	server, seen := fakeEndpoint(t, "백필 작업이 늦다.")
	t.Setenv("WRITER_LLM_BASE_URL", server.URL+"/v1")
	t.Setenv("WRITER_LLM_MODEL", "qwen")
	code, out, errOut := runLLM(t, summarize, "백필 작업이 늦다. 원인은 쿼리다.", nil, "--lines", "1")
	if code != 0 || out != "백필 작업이 늦다." {
		t.Fatalf("exit %d %q %s", code, out, errOut)
	}
	for _, r := range *seen {
		if r.path != "/v1/chat/completions" || r.auth != "" {
			t.Errorf("%+v", r)
		}
	}
}

func TestHTTPErrorIsAToolError(t *testing.T) {
	isolateLLM(t)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		http.Error(w, "quota", http.StatusTooManyRequests)
	}))
	t.Cleanup(server.Close)
	t.Setenv("WRITER_LLM_BASE_URL", server.URL)
	t.Setenv("WRITER_LLM_MODEL", "qwen")
	if code, _, errOut := runLLM(t, proofread, "본문이다.", nil); code != 2 || !strings.Contains(errOut, "429") {
		t.Errorf("exit %d %s", code, errOut)
	}
}

func TestSubcommandsThroughRun(t *testing.T) {
	isolateLLM(t)
	for _, args := range [][]string{{"proofread", "--help"}, {"--rules", rulesPath, "summarize", "--help"}, {"--rules=" + rulesPath, "proofread", "-h"}} {
		if code, out, errOut := runArgs(t, "", args...); code != 0 || !strings.Contains(out, "Usage: check-writing") {
			t.Errorf("%v: exit %d %s%s", args, code, out, errOut)
		}
	}
	if code, _, errOut := runArgs(t, "", "--rules", rulesPath, "summarize", "--tone", "x"); code != 2 || !strings.Contains(errOut, "--tone") {
		t.Errorf("알 수 없는 옵션: exit %d %s", code, errOut)
	}
}

func readFileT(t *testing.T, path string) string {
	t.Helper()
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	return string(data)
}
