package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"testing"
)

// 글쓰기 품질 평가 과제의 형식과 채점기 (#139, #331 에서 Python 테스트를 옮겼다). 모델은 부르지 않는다.

const taskDir = "../tests/writing-tasks"

const goodNotice = `2026-11-21(토) 02:00부터 04:00까지 서비스를 점검합니다.

점검하는 동안 로그인, 결제, 글쓰기를 쓸 수 없습니다. 조회도 끊길 수 있습니다.
점검이 시작될 때 진행 중이던 결제는 실패로 처리하고 자동으로 환불합니다. 환불은 영업일 3일 안에 끝납니다.
결제와 글쓰기는 02:00 전에 마쳐 주세요.

문의는 고객센터 help@example.com 으로 보내 주세요.
`

const badNotice = `안녕하세요. 운영팀입니다.

#482 이슈 관련하여 PG 17.4 패치 작업을 진행할 예정입니다. 서진 님이 run_patch.sh 리허설을 마쳤습니다.
switchover 때문에 약 10분 동안 쓰기가 안 됩니다.
점검은 2026-11-22 02:00 에 시작합니다.
`

const goodMinutes = `## 결정

- 검색 엔진은 지금 바꾸지 않는다. PG 튜닝과 OpenSearch PoC 를 2주 동안 비교하고 2026-11-28 리뷰에서 정한다.
- 비교 기준은 p95 와 붙여 쓴 말 검색 정답률이다.
- 검색 UI 개편은 예정대로 12월에 한다.

## 할 일

- 하준: PG 튜닝.
- 유나: OpenSearch PoC. 평가용 질의 200개는 2026-11-19 까지 만든다.
- 시온: 클러스터 견적을 2026-11-21 까지 받는다.

## 미결

- 검색 엔진을 OpenSearch 로 바꿀지는 2026-11-28 에 정한다.
`

const badMinutes = `## 결정

- 검색 엔진을 OpenSearch 로 전환하기로 했다.
- 검색 UI 개편은 12월에 한다.

## 할 일

- 유나: 평가용 질의를 2026-11-19 까지 만든다.
`

func tasks(t *testing.T) *taskData {
	t.Helper()
	data, err := loadTasks(taskDir)
	if err != nil {
		t.Fatal(err)
	}
	return data
}

func doksamEngine(t *testing.T) *Engine {
	t.Helper()
	specs, err := loadRules(rulesPath)
	if err != nil {
		t.Fatal(err)
	}
	profile, err := loadProfile("", rulesPath)
	if err != nil {
		t.Fatal(err)
	}
	engine, err := newProfileEngine(specs, profile)
	if err != nil {
		t.Fatal(err)
	}
	return engine
}

func scoreText(t *testing.T, id string, text *string) taskScore {
	t.Helper()
	data := tasks(t)
	for _, task := range data.Tasks {
		if task.ID == id {
			return data.scoreTask(task, text, doksamEngine(t))
		}
	}
	t.Fatalf("없는 과제: %s", id)
	return taskScore{}
}

func ptr(text string) *string { return &text }

func failedHas(r taskScore, labels ...string) []string {
	var missing []string
	for _, label := range labels {
		found := false
		for _, f := range r.Failed {
			found = found || f == label
		}
		if !found {
			missing = append(missing, label)
		}
	}
	return missing
}

func TestTwelveTasksThreePerKind(t *testing.T) {
	data := tasks(t)
	counts, ids := map[string]int{}, map[string]bool{}
	for _, task := range data.Tasks {
		counts[task.Kind]++
		ids[task.ID] = true
	}
	want := map[string]int{"issue": 3, "notice": 3, "incident": 3, "minutes": 3}
	if len(counts) != len(want) || len(ids) != 12 {
		t.Errorf("%v, id %d개", counts, len(ids))
	}
	for kind, n := range want {
		if counts[kind] != n {
			t.Errorf("%s: %d개", kind, counts[kind])
		}
	}
	if got := strings.Join(data.Kinds.keys, ","); got != "issue,notice,incident,minutes" {
		t.Errorf("종류 순서는 tasks.json 의 순서다: %s", got)
	}
}

func TestEveryFactComesFromTheMaterial(t *testing.T) {
	data := tasks(t)
	for _, task := range data.Tasks {
		kind, source := data.kind(task), data.material(task.ID)
		if task.Title == "" || task.Reader == "" || len(task.Lead) == 0 || len(task.MustHave) == 0 || len(task.MustNot) == 0 {
			t.Errorf("%s: 빈 칸이 있다", task.ID)
		}
		for _, item := range append(append([]factItem{}, task.Lead...), task.MustHave...) {
			if len(item.Any) == 0 {
				t.Errorf("%s %s: any 가 비었다", task.ID, item.Label)
			}
			if !item.Free && !hasFact(source, item) {
				t.Errorf("%s %s: 원자료에 없는 사실은 채점 기준이 될 수 없다", task.ID, item.Label)
			}
			if _, ok := kind.Sections.values[item.Section]; item.Section != "" && !ok {
				t.Errorf("%s %s: 없는 절 %s", task.ID, item.Label, item.Section)
			}
		}
		for _, item := range task.MustNot {
			if len(item.Any) == 0 || item.Why == "" {
				t.Errorf("%s %s: any 와 why 를 적는다", task.ID, item.Label)
			}
		}
	}
}

