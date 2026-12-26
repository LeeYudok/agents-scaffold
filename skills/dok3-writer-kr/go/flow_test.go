package main

import (
	"io/fs"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strings"
	"testing"
)

// 흐름 지도와 그 검증기 (#143, #331 에서 Python 테스트를 옮겼다). 지도에서 하나를 빼면 검증이 실패하는지 본다.

func realFlow(t *testing.T) *flowData {
	t.Helper()
	data, err := loadFlow(skillRoot)
	if err != nil {
		t.Fatal(err)
	}
	return data
}

func TestMapCoversTheWholeSkill(t *testing.T) {
	found, err := flowProblems(skillRoot)
	if err != nil || len(found) > 0 {
		t.Errorf("%v\n%s", err, strings.Join(found, "\n"))
	}
}

func TestThreeFlowsStartAndEnd(t *testing.T) {
	data := realFlow(t)
	var starts, ends []string
	for _, fid := range data.flows.ordered() {
		starts = append(starts, data.flows.sub(fid).str("start"))
	}
	for _, nid := range data.nodes.ordered() {
		if data.nodes.sub(nid).str("kind") == "end" {
			ends = append(ends, nid)
		}
	}
	if !slices.Equal(starts, []string{"intake", "m-what", "e-prompts"}) || !slices.Equal(ends, []string{"deliver", "m-done", "e-done"}) {
		t.Errorf("starts %v ends %v", starts, ends)
	}
}

// 쓰기·고치기·요약 어느 길로 가도 검사기와 점검표를 거쳐야 끝난다.
func TestEveryWorkPathPassesTheCheckerAndAChecklist(t *testing.T) {
	data := realFlow(t)
	for start, gates := range map[string][]string{
		"w-reader": {"check", "checklist"},
		"r-check":  {"check", "checklist"},
		"s-kind":   {"s-source", "s-numbers", "s-checklist"},
	} {
		for _, gate := range gates {
			without := flowReach([]string{start}, func(n string) []string {
				if n == gate {
					return nil
				}
				return data.nextNodes(n)
			})
			if without["deliver"] {
				t.Errorf("%s 에서 %s 를 거치지 않고 끝나는 길이 있다", start, gate)
			}
		}
	}
}

func TestParserReadsMapsListsAndQuotes(t *testing.T) {
	value, err := parseYAML("a:\n  b: [x, \"y, z\"]\n  \"0\": 영\nc:\n  - to: d\n    when: 조건\n  - \"e: f\"\n")
	if err != nil {
		t.Fatal(err)
	}
	top := value.(*yamlMap)
	a, c := top.sub("a"), top.get("c").([]any)
	if !slices.Equal(top.ordered(), []string{"a", "c"}) || !slices.Equal(a.ordered(), []string{"b", "0"}) ||
		!slices.Equal(a.strs("b"), []string{"x", "y, z"}) || a.str("0") != "영" {
		t.Errorf("a: %+v", a)
	}
	if len(c) != 2 || c[0].(*yamlMap).str("to") != "d" || c[0].(*yamlMap).str("when") != "조건" || c[1] != "e: f" {
		t.Errorf("c: %+v", c)
	}
}

func TestValuesThatYAMLReadsDifferentlyAreErrors(t *testing.T) {
	for _, text := range []string{"a: b #주석", "a: true", "a: `x`", "a: x\na: y", "a:\n\tb: c", "a:\n    b: c\n  d: e", "", "a:"} {
		if _, err := parseYAML(text); err == nil {
			t.Errorf("%q 는 오류여야 한다", text)
		}
	}
}

// 윈도우에서 체크아웃하면 줄 끝이 \r\n 이다. 같은 값으로 읽어야 한다.
func TestParserIgnoresCRLF(t *testing.T) {
	text := "a:\n  b: [x, y]\n  c: 값\n"
	unix, err1 := parseYAML(text)
	windows, err2 := parseYAML(strings.ReplaceAll(text, "\n", "\r\n"))
	if err1 != nil || err2 != nil || !reflect.DeepEqual(unix, windows) {
		t.Errorf("%v %v", err1, err2)
	}
}

func TestHeadingsInsideCodeBlocksAreNotSections(t *testing.T) {
	sections := skillHeadings(readSkillFile(t, "SKILL.md"), 2, 3)
	if sections.has("배경") || !sections.has("예외") {
		t.Errorf("%v", sections.titles)
	}
}

