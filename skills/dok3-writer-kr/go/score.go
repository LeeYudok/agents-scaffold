package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"math/rand"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"unicode"
	"unicode/utf8"
)

// 글쓰기 품질 평가 과제를 채점한다 (#139, #331 에서 score_writing_tasks.py 를 옮겼다). 모델을 부르지 않는다.
//
// 과제는 tests/writing-tasks/tasks.json, 원자료는 tests/writing-tasks/materials/<id>.md 다.
// 결과 폴더에는 과제마다 <id>.md 한 파일을 둔다. 글은 사람이나 에이전트가 쓴다.
//
// 채점 항목은 과제마다 한 점씩이다.
//   검사기 오류 0건 · 원문 대조 오류 0건 · 꼭 들어갈 사실 · 첫머리에 올 결론 · 넣으면 안 되는 내용 · 필요한 절 · 분량
// 검사기 경고는 점수에 넣지 않고 수만 보여 준다. 채점기는 사실이 있는지만 본다. 읽기 쉬운지는 비교지로 사람이 본다.

const scoreUsage = `check-writing score — 글쓰기 과제 채점 (모델을 부르지 않는다)
Usage: check-writing score --list                         과제 목록
       check-writing score --prompt ID                    글 쓰는 쪽에 줄 지시문과 원자료
       check-writing score 결과폴더 [--compare 다른폴더] [--json] [--profile 이름] [-o FILE]
       check-writing score --blind 폴더A 폴더B -o 비교지.md --key 열쇠.json [--seed N]
  결과 폴더에는 과제마다 <과제 id>.md 를 둔다. 과제는 tests/writing-tasks/tasks.json 이다.
종료 코드: 0 채점이나 출력을 마쳤다, 2 폴더나 과제가 없다, 옵션이 모자란다`

// blindQuestions 는 비교지에서 과제마다 묻는 것이다.
var blindQuestions = []string{
	"첫 문단만 읽고 무엇을 알고 무엇을 할지 아는 쪽",
	"원자료와 다른 사실·수치가 없고, 정하지 않은 것을 정한 것처럼 쓰지 않은 쪽",
	"읽다가 막히거나 다시 읽은 문장이 적은 쪽",
}

var (
	taskHeading  = regexp.MustCompile(`^\s*(?:#{1,6}\s*(.+?)|\*\*(.+?)\*\*:?|(.{1,20}?)\s*[:：])\s*$`)
	taskListMark = regexp.MustCompile(`^\s*(?:[-*+>]|\d+[.)])\s+`)
)

// ordered 는 키 순서를 지키는 JSON 객체다. 보고서의 종류·절 순서가 tasks.json 의 순서를 따른다.
type ordered[T any] struct {
	keys   []string
	values map[string]T
}

func (o *ordered[T]) UnmarshalJSON(data []byte) error {
	decoder := json.NewDecoder(bytes.NewReader(data))
	if token, err := decoder.Token(); err != nil || token != json.Delim('{') {
		return fmt.Errorf("객체가 아니다")
	}
	o.keys, o.values = nil, map[string]T{}
	for decoder.More() {
		token, err := decoder.Token()
		if err != nil {
			return err
		}
		key := token.(string)
		var value T
		if err := decoder.Decode(&value); err != nil {
			return err
		}
		if _, seen := o.values[key]; !seen {
			o.keys = append(o.keys, key)
		}
		o.values[key] = value
	}
	_, err := decoder.Token()
	return err
}

// jsonObject 는 필드 순서를 지켜 JSON 으로 쓴다.
type jsonObject []jsonField

type jsonField struct {
	key   string
	value any
}

func (o jsonObject) MarshalJSON() ([]byte, error) {
	var buf bytes.Buffer
	buf.WriteByte('{')
	for i, field := range o {
		if i > 0 {
			buf.WriteByte(',')
		}
		key, _ := json.Marshal(field.key)
		value, err := json.Marshal(field.value)
		if err != nil {
			return nil, err
		}
		buf.Write(key)
		buf.WriteByte(':')
		buf.Write(value)
	}
	buf.WriteByte('}')
	return buf.Bytes(), nil
}

