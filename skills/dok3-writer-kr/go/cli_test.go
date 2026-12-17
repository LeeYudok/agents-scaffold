package main

import (
	"bytes"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

// 명령행 동작과 bash 래퍼 (#115, #117, #329). 외부 API 는 부르지 않는다.

func runArgs(t *testing.T, stdin string, args ...string) (int, string, string) {
	t.Helper()
	var stdout, stderr bytes.Buffer
	code := run(args, strings.NewReader(stdin), &stdout, &stderr)
	return code, stdout.String(), stderr.String()
}

func TestStdinAndStrictWarningExitCodes(t *testing.T) {
	long := strings.Repeat("가", 61)
	cases := []struct {
		args  []string
		input string
		code  int
	}{
		{[]string{"-"}, "본문이다.", 0},
		{[]string{"-"}, "배포를 완료함.", 1},
		{[]string{"--chat", "-"}, "배포를 완료함.", 0},
		{[]string{"-"}, long, 0},
		{[]string{"--strict", "-"}, long, 1},
	}
	for _, c := range cases {
		code, out, errOut := runArgs(t, c.input, append([]string{"--rules", rulesPath}, c.args...)...)
		if code != c.code {
			t.Errorf("%v %q: exit %d, want %d (%s%s)", c.args, c.input, code, c.code, out, errOut)
		}
	}
	if _, out, _ := runArgs(t, long, "--rules", rulesPath, "--strict", "-"); !strings.Contains(out, "61자") || !strings.Contains(out, "(--strict)") {
		t.Errorf("--strict 출력: %s", out)
	}
}

func TestToolErrorsReturnTwo(t *testing.T) {
	dir := t.TempDir()
	for _, args := range [][]string{{}, {"--unknown"}, {"--max-len"}, {"--max-len", "-1", "-"},
		{filepath.Join(dir, "missing.md")}, {dir}} {
		code, _, errOut := runArgs(t, "", append([]string{"--rules", rulesPath}, args...)...)
		if code != 2 || !strings.HasPrefix(errOut, "check-writing: ") {
			t.Errorf("%v: exit %d, stderr %q", args, code, errOut)
		}
	}
}

func TestRuleFileIsReadAtRuntimeAndInvalidRegexIsAnError(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "rules.md")
	check := func(table string) (int, string, string) {
		if err := os.WriteFile(path, []byte(table), 0o644); err != nil {
			t.Fatal(err)
		}
		return runArgs(t, "foo", "--rules", path, "-")
	}
	if code, out, errOut := check("## 시험\n| 금지 | 대체 | 검사 |\n|---|---|---|\n| foo | bar | `foo` |\n"); code != 1 || !strings.Contains(out, "foo → bar") {
		t.Errorf("규칙 파일을 실행할 때 읽어야 한다: exit %d %s%s", code, out, errOut)
	}
	if code, _, errOut := check("## 시험\n| foo | bar | `(?` |\n"); code != 2 || !strings.Contains(errOut, "정규식") {
		t.Errorf("잘못된 정규식: exit %d %s", code, errOut)
	}
	if code, _, _ := check("# no rules\n"); code != 2 {
		t.Errorf("규칙이 없는 파일: exit %d", code)
	}
	if code, _, errOut := check("## 시험\n| foo | bar | `fo(?!x)o` |\n"); code != 2 || !strings.Contains(errOut, "맨 앞") {
		t.Errorf("전후방 탐색 위치 제약을 안내해야 한다: exit %d %s", code, errOut)
	}
}