// skillCopy 는 스킬 사본을 만든다. 한 군데를 바꾸고 검증이 그 누락을 짚는지 본다.
type skillCopy struct {
	t    *testing.T
	root string
}

func newSkillCopy(t *testing.T) *skillCopy {
	t.Helper()
	root := filepath.Join(t.TempDir(), "skill")
	err := filepath.WalkDir(skillRoot, func(path string, entry fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		rel, _ := filepath.Rel(skillRoot, path)
		if rel != "." && (strings.HasPrefix(entry.Name(), ".") || entry.Name() == "__pycache__") {
			if entry.IsDir() {
				return filepath.SkipDir
			}
			return nil
		}
		target := filepath.Join(root, rel)
		if entry.IsDir() {
			return os.MkdirAll(target, 0o755)
		}
		data, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		return os.WriteFile(target, data, 0o644)
	})
	if err != nil {
		t.Fatal(err)
	}
	return &skillCopy{t, root}
}

func (c *skillCopy) edit(rel, old, new string) {
	c.t.Helper()
	path := filepath.Join(c.root, rel)
	data, err := os.ReadFile(path)
	if err != nil || !strings.Contains(string(data), old) {
		c.t.Fatalf("%s 에 %q 가 없다 (%v)", rel, old, err)
	}
	if err := os.WriteFile(path, []byte(strings.Replace(string(data), old, new, 1)), 0o644); err != nil {
		c.t.Fatal(err)
	}
}

func (c *skillCopy) found() string {
	c.t.Helper()
	found, err := flowProblems(c.root)
	if err != nil {
		c.t.Fatal(err)
	}
	return strings.Join(found, "\n")
}

func (c *skillCopy) expect(want string) {
	c.t.Helper()
	if got := c.found(); !strings.Contains(got, want) {
		c.t.Errorf("%q 가 없다:\n%s", want, got)
	}
}

func TestCopyIsClean(t *testing.T) {
	if got := newSkillCopy(t).found(); got != "" {
		t.Error(got)
	}
}

func TestNewScriptOptionMustBeOnTheMap(t *testing.T) {
	c := newSkillCopy(t)
	c.edit("go/summarize.go", `case arg == "--chat":`, "case arg == \"--tone\":\n\t\tcase arg == \"--chat\":")
	c.expect("tools.summarize: 지도에 없는 옵션: --tone")
}

func TestNewCheckerOptionMustBeOnTheMap(t *testing.T) {
	c := newSkillCopy(t)
	c.edit("go/main.go", `case arg == "--chat":`, "case arg == \"--quiet\":\n\t\tcase arg == \"--chat\":")
	c.expect("tools.check-writing: 지도에 없는 옵션: --quiet")
}

func TestNewEnvironmentVariableMustBeOnTheMap(t *testing.T) {
	c := newSkillCopy(t)
	c.edit("go/llm.go", `os.Getenv("UPSTAGE_API_KEY")`, `os.Getenv("WRITER_LLM_TIMEOUT") + os.Getenv("UPSTAGE_API_KEY")`)
	c.expect("tools.proofread: 지도에 없는 환경변수: WRITER_LLM_TIMEOUT")
}

func TestRemovedOptionMustLeaveTheMap(t *testing.T) {
	c := newSkillCopy(t)
	c.edit("references/flow.yaml", "      --seed: --blind 의 섞는 순서\n", "      --seed: --blind 의 섞는 순서\n      --rounds: 반복 횟수\n")
	c.expect("tools.score-writing-tasks: 스크립트에 없는 옵션: --rounds")
}

func TestNewGoFileMustBelongToOneTool(t *testing.T) {
	c := newSkillCopy(t)
	writeFile(t, c.root, "go/extra.go", "package main\n")
	c.expect("tools: 어느 도구의 source 에도 없는 Go 파일: go/extra.go")
	c.edit("references/flow.yaml", "    source: [go/summarize.go]\n", "    source: [go/summarize.go, go/extra.go, go/llm.go]\n")
	c.expect("tools: 여러 도구의 source 에 있는 Go 파일: go/llm.go (proofread, summarize)")
}

func TestNewSkillSectionMustBelongToAStep(t *testing.T) {
	c := newSkillCopy(t)
	c.edit("SKILL.md", "## 예외\n", "## 번역할 때\n\n- 원문의 문단을 지킨다.\n\n## 예외\n")
	c.expect("SKILL.md 의 절이 어느 단계에도 없다: 번역할 때")
}