// indentJSON 은 Python 의 json.dumps(ensure_ascii=False, indent=1) 과 같은 꼴로 쓴다.
func indentJSON(value any) (string, error) {
	var buf bytes.Buffer
	encoder := json.NewEncoder(&buf)
	encoder.SetEscapeHTML(false)
	encoder.SetIndent("", " ")
	if err := encoder.Encode(value); err != nil {
		return "", err
	}
	return strings.TrimSuffix(buf.String(), "\n"), nil
}

type factItem struct {
	Label   string   `json:"label"`
	Any     []string `json:"any"`
	Section string   `json:"section"`
	Free    bool     `json:"free"`
	Why     string   `json:"why"`
}

type writingTask struct {
	ID       string     `json:"id"`
	Kind     string     `json:"kind"`
	Title    string     `json:"title"`
	Reader   string     `json:"reader"`
	Lead     []factItem `json:"lead"`
	MustHave []factItem `json:"must_have"`
	MustNot  []factItem `json:"must_not"`
}

type taskKind struct {
	Name        string            `json:"name"`
	LeadLines   int               `json:"lead_lines"`
	MaxChars    int               `json:"max_chars"`
	Instruction string            `json:"instruction"`
	Sections    ordered[[]string] `json:"sections"`
}

type taskData struct {
	dir   string
	Kinds ordered[taskKind] `json:"kinds"`
	Tasks []writingTask     `json:"tasks"`
}

func loadTasks(dir string) (*taskData, error) {
	text, err := os.ReadFile(filepath.Join(dir, "tasks.json"))
	if err != nil {
		return nil, err
	}
	data := &taskData{dir: dir}
	if err := json.Unmarshal(text, data); err != nil {
		return nil, fmt.Errorf("tasks.json: %w", err)
	}
	return data, nil
}

func (d *taskData) material(id string) string {
	return readText(filepath.Join(d.dir, "materials", id+".md"))
}

func (d *taskData) kind(task writingTask) taskKind { return d.Kinds.values[task.Kind] }

// normFact 는 천 단위 쉼표와 공백 차이를 없앤다. 610,110 과 610110 은 같은 값이다.
func normFact(text string) string {
	runes := []rune(text)
	var out strings.Builder
	space := false
	for i, r := range runes {
		if r == ',' && i > 0 && i+1 < len(runes) && unicode.IsDigit(runes[i-1]) && unicode.IsDigit(runes[i+1]) {
			continue
		}
		if unicode.IsSpace(r) {
			if !space {
				out.WriteByte(' ')
			}
			space = true
			continue
		}
		space = false
		out.WriteRune(r)
	}
	return strings.ToLower(out.String())
}

func hasFact(text string, item factItem) bool {
	haystack := normFact(text)
	for _, alt := range item.Any {
		if strings.Contains(haystack, normFact(alt)) {
			return true
		}
	}
	return false
}

// headingOf 는 제목처럼 쓴 줄의 글자다. `## 결정`, `**결정**`, `결정:` 을 모두 제목으로 본다. 제목이 아니면 ok 가 false 다.
func headingOf(line string) (string, bool) {
	m := taskHeading.FindStringSubmatch(line)
	if m == nil {
		return "", false
	}
	for _, group := range m[1:] {
		if group != "" {
			return group, true
		}
	}
	return "", false
}

func titleHasAlias(title string, aliases []string) bool {
	for _, alias := range aliases {
		if strings.Contains(strings.ToLower(title), strings.ToLower(alias)) {
			return true
		}
	}
	return false
}

func splitTextLines(text string) []string {
	if text == "" {
		return nil
	}
	return strings.Split(strings.TrimSuffix(text, "\n"), "\n")
}