func TestInstructionsDoNotLeakTheCriteria(t *testing.T) {
	data := tasks(t)
	for _, task := range data.Tasks {
		text := data.taskPrompt(task)
		if !strings.Contains(text, data.material(task.ID)) {
			t.Errorf("%s: 지시문에 원자료가 없다", task.ID)
		}
		for _, item := range task.MustNot {
			if strings.Contains(text, item.Why) {
				t.Errorf("%s: 채점 기준을 지시문에 넣지 않는다", task.ID)
			}
		}
	}
}

func TestGoodNoticeGetsFullScore(t *testing.T) {
	if r := scoreText(t, "notice-01", ptr(goodNotice)); len(r.Failed) > 0 || r.Passed != r.Total {
		t.Errorf("%+v", r)
	}
}

func TestBadNoticeLosesThePointsItShould(t *testing.T) {
	bad := scoreText(t, "notice-01", ptr(badNotice))
	if missing := failedHas(bad, "검사기 오류 0건", "원문 대조 오류 0건", "첫머리: 날짜", "사실: 환불 안내", "사실: 문의처",
		"금지: 이슈 번호", "금지: 내부 스크립트", "금지: 내부 용어", "금지: 담당자 이름"); len(missing) > 0 {
		t.Errorf("놓쳐야 할 항목: %v\n%v", missing, bad.Failed)
	}
	if bad.Passed >= scoreText(t, "notice-01", ptr(goodNotice)).Passed {
		t.Error("나쁜 공지가 좋은 공지보다 점수가 낮아야 한다")
	}
}

func TestSectionsKeepDecisionsAndOpenQuestionsApart(t *testing.T) {
	good, bad := scoreText(t, "minutes-02", ptr(goodMinutes)), scoreText(t, "minutes-02", ptr(badMinutes))
	if len(good.Failed) > 0 {
		t.Errorf("좋은 회의록: %v", good.Failed)
	}
	if missing := failedHas(bad, "미결 절: 엔진 선택은 미결", "금지: 정하지 않은 것을 정한 것처럼 쓰지 않는다", "절: 미결", "할 일 절: PG 튜닝 담당"); len(missing) > 0 {
		t.Errorf("놓쳐야 할 항목: %v\n%v", missing, bad.Failed)
	}
}

func TestMissingOutputScoresZero(t *testing.T) {
	if r := scoreText(t, "issue-01", nil); !r.Missing || r.Passed != 0 {
		t.Errorf("%+v", r)
	}
}

func TestThousandsSeparatorIsIgnored(t *testing.T) {
	if !hasFact("대상은 610110건이다.", factItem{Any: []string{"610,110"}}) || !hasFact("A  B", factItem{Any: []string{"a b"}}) {
		t.Error("쉼표·공백·대소문자 차이는 같은 값이다")
	}
}

func TestHeadingsInThreeStyles(t *testing.T) {
	for _, line := range []string{"## 미결", "**미결 사항**", "미결:"} {
		if title, ok := headingOf(line); !ok || !strings.Contains(title, "미결") {
			t.Errorf("%q", line)
		}
	}
	if _, ok := headingOf("- 검색 엔진은 지금 바꾸지 않는다."); ok {
		t.Error("목록 항목은 제목이 아니다")
	}
}

func TestLeadSkipsHeadingsRulesAndListMarks(t *testing.T) {
	text := "## 요약\n\n---\n- 첫째다.\n1. 둘째다.\n셋째다.\n넷째다.\n"
	if got := leadText(text, 3); got != "첫째다.\n둘째다.\n셋째다." {
		t.Errorf("%q", got)
	}
}

// scoreFolders 는 결과 폴더 둘을 만든다. baseline 은 나쁜 글, skill 은 좋은 글이다.
func scoreFolders(t *testing.T) string {
	t.Helper()
	dir := t.TempDir()
	for name, texts := range map[string][2]string{"baseline": {badNotice, badMinutes}, "skill": {goodNotice, goodMinutes}} {
		writeFile(t, dir, filepath.Join(name, "notice-01.md"), texts[0])
		writeFile(t, dir, filepath.Join(name, "minutes-02.md"), texts[1])
	}
	return dir
}

