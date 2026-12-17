package main

import (
	"encoding/json"
	"go/ast"
	"go/parser"
	"go/token"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

// 스킬 문서(SKILL.md·금지 표현 표·claims.json)와 검사기가 서로 맞는지 본다 (#331).

const skillRoot = ".."

func readSkillFile(t *testing.T, rel string) string {
	t.Helper()
	data, err := os.ReadFile(filepath.Join(skillRoot, rel))
	if err != nil {
		t.Fatal(err)
	}
	return string(data)
}

// errorsOf 는 오류 수준의 결과만 모은다.
func errorsOf(engine *Engine, text string, chat bool) []Finding {
	var out []Finding
	for _, f := range engine.check(text, CheckMode{Chat: chat, MaxLen: 60}) {
		if f.Level == levelError {
			out = append(out, f)
		}
	}
	return out
}

// skillExamples 는 SKILL.md 에서 `<label>:` 줄 다음에 오는 첫 인용문 한 줄씩을 모은다.
func skillExamples(t *testing.T, label string) []string {
	t.Helper()
	lines := strings.Split(readSkillFile(t, "SKILL.md"), "\n")
	var out []string
	for i, line := range lines {
		stripped := strings.TrimSpace(line)
		if !strings.HasPrefix(stripped, label) || !strings.HasSuffix(stripped, ":") {
			continue
		}
		j := i + 1
		for j < len(lines) && !strings.HasPrefix(lines[j], ">") {
			j++
		}
		if j < len(lines) {
			out = append(out, strings.TrimSpace(strings.TrimLeft(lines[j], "> ")))
		}
	}
	return out
}

// skillBlock 은 SKILL.md 에서 `<label>:` 다음 인용 블록 전체를 '> ' 를 떼어 돌려준다.
func skillBlock(t *testing.T, label string) string {
	t.Helper()
	lines := strings.Split(readSkillFile(t, "SKILL.md"), "\n")
	for i, line := range lines {
		if strings.TrimSpace(line) != label+":" {
			continue
		}
		j := i + 1
		for j < len(lines) && !strings.HasPrefix(lines[j], ">") {
			j++
		}
		var out []string
		for ; j < len(lines) && strings.HasPrefix(lines[j], ">"); j++ {
			out = append(out, strings.TrimLeft(lines[j][1:], " "))
		}
		return strings.Join(out, "\n")
	}
	t.Fatalf("SKILL.md 에 %q 예시가 없다", label)
	return ""
}

func TestRulesLoadAndCompile(t *testing.T) {
	specs, err := loadRules(rulesPath)
	if err != nil {
		t.Fatal(err)
	}
	if len(specs) < 40 {
		t.Fatalf("규칙이 %d개뿐이다", len(specs))
	}
	if _, err := compileRules(specs); err != nil {
		t.Fatal(err)
	}
}

func TestEveryRowHasCheckColumn(t *testing.T) {
	for _, line := range strings.Split(readSkillFile(t, "references/banned-expressions.md"), "\n") {
		if !strings.HasPrefix(line, "|") || strings.Trim(line, "|- \t") == "" {
			continue
		}
		if cells := splitRow(line); len(cells) != 3 {
			t.Errorf("금지 | 대체 | 검사 세 칸이어야 한다: %s", line)
		}
	}
}

func TestEscapedPipeIsAlternation(t *testing.T) {
	got := splitRow(`| a | b | ` + "`x\\|y`" + ` |`)
	if len(got) != 3 || got[2] != "`x|y`" {
		t.Errorf("splitRow = %q", got)
	}
}

func TestBadDocumentExamplesFail(t *testing.T) {
	engine := testEngine(t)
	bad := append(skillExamples(t, "나쁜 이슈 문장"), skillExamples(t, "나쁜 공지 문장")...)
	if len(bad) != 2 {
		t.Fatalf("나쁜 예문이 2개여야 한다: %q", bad)
	}
	for _, text := range bad {
		if len(errorsOf(engine, text, false)) == 0 {
			t.Errorf("나쁜 예문이 통과했다: %s", text)
		}
	}
}

func TestFixedExamplesPass(t *testing.T) {
	engine := testEngine(t)
	fixed := skillExamples(t, "고친 문장")
	if len(fixed) != 2 {
		t.Fatalf("고친 예문이 2개여야 한다: %q", fixed)
	}
	for _, text := range fixed {
		if got := errorsOf(engine, text, false); len(got) != 0 {
			t.Errorf("%s: %+v", text, got)
		}
	}
}

func TestChatExamples(t *testing.T) {
	engine := testEngine(t)
	if len(errorsOf(engine, skillExamples(t, "나쁜 채팅")[0], true)) == 0 {
		t.Error("격식체가 샌 채팅 예문을 잡아야 한다")
	}
	if got := errorsOf(engine, skillExamples(t, "고친 채팅")[0], true); len(got) != 0 {
		t.Errorf("고친 채팅은 통과해야 한다: %+v", got)
	}
}

// SKILL.md 요약 예시: 나쁜 요약은 원문 대조에 걸리고, 고친 요약은 오류·경고 없이 통과한다 (#118).
func summaryFindings(t *testing.T, label string) []Finding {
	t.Helper()
	summary := skillBlock(t, label)
	return withSummaryChecks(testEngine(t).check(summary, plain), summary, newSourceFacts(skillBlock(t, "요약 원문")), 3)
}

func TestBadSummaryIsCaughtAgainstSource(t *testing.T) {
	levels := map[string]map[string]bool{levelError: {}, levelWarning: {}}
	for _, f := range summaryFindings(t, "나쁜 요약 (세 줄)") {
		if levels[f.Level] != nil {
			levels[f.Level][f.Match] = true
		}
	}
	for level, want := range map[string][]string{levelError: {"2026-11-15", "#419", "완벽하게"}, levelWarning: {"61", "5", "10"}} {
		for _, match := range want {
			if !levels[level][match] {
				t.Errorf("%s %q 를 잡아야 한다: %v", level, match, levels)
			}
		}
	}
}

func TestFixedSummaryPassesAgainstSource(t *testing.T) {
	if got := summaryFindings(t, "고친 요약 (세 줄)"); len(got) != 0 {
		t.Errorf("고친 요약은 통과해야 한다: %+v", got)
	}
}

// 스킬 자신의 문서가 자기 규칙을 지킨다.
func TestSkillDocsPass(t *testing.T) {
	engine := testEngine(t)
	for _, rel := range []string{"SKILL.md", "references/banned-expressions.md", "references/tools.md"} {
		if got := errorsOf(engine, readSkillFile(t, rel), false); len(got) != 0 {
			t.Errorf("%s: %+v", rel, got)
		}
	}
}

// claims.json 의 단언은 문서에 글자 그대로 있고, 가리키는 테스트가 실제로 있어야 한다.
// 테스트는 스킬 폴더 기준 경로와 이름을 `go/docs_test.go::TestName` 처럼 적는다.
func TestClaimsAreDocumentedAndHaveTests(t *testing.T) {
	var file struct {
		Claims []struct {
			ID   string `json:"id"`
			Kind string `json:"kind"`
			Rule string `json:"rule"`
			Test string `json:"test"`
		} `json:"claims"`
	}
	if err := json.Unmarshal([]byte(readSkillFile(t, "tests/claims.json")), &file); err != nil {
		t.Fatal(err)
	}
	if len(file.Claims) == 0 {
		t.Fatal("단언이 없다")
	}
	docs := readSkillFile(t, "SKILL.md")
	references, _ := filepath.Glob(filepath.Join(skillRoot, "references", "*.md"))
	profiles, _ := filepath.Glob(filepath.Join(skillRoot, "references", "profiles", "*.md"))
	for _, path := range append(references, profiles...) {
		data, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		docs += "\n" + string(data)
	}
	id := regexp.MustCompile(`^[A-Z0-9]+(?:-[A-Z0-9]+)*$`)
	seen := map[string]bool{}
	for _, claim := range file.Claims {
		if !id.MatchString(claim.ID) || seen[claim.ID] {
			t.Errorf("id 가 형식에 맞지 않거나 겹친다: %q", claim.ID)
		}
		seen[claim.ID] = true
		if claim.Kind == "" || !strings.Contains(docs, claim.Rule) {
			t.Errorf("%s: 문서에 없는 단언이다: %q", claim.ID, claim.Rule)
		}
		path, name, ok := strings.Cut(claim.Test, "::")
		if !ok || !testExists(t, filepath.Join(skillRoot, path), name) {
			t.Errorf("%s: 없는 테스트를 가리킨다: %s", claim.ID, claim.Test)
		}
	}
}

// testExists 는 Go 테스트 파일에 그 이름의 Test 함수가 있는지 본다.
func testExists(t *testing.T, path, name string) bool {
	t.Helper()
	if !strings.HasSuffix(path, "_test.go") || !strings.HasPrefix(name, "Test") {
		return false
	}
	file, err := parser.ParseFile(token.NewFileSet(), path, nil, 0)
	if err != nil {
		return false
	}
	for _, decl := range file.Decls {
		if fn, ok := decl.(*ast.FuncDecl); ok && fn.Recv == nil && fn.Name.Name == name {
			return true
		}
	}
	return false
}