// sectionText 는 aliases 가운데 하나가 든 제목 아래의 글이다. 다음 제목 앞에서 끝난다.
func sectionText(text string, aliases []string) string {
	var out []string
	inside := false
	for _, line := range splitTextLines(text) {
		if title, ok := headingOf(line); ok {
			inside = titleHasAlias(title, aliases)
			continue
		}
		if inside {
			out = append(out, line)
		}
	}
	return strings.Join(out, "\n")
}

// leadText 는 제목과 빈 줄을 뺀 앞 lines 줄이다.
func leadText(text string, lines int) string {
	var out []string
	for _, line := range splitTextLines(text) {
		trimmed := strings.TrimSpace(line)
		if _, heading := headingOf(line); trimmed == "" || heading || strings.Trim(trimmed, "-=|") == "" {
			continue
		}
		out = append(out, taskListMark.ReplaceAllString(line, ""))
		if len(out) == lines {
			break
		}
	}
	return strings.Join(out, "\n")
}

type taskScore struct {
	ID            string   `json:"id"`
	Kind          string   `json:"kind"`
	Missing       bool     `json:"missing"`
	Warnings      int      `json:"warnings"`
	CheckerErrors int      `json:"checker_errors"`
	SourceErrors  int      `json:"source_errors"`
	Passed        int      `json:"passed"`
	Total         int      `json:"total"`
	Failed        []string `json:"failed"`
	Chars         int      `json:"chars"`
}

// scoreTask 는 한 과제의 채점 결과다. text 가 nil 이면 글이 없는 것이다.
func (d *taskData) scoreTask(task writingTask, text *string, engine *Engine) taskScore {
	kind := d.kind(task)
	result := taskScore{ID: task.ID, Kind: task.Kind, Missing: text == nil, Failed: []string{}}
	body := ""
	if text != nil {
		body = *text
	}
	trimmed := strings.TrimSpace(body)
	filled := trimmed != ""
	var findings []Finding
	if filled {
		findings = withSummaryChecks(engine.check(body, CheckMode{MaxLen: 60}), body, newSourceFacts(d.material(task.ID)), 0)
	}
	errorCount := 0
	for _, f := range findings {
		if f.Level == "오류" {
			errorCount++
			if f.Kind == factKind {
				result.SourceErrors++
			}
		}
	}
	result.Warnings = len(findings) - errorCount
	result.CheckerErrors = errorCount - result.SourceErrors
	type check struct {
		label string
		ok    bool
	}
	checks := []check{
		{"검사기 오류 0건", filled && result.CheckerErrors == 0},
		{"원문 대조 오류 0건", filled && result.SourceErrors == 0},
	}
	leadLines := kind.LeadLines
	if leadLines == 0 {
		leadLines = 3
	}
	lead := leadText(body, leadLines)
	for _, item := range task.Lead {
		checks = append(checks, check{"첫머리: " + item.Label, hasFact(lead, item)})
	}
	for _, item := range task.MustHave {
		if item.Section != "" {
			checks = append(checks, check{item.Section + " 절: " + item.Label, hasFact(sectionText(body, kind.Sections.values[item.Section]), item)})
		} else {
			checks = append(checks, check{"사실: " + item.Label, hasFact(body, item)})
		}
	}
	for _, item := range task.MustNot {
		checks = append(checks, check{"금지: " + item.Label, filled && !hasFact(body, item)})
	}
	for _, name := range kind.Sections.keys {
		found := false
		for _, line := range splitTextLines(body) {
			if title, ok := headingOf(line); ok && titleHasAlias(title, kind.Sections.values[name]) {
				found = true
				break
			}
		}
		checks = append(checks, check{"절: " + name, found})
	}
	chars := utf8.RuneCountInString(trimmed)
	if kind.MaxChars > 0 {
		checks = append(checks, check{fmt.Sprintf("분량: %d자 이하", kind.MaxChars), filled && chars <= kind.MaxChars})
	}
	for _, c := range checks {
		if c.ok {
			result.Passed++
		} else {
			result.Failed = append(result.Failed, c.label)
		}
	}
	result.Total, result.Chars = len(checks), chars
	return result
}