func TestMultifileJSONAndUnicodeLineNumbers(t *testing.T) {
	dir := t.TempDir()
	first := writeFile(t, dir, "문서 하나.md", "본문이다.\n배포를 완료함.\n")
	second := writeFile(t, dir, "문서 둘.md", strings.Repeat("가", 61))
	code, out, errOut := runArgs(t, "", "--rules", rulesPath, "--json", first, second)
	if code != 1 {
		t.Fatalf("exit %d %s", code, errOut)
	}
	var data struct {
		Files []struct {
			Path     string    `json:"path"`
			Findings []Finding `json:"findings"`
		} `json:"files"`
		Errors   int `json:"errors"`
		Warnings int `json:"warnings"`
	}
	if err := json.Unmarshal([]byte(out), &data); err != nil {
		t.Fatal(err)
	}
	if data.Errors != 1 || data.Warnings != 1 || data.Files[0].Findings[0].Line != 2 || data.Files[1].Findings[0].Match != "61자" {
		t.Errorf("JSON 결과: %s", out)
	}
}

// buildChecker 는 이 폴더의 검사기를 임시 폴더에 빌드한다. go 가 PATH 에 없으면 건너뛴다.
func buildChecker(t *testing.T) string {
	t.Helper()
	gobin, err := exec.LookPath("go")
	if err != nil {
		t.Skip("go 가 PATH 에 없다")
	}
	binary := filepath.Join(t.TempDir(), "check-writing")
	build := exec.Command(gobin, "build", "-o", binary, ".")
	build.Env = append(os.Environ(), "CGO_ENABLED=0", "GOWORK=off")
	if out, err := build.CombinedOutput(); err != nil {
		t.Fatalf("go build: %v\n%s", err, out)
	}
	return binary
}

func launcher(t *testing.T, env []string, stdin string, args ...string) (int, string) {
	t.Helper()
	if _, err := exec.LookPath("bash"); err != nil {
		t.Skip("bash 가 없다")
	}
	cmd := exec.Command("bash", append([]string{filepath.Join(skillRoot, "scripts", "check-writing")}, args...)...)
	cmd.Env = env
	cmd.Stdin = strings.NewReader(stdin)
	out, err := cmd.CombinedOutput()
	if exit, ok := err.(*exec.ExitError); ok {
		return exit.ExitCode(), string(out)
	} else if err != nil {
		t.Fatal(err)
	}
	return 0, string(out)
}

// CHECK_WRITING_BIN 을 주면 Go 없이 래퍼가 그 바이너리를 부른다.
func TestLauncherUsesPrebuiltBinaryWithoutGo(t *testing.T) {
	binary := buildChecker(t)
	code, out := launcher(t, []string{"CHECK_WRITING_BIN=" + binary, "PATH=/usr/bin:/bin", "HOME=" + t.TempDir()}, "배포를 완료함.", "-")
	if code != 1 || !strings.Contains(out, "오류 1건") {
		t.Errorf("exit %d\n%s", code, out)
	}
}

// 래퍼가 처음 실행할 때 사용자 캐시에 빌드한다. macOS 기본 bash 3.2 에서도 돌아야 한다 (#329).
func TestLauncherBuildsIntoUserCache(t *testing.T) {
	gobin, err := exec.LookPath("go")
	if err != nil {
		t.Skip("go 가 PATH 에 없다")
	}
	// Go 빌드 캐시는 지금 것을 그대로 쓴다. HOME 을 바꾸면 기본 GOCACHE 도 바뀌어 표준 라이브러리부터 다시 빌드한다.
	gocache, err := exec.Command(gobin, "env", "GOCACHE").Output()
	if err != nil {
		t.Fatal(err)
	}
	cache := t.TempDir()
	env := []string{"PATH=" + filepath.Dir(gobin) + ":/usr/bin:/bin", "HOME=" + t.TempDir(), "XDG_CACHE_HOME=" + cache,
		"GOCACHE=" + strings.TrimSpace(string(gocache)), "GOPATH=" + filepath.Join(cache, "gopath")}
	code, out := launcher(t, env, "본문이다.", "-")
	if code != 0 || !strings.Contains(out, "오류 0건") {
		t.Fatalf("exit %d\n%s", code, out)
	}
	built, _ := filepath.Glob(filepath.Join(cache, "dok3-writer-kr", "go", "*", "*", "check-writing*"))
	if len(built) != 1 {
		t.Errorf("캐시에 바이너리가 하나 있어야 한다: %v", built)
	}
}