func TestNewFileMustBeOnTheMap(t *testing.T) {
	c := newSkillCopy(t)
	writeFile(t, c.root, "scripts/translate.sh", "echo\n")
	c.expect("files: 지도에 없는 파일: scripts/translate.sh")
}

func TestMappedFileMustExistAndBeUsed(t *testing.T) {
	c := newSkillCopy(t)
	if err := os.Remove(filepath.Join(c.root, "references", "profiles", "README.md")); err != nil {
		t.Fatal(err)
	}
	c.expect("files: 없는 파일이다: references/profiles/README.md")
}

func TestStepWithoutAWayOutOrIn(t *testing.T) {
	c := newSkillCopy(t)
	c.edit("references/flow.yaml", "      - to: w-evidence\n", "      - to: w-format\n")
	c.expect("w-evidence: 어느 시작에서도 닿지 않는다")
	c.edit("references/flow.yaml", "      - to: w-format\n", "      - to: nowhere\n")
	c.expect("w-reader: 없는 단계로 간다: nowhere")
}

func TestBranchNeedsAConditionAndGateNeedsAPassRule(t *testing.T) {
	c := newSkillCopy(t)
	c.edit("references/flow.yaml", "      - to: w-reader\n        when: 새로 쓴다\n", "      - to: w-reader\n")
	c.edit("references/flow.yaml", "    pass: 점검표의 모든 항목이 예다\n", "")
	c.expect("route: 갈림인데 w-reader 로 가는 조건(when)이 없다")
	c.expect("checklist: 관문에 통과 조건(pass)이 없다")
}

func TestRenamedRuleSectionMustBeFixedOnTheMap(t *testing.T) {
	c := newSkillCopy(t)
	c.edit("references/banned-expressions.md", "## 겹말\n", "## 겹친 말\n")
	c.expect("modes.sections 가 금지 표현 파일의 절 제목과 다르다")
}

func TestProseSectionsFollowTheEngine(t *testing.T) {
	c := newSkillCopy(t)
	c.edit("go/engine.go", `"피동형", "중복 수식"`, `"피동형", "겹말", "중복 수식"`)
	c.expect("modes.prose_only 가 Go 엔진의 proseSections 와 다르다")
}

func TestFlowMdMustBeRegenerated(t *testing.T) {
	c := newSkillCopy(t)
	c.edit("references/flow.yaml", "title: 근거를 모은다", "title: 근거를 확인한다")
	c.expect("references/flow.md 가 지도와 다르다")
	code, out, errOut := runArgs(t, "", "--rules", filepath.Join(c.root, "references", "banned-expressions.md"), "flow", "--write")
	if code != 0 || !strings.Contains(out, "흐름 지도: 문제 0건") || c.found() != "" {
		t.Errorf("exit %d\n%s%s", code, out, errOut)
	}
}

func TestAddedChecklistItemShowsInFlowMd(t *testing.T) {
	c := newSkillCopy(t)
	c.edit("SKILL.md", "- [ ] 소리 내어 읽어도 막히지 않는다.\n", "- [ ] 소리 내어 읽어도 막히지 않는다.\n- [ ] 제목이 결론이다.\n")
	c.expect("references/flow.md 가 지도와 다르다")
	data, err := loadFlow(c.root)
	if err != nil || !strings.Contains(renderFlow(data, c.root), "검수 점검표 (11항목)") {
		t.Errorf("점검 항목 수가 flow.md 에 나와야 한다 (%v)", err)
	}
}

func TestFlowCheckPassesAndUnreadableMapIsAToolError(t *testing.T) {
	if code, out, errOut := runArgs(t, "", "--rules", rulesPath, "flow", "--check"); code != 0 || !strings.Contains(out, "흐름 지도: 문제 0건") {
		t.Errorf("exit %d\n%s%s", code, out, errOut)
	}
	empty := filepath.Join(t.TempDir(), "skill", "references", "banned-expressions.md")
	if code, _, errOut := runArgs(t, "", "--rules", empty, "flow"); code != 2 || !strings.Contains(errOut, "파일이 없다") {
		t.Errorf("exit %d %s", code, errOut)
	}
	if code, _, errOut := runArgs(t, "", "--rules", rulesPath, "flow", "--fix"); code != 2 || !strings.Contains(errOut, "--fix") {
		t.Errorf("exit %d %s", code, errOut)
	}
}