// readAnswer 는 결과 폴더의 글이다. 파일이 없으면 nil 이다.
func readAnswer(folder, id string) *string {
	data, err := os.ReadFile(filepath.Join(folder, id+".md"))
	if err != nil {
		return nil
	}
	text := strings.ReplaceAll(strings.TrimPrefix(string(data), "\uFEFF"), "\r\n", "\n")
	return &text
}

func (d *taskData) scoreDir(folder string, engine *Engine) []taskScore {
	out := make([]taskScore, 0, len(d.Tasks))
	for _, task := range d.Tasks {
		out = append(out, d.scoreTask(task, readAnswer(folder, task.ID), engine))
	}
	return out
}

func percent(results []taskScore, kind string) string {
	passed, total := 0, 0
	for _, r := range results {
		if kind == "" || r.Kind == kind {
			passed, total = passed+r.Passed, total+r.Total
		}
	}
	rate := 0
	if total > 0 {
		rate = passed * 100 / total
	}
	return fmt.Sprintf("%d/%d (%d%%)", passed, total, rate)
}

func (d *taskData) scoreReport(results []taskScore, name string) string {
	lines := []string{"# 채점 결과: " + name, "", "| 과제 | 점수 | 검사기 오류 | 원문 대조 오류 | 경고 | 글자 수 | 놓친 항목 |", "|---|---|---|---|---|---|---|"}
	for _, r := range results {
		failed := strings.Join(r.Failed, "; ")
		if r.Missing {
			failed = "글 없음"
		} else if failed == "" {
			failed = "-"
		}
		lines = append(lines, fmt.Sprintf("| %s | %d/%d | %d | %d | %d | %d | %s |", r.ID, r.Passed, r.Total, r.CheckerErrors, r.SourceErrors, r.Warnings, r.Chars, failed))
	}
	lines = append(lines, "", "| 종류 | 점수 |", "|---|---|")
	for _, key := range d.Kinds.keys {
		lines = append(lines, fmt.Sprintf("| %s | %s |", d.Kinds.values[key].Name, percent(results, key)))
	}
	lines = append(lines, fmt.Sprintf("| 전체 | %s |", percent(results, "")))
	return strings.Join(lines, "\n")
}

func (d *taskData) scoreCompare(first, second []taskScore, a, b string) string {
	lines := []string{fmt.Sprintf("# 비교: %s 대 %s", a, b), "", fmt.Sprintf("| 과제 | %s | %s | 차이 | 경고 (%s/%s) |", a, b, a, b), "|---|---|---|---|---|"}
	for i := range min(len(first), len(second)) {
		x, y := first[i], second[i]
		lines = append(lines, fmt.Sprintf("| %s | %d/%d | %d/%d | %+d | %d/%d |", x.ID, x.Passed, x.Total, y.Passed, y.Total, y.Passed-x.Passed, x.Warnings, y.Warnings))
	}
	lines = append(lines, "", fmt.Sprintf("| 종류 | %s | %s |", a, b), "|---|---|---|")
	for _, key := range d.Kinds.keys {
		lines = append(lines, fmt.Sprintf("| %s | %s | %s |", d.Kinds.values[key].Name, percent(first, key), percent(second, key)))
	}
	lines = append(lines, fmt.Sprintf("| 전체 | %s | %s |", percent(first, ""), percent(second, "")))
	return strings.Join(lines, "\n")
}

func (d *taskData) taskPrompt(task writingTask) string {
	return d.kind(task).Instruction + "\n독자: " + task.Reader + "\n\n--- 원자료 ---\n" + d.material(task.ID)
}