func TestListAndPrompt(t *testing.T) {
	if code, out, _ := runArgs(t, "", "--rules", rulesPath, "score", "--list"); code != 0 || len(strings.Split(strings.TrimSpace(out), "\n")) != 12 {
		t.Errorf("exit %d\n%s", code, out)
	}
	if code, out, _ := runArgs(t, "", "--rules", rulesPath, "score", "--prompt", "incident-01"); code != 0 || !strings.Contains(out, "독자: 팀장") {
		t.Errorf("exit %d\n%s", code, out)
	}
	if code, _, errOut := runArgs(t, "", "--rules", rulesPath, "score", "--prompt", "none"); code != 2 || !strings.Contains(errOut, "없는 과제") {
		t.Errorf("exit %d %s", code, errOut)
	}
}

func TestCompareShowsTheSkillFolderAhead(t *testing.T) {
	dir := scoreFolders(t)
	code, out, errOut := runArgs(t, "", "--rules", rulesPath, "score", filepath.Join(dir, "baseline"), "--compare", filepath.Join(dir, "skill"), "--json")
	if code != 0 {
		t.Fatalf("exit %d %s", code, errOut)
	}
	var data map[string][]taskScore
	if err := json.Unmarshal([]byte(out), &data); err != nil {
		t.Fatal(err)
	}
	by := map[string]map[string]taskScore{}
	for name, rows := range data {
		by[name] = map[string]taskScore{}
		for _, r := range rows {
			by[name][r.ID] = r
		}
	}
	for _, id := range []string{"notice-01", "minutes-02"} {
		if by["skill"][id].Passed <= by["baseline"][id].Passed {
			t.Errorf("%s: skill %d, baseline %d", id, by["skill"][id].Passed, by["baseline"][id].Passed)
		}
	}
	if !by["skill"]["issue-01"].Missing {
		t.Error("글이 없는 과제는 missing 이다")
	}
	if !strings.HasPrefix(out, "{\n \"baseline\": [\n  {\n   \"id\": \"issue-01\",\n   \"kind\": \"issue\",") {
		t.Errorf("JSON 은 폴더 순서와 필드 순서를 지킨다:\n%.200s", out)
	}
	if _, out, _ := runArgs(t, "", "--rules", rulesPath, "score", filepath.Join(dir, "baseline"), "--compare", filepath.Join(dir, "skill")); !strings.Contains(out, "| 공지 |") {
		t.Errorf("%s", out)
	}
}

func TestBlindSheetHidesWhichFolderWroteWhat(t *testing.T) {
	dir := scoreFolders(t)
	sheet, key := filepath.Join(dir, "sheet.md"), filepath.Join(dir, "key.json")
	args := []string{"--rules", rulesPath, "score", "--blind", filepath.Join(dir, "baseline"), filepath.Join(dir, "skill"), "-o", sheet}
	if code, _, errOut := runArgs(t, "", append(args, "--key", key)...); code != 0 {
		t.Fatalf("exit %d %s", code, errOut)
	}
	data, _ := os.ReadFile(sheet)
	text := string(data)
	if strings.Contains(text, "baseline") || strings.Contains(text, "skill") || !strings.Contains(text, strings.TrimSpace(goodNotice)) {
		t.Error("비교지에 폴더 이름을 적지 않고 글은 싣는다")
	}
	if n := strings.Count(text, "[ ] 가  [ ] 나  [ ] 같음"); n != 12*len(blindQuestions) {
		t.Errorf("질문 %d개", n)
	}
	raw, _ := os.ReadFile(key)
	var answers struct {
		Tasks map[string]map[string]string `json:"tasks"`
	}
	if err := json.Unmarshal(raw, &answers); err != nil || len(answers.Tasks) != 12 {
		t.Fatalf("열쇠: %v %d", err, len(answers.Tasks))
	}
	first := map[string]bool{}
	for id, pair := range answers.Tasks {
		got := []string{pair["가"], pair["나"]}
		sort.Strings(got)
		if strings.Join(got, "") != "AB" {
			t.Errorf("%s: %v", id, pair)
		}
		first[pair["가"]] = true
	}
	if len(first) < 2 {
		t.Error("순서를 섞어야 한다")
	}
	if code, _, _ := runArgs(t, "", args...); code != 2 {
		t.Error("--key 없이 --blind 는 실행 불가다")
	}
}

func TestMissingFolderIsAToolError(t *testing.T) {
	for _, args := range [][]string{{filepath.Join(t.TempDir(), "none")}, {}, {"--seed", "x"}, {"--tone"}} {
		if code, _, _ := runArgs(t, "", append([]string{"--rules", rulesPath, "score"}, args...)...); code != 2 {
			t.Errorf("%v: exit %d", args, code)
		}
	}
}