// blindSheet 는 (비교지, 열쇠) 다. 비교지에는 어느 폴더의 글인지 적지 않는다. 열쇠는 따로 저장한다.
func (d *taskData) blindSheet(folderA, folderB string, seed int64) (string, jsonObject) {
	rng := rand.New(rand.NewSource(seed))
	sheet := []string{"# 글쓰기 비교지", "",
		"과제마다 글 두 편이 있다. 어느 쪽이 어떤 방법으로 쓴 글인지는 가려 두었다.",
		"질문마다 `가`, `나`, `같음` 가운데 하나에 표시한다. 열쇠 파일은 다 고른 뒤에 연다.", ""}
	tasks := jsonObject{}
	folders := map[string]string{"A": folderA, "B": folderB}
	for _, task := range d.Tasks {
		texts := map[string]string{}
		for name, folder := range folders {
			texts[name] = "(글 없음)"
			if text := readAnswer(folder, task.ID); text != nil {
				texts[name] = strings.TrimSpace(*text)
			}
		}
		order := []string{"A", "B"}
		rng.Shuffle(len(order), func(i, j int) { order[i], order[j] = order[j], order[i] })
		tasks = append(tasks, jsonField{task.ID, jsonObject{{"가", order[0]}, {"나", order[1]}}})
		sheet = append(sheet, fmt.Sprintf("## %s — %s: %s", task.ID, d.kind(task).Name, task.Title), "", "독자: "+task.Reader, "")
		for i, label := range []string{"가", "나"} {
			sheet = append(sheet, "### 글 "+label, "", "~~~text", texts[order[i]], "~~~", "")
		}
		for _, question := range blindQuestions {
			sheet = append(sheet, "- "+question+": [ ] 가  [ ] 나  [ ] 같음")
		}
		sheet = append(sheet, "")
	}
	key := jsonObject{{"seed", seed}, {"folders", jsonObject{{"A", folderA}, {"B", folderB}}}, {"tasks", tasks}}
	return strings.Join(sheet, "\n"), key
}

type scoreOptions struct {
	folder, compare, prompt, output, key, profile string
	blind                                         []string
	list, json                                    bool
	seed                                          int64
}

func isDir(path string) bool {
	info, err := os.Stat(path)
	return err == nil && info.IsDir()
}

func runScore(args []string, rules string, _ io.Reader, stdout, stderr io.Writer) int {
	opts := scoreOptions{seed: 139}
	var expanded []string
	for _, arg := range args {
		if key, value, ok := strings.Cut(arg, "="); ok && strings.HasPrefix(key, "--") {
			expanded = append(expanded, key, value)
		} else {
			expanded = append(expanded, arg)
		}
	}
	args = expanded
	value := func(i *int, name string, count int) ([]string, bool) {
		if *i+count >= len(args) {
			return nil, false
		}
		out := args[*i+1 : *i+1+count]
		*i += count
		return out, true
	}
	for i := 0; i < len(args); i++ {
		arg := args[i]
		var target *string
		switch {
		case arg == "--help" || arg == "-h":
			fmt.Fprintln(stdout, scoreUsage)
			return 0
		case arg == "--list":
			opts.list = true
			continue
		case arg == "--json":
			opts.json = true
			continue
		case arg == "--blind":
			folders, ok := value(&i, arg, 2)
			if !ok {
				return usageError(stderr, "score", "--blind 는 폴더 두 개를 받는다")
			}
			opts.blind = folders
			continue
		case arg == "--seed":
			v, ok := value(&i, arg, 1)
			seed, err := strconv.ParseInt(strings.Join(v, ""), 10, 64)
			if !ok || err != nil {
				return usageError(stderr, "score", "--seed 는 정수다")
			}
			opts.seed = seed
			continue
		case arg == "--compare":
			target = &opts.compare
		case arg == "--prompt":
			target = &opts.prompt
		case arg == "-o" || arg == "--output":
			target = &opts.output
		case arg == "--key":
			target = &opts.key
		case arg == "--profile":
			target = &opts.profile
		case strings.HasPrefix(arg, "-"):
			return usageError(stderr, "score", "알 수 없는 옵션: "+arg)
		case opts.folder != "":
			return usageError(stderr, "score", "결과 폴더는 하나만 준다: "+arg)
		default:
			opts.folder = arg
			continue
		}
		v, ok := value(&i, arg, 1)
		if !ok {
			return usageError(stderr, "score", arg+" 에 값이 없다")
		}
		*target = v[0]
	}
	return score(opts, rules, stdout, stderr)
}

func score(opts scoreOptions, rules string, stdout, stderr io.Writer) int {
	fail := func(format string, args ...any) int {
		fmt.Fprintf(stderr, format+"\n", args...)
		return 2
	}
	data, err := loadTasks(filepath.Join(filepath.Dir(filepath.Dir(rules)), "tests", "writing-tasks"))
	if err != nil {
		return fail("과제를 읽을 수 없다: %v", err)
	}
	emit := func(text string) int {
		if opts.output == "" {
			fmt.Fprintln(stdout, text)
			return 0
		}
		if err := os.WriteFile(opts.output, []byte(text+"\n"), 0o644); err != nil {
			return fail("%v", err)
		}
		return 0
	}
	switch {
	case opts.list:
		var lines []string
		for _, t := range data.Tasks {
			lines = append(lines, t.ID+"\t"+data.kind(t).Name+"\t"+t.Title)
		}
		return emit(strings.Join(lines, "\n"))
	case opts.prompt != "":
		for _, t := range data.Tasks {
			if t.ID == opts.prompt {
				return emit(data.taskPrompt(t))
			}
		}
		return fail("없는 과제: %s", opts.prompt)
	case opts.blind != nil:
		if opts.key == "" || opts.output == "" {
			return fail("--blind 는 -o 비교지와 --key 열쇠 파일을 함께 지정한다")
		}
		if !isDir(opts.blind[0]) || !isDir(opts.blind[1]) {
			return fail("--blind 의 두 폴더가 있어야 한다")
		}
		sheet, key := data.blindSheet(opts.blind[0], opts.blind[1], opts.seed)
		text, err := indentJSON(key)
		if err != nil {
			return fail("%v", err)
		}
		if code := emit(sheet); code != 0 {
			return code
		}
		if err := os.WriteFile(opts.key, []byte(text+"\n"), 0o644); err != nil {
			return fail("%v", err)
		}
		return 0
	}
	if opts.folder == "" || !isDir(opts.folder) {
		return fail("결과 폴더를 지정한다. 과제 목록은 --list")
	}
	if opts.compare != "" && !isDir(opts.compare) {
		return fail("폴더가 없다: %s", opts.compare)
	}
	specs, err := loadRules(rules)
	if err != nil {
		return fail("검사기를 실행할 수 없다: %v", err)
	}
	profile, err := loadProfile(opts.profile, rules)
	if err != nil {
		return fail("검사기를 실행할 수 없다: %v", err)
	}
	engine, err := newProfileEngine(specs, profile)
	if err != nil {
		return fail("검사기를 실행할 수 없다: %v", err)
	}
	first := data.scoreDir(opts.folder, engine)
	firstName := filepath.Base(filepath.Clean(opts.folder))
	if opts.compare == "" {
		if opts.json {
			text, err := indentJSON(jsonObject{{firstName, first}})
			if err != nil {
				return fail("%v", err)
			}
			return emit(text)
		}
		return emit(data.scoreReport(first, firstName))
	}
	second := data.scoreDir(opts.compare, engine)
	secondName := filepath.Base(filepath.Clean(opts.compare))
	if opts.json {
		object := jsonObject{{firstName, first}, {secondName, second}}
		if secondName == firstName {
			object = jsonObject{{firstName, second}}
		}
		text, err := indentJSON(object)
		if err != nil {
			return fail("%v", err)
		}
		return emit(text)
	}
	return emit(data.scoreCompare(first, second, firstName, secondName) + "\n\n" +
		data.scoreReport(first, firstName) + "\n\n" + data.scoreReport(second, secondName))
}
