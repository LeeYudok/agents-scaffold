package main

import (
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"sort"
	"strings"
)

// 흐름 지도 검증기 (#143, #331 에서 flow_map.py 를 옮겼다).
//
// references/flow.yaml 이 전체 흐름의 원본이다. 지도에 빠진 것이 없는지 보고(--check),
// 사람이 읽을 references/flow.md 를 지도에서 만든다(--write).
//
// 검증하는 것:
//   - 모든 단계가 시작에서 닿고 끝으로 이어진다. 갈림에는 조건이 있다.
//   - SKILL.md 의 모든 절이 어느 단계에 연결돼 있다.
//   - 도구의 모든 옵션과 환경변수가 지도에 있다. Go 파일은 모두 한 도구의 source 에 속한다.
//   - 스킬 폴더의 모든 파일이 지도에 있고 어느 단계에서 쓰인다.
//   - 검사 모드의 절 목록이 금지 표현 파일·Go 엔진과 같다.
//   - flow.md 가 지도에서 만든 결과와 같다.

const flowUsage = `check-writing flow — 흐름 지도 검증과 flow.md 생성
Usage: check-writing flow [--check] [--write]
  --check   지도에 빠진 것이 없고 flow.md 가 지도와 같은지 본다 (기본)
  --write   flow.yaml 에서 flow.md 를 다시 만든 뒤 검증한다
스킬 폴더는 금지 표현 표(--rules)의 두 단계 위다.
종료 코드: 0 문제 없음, 1 지도에 빠진 것이 있다, 2 flow.yaml 을 읽을 수 없다`

var flowKinds = []struct{ id, name string }{
	{"start", "시작"}, {"step", "단계"}, {"decision", "갈림"}, {"tool", "도구"}, {"gate", "관문"}, {"end", "끝"},
}

func flowKindName(kind string) (string, bool) {
	for _, k := range flowKinds {
		if k.id == kind {
			return k.name, true
		}
	}
	return "", false
}

// shellVars 는 셸이 주는 값이라 스킬의 설정이 아니다.
var shellVars = map[string]bool{"HOME": true, "BASH_SOURCE": true, "PATH": true}

var (
	headingLine  = regexp.MustCompile(`^(#{1,6}) (.+)`)
	goOption     = regexp.MustCompile(`arg == "(-[^"]*)"`)
	goEnv        = regexp.MustCompile(`os\.Getenv\("([A-Z0-9_]+)"\)`)
	shellEnv     = regexp.MustCompile(`\$\{?([A-Z][A-Z0-9_]+)`)
	proseVar     = regexp.MustCompile(`proseSections = \[\]string\{([^}]*)\}`)
	nounVar      = regexp.MustCompile(`nounEnding\s*=\s*"([^"]+)"`)
	notationVar  = regexp.MustCompile(`var notationChecks = [^{]*\{[^}]*\}\{(.*)\}`)
	kindConst    = regexp.MustCompile(`(kind\w+)\s*=\s*"([^"]+)"`)
	kindRef      = regexp.MustCompile(`\{(kind\w+),`)
	quotedString = regexp.MustCompile(`"([^"]+)"`)
)

func runFlow(args []string, rules string, _ io.Reader, stdout, stderr io.Writer) int {
	write := false
	for _, arg := range args {
		switch {
		case arg == "--help" || arg == "-h":
			fmt.Fprintln(stdout, flowUsage)
			return 0
		case arg == "--check":
		case arg == "--write":
			write = true
		default:
			return usageError(stderr, "flow", "알 수 없는 인자: "+arg)
		}
	}
	root := filepath.Dir(filepath.Dir(rules))
	if write {
		data, err := loadFlow(root)
		if err == nil {
			err = os.WriteFile(filepath.Join(root, "references", "flow.md"), []byte(renderFlow(data, root)), 0o644)
		}
		if err != nil {
			fmt.Fprintf(stderr, "check-writing flow: %v\n", err)
			return 2
		}
	}
	found, err := flowProblems(root)
	if err != nil {
		fmt.Fprintf(stderr, "check-writing flow: %v\n", err)
		return 2
	}
	for _, line := range found {
		fmt.Fprintln(stdout, line)
	}
	fmt.Fprintf(stdout, "흐름 지도: 문제 %d건\n", len(found))
	if len(found) > 0 {
		return 1
	}
	return 0
}

// ── 실제 스킬에서 읽는 값 ─────────────────────────────────

func readText(path string) string {
	data, err := os.ReadFile(path)
	if err != nil {
		return ""
	}
	return strings.ReplaceAll(string(data), "\r\n", "\n")
}

// sectionList 는 절 제목을 나온 순서대로, 그 절의 점검 항목(- [ ]) 수와 함께 둔다.
type sectionList struct {
	titles []string
	items  map[string]int
}

func (s sectionList) has(title string) bool { _, ok := s.items[title]; return ok }

// skillHeadings 는 코드 블록 밖의 절 제목을 읽는다. levels 는 제목 수준(## 이면 2)이다.
func skillHeadings(text string, levels ...int) sectionList {
	out := sectionList{items: map[string]int{}}
	fenced, current := false, ""
	for _, line := range strings.Split(text, "\n") {
		switch m := headingLine.FindStringSubmatch(line); {
		case strings.HasPrefix(line, "```"):
			fenced = !fenced
		case fenced:
		case m != nil:
			current = ""
			if slices.Contains(levels, len(m[1])) {
				current = strings.TrimSpace(m[2])
			}
			if current != "" {
				if !out.has(current) {
					out.titles = append(out.titles, current)
				}
				out.items[current] = 0
			}
		case current != "" && strings.HasPrefix(line, "- [ ]"):
			out.items[current]++
		}
	}
	return out
}

func scriptOptions(path string) map[string]bool {
	out := map[string]bool{}
	if filepath.Ext(path) == ".go" {
		for _, m := range goOption.FindAllStringSubmatch(readText(path), -1) {
			out[m[1]] = true
		}
	}
	return out
}

func scriptEnv(path string) map[string]bool {
	out := map[string]bool{}
	if filepath.Ext(path) == ".go" {
		for _, m := range goEnv.FindAllStringSubmatch(readText(path), -1) {
			out[m[1]] = true
		}
		return out
	}
	for _, m := range shellEnv.FindAllStringSubmatch(readText(path), -1) {
		if !shellVars[m[1]] {
			out[m[1]] = true
		}
	}
	return out
}

// toolFiles 는 도구의 옵션과 환경변수를 읽을 파일이다. source 를 적으면 그 파일만, 아니면 path 를 본다.
// 하위 명령은 같은 래퍼(path)를 쓰므로 source 로 자기 Go 파일만 고른다 (#331).
func toolFiles(tool *yamlMap) []string {
	if tool.has("source") {
		return tool.strs("source")
	}
	return []string{tool.str("path")}
}

func skillFiles(root string) []string {
	var out []string
	_ = filepath.WalkDir(root, func(path string, entry fs.DirEntry, err error) error {
		if err != nil || path == root {
			return nil
		}
		name := entry.Name()
		hidden := strings.HasPrefix(name, ".") || name == "__pycache__"
		if entry.IsDir() {
			if hidden {
				return filepath.SkipDir
			}
			return nil
		}
		if !hidden && filepath.Ext(name) != ".pyc" && entry.Type().IsRegular() {
			rel, _ := filepath.Rel(root, path)
			out = append(out, filepath.ToSlash(rel))
		}
		return nil
	})
	sort.Strings(out)
	return out
}

func covers(key, file string) bool {
	if strings.HasSuffix(key, "/") {
		return strings.HasPrefix(file, key)
	}
	return file == key
}

func sortedKeys(set map[string]bool) []string {
	out := make([]string, 0, len(set))
	for key := range set {
		out = append(out, key)
	}
	sort.Strings(out)
	return out
}

// ── 검증 ──────────────────────────────────────────────────

type flowData struct {
	flows, nodes, tools, modes, files *yamlMap
}

func loadFlow(root string) (*flowData, error) {
	path := filepath.Join(root, "references", "flow.yaml")
	text, err := os.ReadFile(path)
	if errors.Is(err, fs.ErrNotExist) {
		return nil, flowErrorf("%s: 파일이 없다", path)
	} else if err != nil {
		return nil, flowErrorf("%s: %v", path, err)
	}
	value, err := parseYAML(string(text))
	if err != nil {
		return nil, err
	}
	top, _ := value.(*yamlMap)
	data := &flowData{}
	for _, part := range []struct {
		key string
		dst **yamlMap
	}{{"flows", &data.flows}, {"nodes", &data.nodes}, {"tools", &data.tools}, {"modes", &data.modes}, {"files", &data.files}} {
		m, ok := top.get(part.key).(*yamlMap)
		if !ok {
			return nil, flowErrorf("flow.yaml: %s 맵이 없다", part.key)
		}
		*part.dst = m
	}
	return data, nil
}

func flowReach(starts []string, step func(string) []string) map[string]bool {
	seen, queue := map[string]bool{}, slices.Clone(starts)
	for len(queue) > 0 {
		current := queue[len(queue)-1]
		queue = queue[:len(queue)-1]
		if !seen[current] {
			seen[current] = true
			queue = append(queue, step(current)...)
		}
	}
	return seen
}

// nextNodes 는 단계에서 갈 수 있는 단계 가운데 지도에 있는 것이다.
func (d *flowData) nextNodes(nid string) []string {
	var out []string
	for _, edge := range d.nodes.sub(nid).maps("next") {
		if to := edge.str("to"); d.nodes.has(to) {
			out = append(out, to)
		}
	}
	return out
}

func (d *flowData) graphProblems() []string {
	var out []string
	stageFlow := map[string]bool{}
	for _, fid := range d.flows.ordered() {
		for _, stage := range d.flows.sub(fid).strs("stages") {
			stageFlow[stage] = true
		}
	}
	tools := d.tools.ordered()
	kinds := make([]string, len(flowKinds))
	for i, k := range flowKinds {
		kinds[i] = k.id
	}
	for _, nid := range d.nodes.ordered() {
		node := d.nodes.sub(nid)
		kind, links := node.str("kind"), node.maps("next")
		if node.str("title") == "" {
			out = append(out, nid+": title 이 없다")
		}
		if _, ok := flowKindName(kind); !ok {
			out = append(out, fmt.Sprintf("%s: kind 는 %s 가운데 하나다", nid, strings.Join(kinds, "/")))
		}
		if !stageFlow[node.str("stage")] {
			out = append(out, fmt.Sprintf("%s: stage '%s' 가 flows 의 stages 에 없다", nid, node.str("stage")))
		}
		for _, edge := range links {
			if !d.nodes.has(edge.str("to")) {
				out = append(out, fmt.Sprintf("%s: 없는 단계로 간다: %s", nid, edge.str("to")))
			}
			if len(links) > 1 && edge.str("when") == "" {
				out = append(out, fmt.Sprintf("%s: 갈림인데 %s 로 가는 조건(when)이 없다", nid, edge.str("to")))
			}
		}
		switch {
		case kind == "end" && len(links) > 0:
			out = append(out, nid+": 끝 단계에 next 가 있다")
		case kind != "end" && len(links) == 0:
			out = append(out, nid+": 다음 단계가 없다")
		}
		if kind == "decision" && len(links) < 2 {
			out = append(out, nid+": 갈림인데 갈 곳이 하나다")
		}
		if kind == "gate" && node.str("pass") == "" {
			out = append(out, nid+": 관문에 통과 조건(pass)이 없다")
		}
		if kind == "tool" && !slices.ContainsFunc(node.strs("uses"), func(u string) bool { return slices.Contains(tools, u) }) {
			out = append(out, nid+": 도구 단계인데 uses 에 도구가 없다")
		}
	}
	var starts []string
	for _, fid := range d.flows.ordered() {
		start := d.flows.sub(fid).str("start")
		if d.nodes.sub(start).str("kind") != "start" {
			out = append(out, fmt.Sprintf("flows.%s: start '%s' 가 시작 단계가 아니다", fid, start))
		} else {
			starts = append(starts, start)
		}
	}
	forward := flowReach(starts, d.nextNodes)
	back := map[string][]string{}
	var ends []string
	for _, nid := range d.nodes.ordered() {
		for _, to := range d.nextNodes(nid) {
			back[to] = append(back[to], nid)
		}
		if d.nodes.sub(nid).str("kind") == "end" {
			ends = append(ends, nid)
		}
	}
	finishing := flowReach(ends, func(n string) []string { return back[n] })
	for _, nid := range d.nodes.ordered() {
		if !forward[nid] {
			out = append(out, nid+": 어느 시작에서도 닿지 않는다")
		}
	}
	for _, nid := range d.nodes.ordered() {
		if !finishing[nid] {
			out = append(out, nid+": 끝으로 이어지지 않는다")
		}
	}
	return out
}

func (d *flowData) docProblems(root string) []string {
	real := skillHeadings(readText(filepath.Join(root, "SKILL.md")), 2, 3)
	var titles []string
	mapped := map[string]string{}
	for _, nid := range d.nodes.ordered() {
		for _, title := range d.nodes.sub(nid).strs("doc") {
			if _, ok := mapped[title]; !ok {
				titles = append(titles, title)
			}
			mapped[title] = nid
		}
	}
	var out []string
	for _, title := range titles {
		if !real.has(title) {
			out = append(out, fmt.Sprintf("%s: SKILL.md 에 없는 절이다: %s", mapped[title], title))
		}
	}
	for _, title := range real.titles {
		if _, ok := mapped[title]; !ok {
			out = append(out, "SKILL.md 의 절이 어느 단계에도 없다: "+title)
		}
	}
	return out
}

func (d *flowData) toolProblems(root string) []string {
	var out []string
	used := map[string]bool{}
	for _, nid := range d.nodes.ordered() {
		for _, name := range d.nodes.sub(nid).strs("uses") {
			used[name] = true
		}
	}
	for _, tid := range d.tools.ordered() {
		tool := d.tools.sub(tid)
		if !fileExists(filepath.Join(root, tool.str("path"))) {
			out = append(out, fmt.Sprintf("tools.%s: path 가 없다: %s", tid, tool.str("path")))
			continue
		}
		if tool.str("run") == "" || tool.sub("exit") == nil {
			out = append(out, fmt.Sprintf("tools.%s: run 과 exit 를 적는다", tid))
		}
		if !used[tid] {
			out = append(out, fmt.Sprintf("tools.%s: 어느 단계에서도 쓰지 않는다", tid))
		}
		for _, ref := range []string{"options_from", "env_from"} {
			if tool.has(ref) && !d.tools.has(tool.str(ref)) {
				out = append(out, fmt.Sprintf("tools.%s: %s 가 없는 도구를 가리킨다: %s", tid, ref, tool.str(ref)))
			}
		}
		files := toolFiles(tool)
		for _, name := range files {
			if !fileExists(filepath.Join(root, name)) {
				out = append(out, fmt.Sprintf("tools.%s: source 가 없다: %s", tid, name))
			}
		}
		for _, part := range []struct {
			ref, key, noun string
			scan           func(string) map[string]bool
		}{{"options_from", "options", "옵션", scriptOptions}, {"env_from", "env", "환경변수", scriptEnv}} {
			if tool.has(part.ref) {
				continue
			}
			real, listed := map[string]bool{}, map[string]bool{}
			for _, name := range files {
				for key := range part.scan(filepath.Join(root, name)) {
					real[key] = true
				}
			}
			for _, key := range tool.sub(part.key).ordered() {
				listed[key] = true
			}
			for _, key := range sortedKeys(real) {
				if !listed[key] {
					out = append(out, fmt.Sprintf("tools.%s: 지도에 없는 %s: %s", tid, part.noun, key))
				}
			}
			for _, key := range sortedKeys(listed) {
				if !real[key] {
					out = append(out, fmt.Sprintf("tools.%s: 스크립트에 없는 %s: %s", tid, part.noun, key))
				}
			}
		}
	}
	return append(out, d.goSourceProblems(root)...)
}

// goSourceProblems 는 테스트가 아닌 Go 파일이 모두 정확히 한 도구의 source 에 있는지 본다.
// 새 파일의 옵션과 환경변수가 검증에서 빠지지 않게 한다 (#331).
func (d *flowData) goSourceProblems(root string) []string {
	owners := map[string][]string{}
	for _, tid := range d.tools.ordered() {
		tool := d.tools.sub(tid)
		if tool.has("source") {
			for _, name := range tool.strs("source") {
				owners[name] = append(owners[name], tid)
			}
		}
	}
	var out []string
	for _, name := range skillFiles(root) {
		if !strings.HasSuffix(name, ".go") || strings.HasSuffix(name, "_test.go") {
			continue
		}
		switch tools := owners[name]; {
		case len(tools) == 0:
			out = append(out, "tools: 어느 도구의 source 에도 없는 Go 파일: "+name)
		case len(tools) > 1:
			out = append(out, fmt.Sprintf("tools: 여러 도구의 source 에 있는 Go 파일: %s (%s)", name, strings.Join(tools, ", ")))
		}
	}
	return out
}

func (d *flowData) fileProblems(root string) []string {
	var out []string
	real, keys := skillFiles(root), d.files.ordered()
	for _, name := range real {
		if !slices.ContainsFunc(keys, func(key string) bool { return covers(key, name) }) {
			out = append(out, "files: 지도에 없는 파일: "+name)
		}
	}
	for _, key := range keys {
		if !slices.ContainsFunc(real, func(name string) bool { return covers(key, name) }) {
			out = append(out, "files: 없는 파일이다: "+key)
		}
	}
	var used []string
	for _, nid := range d.nodes.ordered() {
		for _, name := range d.nodes.sub(nid).strs("uses") {
			switch {
			case d.tools.has(name):
				tool := d.tools.sub(name)
				used = append(append(used, tool.str("path")), tool.strs("source")...)
			case d.files.has(name):
				used = append(used, name)
			default:
				out = append(out, fmt.Sprintf("%s: uses 가 도구도 파일도 아니다: %s", nid, name))
			}
		}
	}
	for _, key := range keys {
		if !slices.ContainsFunc(used, func(name string) bool { return covers(key, name) }) {
			out = append(out, "files: 어느 단계에서도 쓰지 않는다: "+key)
		}
	}
	return out
}

// listValue 는 목록으로 적은 값이다. 목록이 아니면 ok 가 false 다.
func listValue(m *yamlMap, key string) ([]string, bool) {
	if _, ok := m.get(key).([]any); !ok {
		return nil, false
	}
	return m.strs(key), true
}

// sameList 는 지도의 목록이 엔진에서 읽은 목록과 같은지 본다. found 가 false 면 엔진에서 읽지 못했다는 뜻이고,
// 그때는 지도에도 그 키가 없어야 같다.
func sameList(m *yamlMap, key string, real []string, found bool) bool {
	listed, ok := listValue(m, key)
	if !found {
		return !m.has(key)
	}
	return ok && slices.Equal(listed, real)
}

func (d *flowData) modeProblems(root string) []string {
	var out []string
	engine := readText(filepath.Join(root, "go", "engine.go"))
	var sections []string
	for _, title := range skillHeadings(readText(filepath.Join(root, "references", "banned-expressions.md")), 2).titles {
		if title != "참고 문헌" {
			sections = append(sections, title)
		}
	}
	if !sameList(d.modes, "sections", sections, true) {
		out = append(out, "modes.sections 가 금지 표현 파일의 절 제목과 다르다")
	}
	prose := proseVar.FindStringSubmatch(engine)
	var proseReal []string
	if prose != nil {
		for _, m := range quotedString.FindAllStringSubmatch(prose[1], -1) {
			proseReal = append(proseReal, m[1])
		}
	}
	if !sameList(d.modes, "prose_only", proseReal, prose != nil) {
		out = append(out, "modes.prose_only 가 Go 엔진의 proseSections 와 다르다")
	}
	var chat []string
	if noun := nounVar.FindStringSubmatch(engine); noun != nil {
		for _, section := range sections {
			if strings.HasPrefix(section, noun[1]) {
				chat = append(chat, section)
			}
		}
	}
	if !sameList(d.modes, "chat_skips", chat, true) {
		out = append(out, "modes.chat_skips 가 Go 엔진이 채팅에서 건너뛰는 절과 다르다")
	}
	profile := readText(filepath.Join(root, "go", "profile.go"))
	names := map[string]string{}
	for _, m := range kindConst.FindAllStringSubmatch(profile, -1) {
		names[m[1]] = m[2]
	}
	kinds := notationVar.FindStringSubmatch(profile)
	var notation []string
	if kinds != nil {
		for _, m := range kindRef.FindAllStringSubmatch(kinds[1], -1) {
			notation = append(notation, names[m[1]])
		}
	}
	if !sameList(d.modes, "notation", notation, kinds != nil) {
		out = append(out, "modes.notation 이 Go 엔진의 내장 표기 검사와 다르다")
	}
	return out
}

// flowProblems 는 지도의 문제를 모두 돌려준다. 지도를 읽을 수 없으면 error 다.
func flowProblems(root string) ([]string, error) {
	data, err := loadFlow(root)
	if err != nil {
		return nil, err
	}
	out := data.graphProblems()
	if len(out) > 0 { // 그래프가 깨지면 아래 검사의 메시지가 뜻을 잃는다
		return out, nil
	}
	out = append(out, data.docProblems(root)...)
	out = append(out, data.toolProblems(root)...)
	out = append(out, data.fileProblems(root)...)
	out = append(out, data.modeProblems(root)...)
	if len(out) == 0 && readText(filepath.Join(root, "references", "flow.md")) != renderFlow(data, root) {
		out = append(out, "references/flow.md 가 지도와 다르다. check-writing flow --write 로 다시 만든다")
	}
	return out, nil
}

// ── flow.md 만들기 ────────────────────────────────────────

var flowShapes = map[string]string{
	"start": `(["%s"])`, "end": `(["%s"])`, "step": `["%s"]`, "decision": `{"%s"}`, "tool": `[["%s"]]`, "gate": `{{"%s"}}`,
}

// mermaidID 는 접두사를 붙인다. style·end 같은 단계 이름은 Mermaid 예약어와 겹친다.
func mermaidID(nid string) string { return "n_" + strings.ReplaceAll(nid, "-", "_") }

func mermaidLabel(text string) string { return strings.ReplaceAll(text, `"`, "#quot;") }

func tableCell(text string) string { return strings.ReplaceAll(text, "|", `\|`) }

func (d *flowData) mermaid(fid string) []string {
	flow := d.flows.sub(fid)
	stages := flow.strs("stages")
	var mine []string
	for _, nid := range d.nodes.ordered() {
		if slices.Contains(stages, d.nodes.sub(nid).str("stage")) {
			mine = append(mine, nid)
		}
	}
	var body []string
	for number, stage := range stages {
		body = append(body, fmt.Sprintf(`  subgraph %s_%d["%s"]`, fid, number, mermaidLabel(stage)))
		for _, nid := range d.nodes.ordered() {
			node := d.nodes.sub(nid)
			if node.str("stage") == stage {
				shape, ok := flowShapes[node.str("kind")]
				if !ok {
					shape = `["%s"]`
				}
				body = append(body, "    "+mermaidID(nid)+fmt.Sprintf(shape, mermaidLabel(nid+"<br/>"+node.str("title"))))
			}
		}
		body = append(body, "  end")
	}
	outside := map[string]string{}
	for _, nid := range mine {
		for _, edge := range d.nodes.sub(nid).maps("next") {
			target := edge.str("to")
			if !slices.Contains(mine, target) {
				other := ""
				for _, ofid := range d.flows.ordered() {
					if slices.Contains(d.flows.sub(ofid).strs("stages"), d.nodes.sub(target).str("stage")) {
						other = d.flows.sub(ofid).str("title")
						break
					}
				}
				outside[target] = fmt.Sprintf(`  %s(["%s<br/>%s"])`, mermaidID(target), mermaidLabel(other), target)
			}
			arrow := "-->"
			if when := edge.str("when"); when != "" {
				arrow = fmt.Sprintf(`-->|"%s"|`, mermaidLabel(when))
			}
			body = append(body, fmt.Sprintf("  %s %s %s", mermaidID(nid), arrow, mermaidID(target)))
		}
	}
	lines := make([]string, 0, len(outside))
	for _, line := range outside {
		lines = append(lines, line)
	}
	sort.Strings(lines)
	out := append([]string{"```mermaid", "flowchart TD"}, lines...)
	return append(append(out, body...), "```")
}

func (d *flowData) usesText(node *yamlMap) string {
	var parts []string
	for _, u := range node.strs("uses") {
		if d.tools.has(u) {
			parts = append(parts, "`"+d.tools.sub(u).str("path")+"`")
		} else {
			parts = append(parts, "`"+u+"`")
		}
	}
	return strings.Join(parts, "<br>")
}

func nextText(node *yamlMap) string {
	var parts []string
	for _, edge := range node.maps("next") {
		part := "`" + edge.str("to") + "`"
		if when := edge.str("when"); when != "" {
			part += " — " + when
		}
		parts = append(parts, part)
	}
	return strings.Join(parts, "<br>")
}

func renderFlow(d *flowData, root string) string {
	checks := skillHeadings(readText(filepath.Join(root, "SKILL.md")), 2, 3)
	out := []string{
		"# dok3-writer-kr 흐름 지도", "",
		"<!-- check-writing flow --write 가 flow.yaml 에서 만든 파일이다. 손으로 고치지 않는다. -->", "",
		"요청을 받아 결과를 돌려줄 때까지 거치는 단계를 모두 적었다. 원본은 `flow.yaml` 이다.",
		"단계를 건너뛰지 않으려면 시작 단계부터 화살표를 따라간다. 갈림에서는 조건에 맞는 화살표 하나만 고른다.",
		"", "| 모양 | 뜻 |", "|---|---|",
		"| 둥근 상자 | 시작과 끝 |", "| 네모 | 사람이나 에이전트가 하는 단계 |", "| 마름모 | 갈림. 조건을 보고 한쪽으로 간다 |",
		"| 겹네모 | 스크립트를 돌리는 단계 |", "| 육각형 | 관문. 통과 조건을 채워야 다음으로 간다 |", "",
		fmt.Sprintf("흐름은 %d개, 단계는 %d개다.", len(d.flows.ordered()), len(d.nodes.ordered())), "",
	}
	for _, fid := range d.flows.ordered() {
		flow := d.flows.sub(fid)
		out = append(out, "## "+flow.str("title"), "", "시작 단계는 `"+flow.str("start")+"` 다.", "")
		out = append(append(out, d.mermaid(fid)...), "")
		for _, stage := range flow.strs("stages") {
			out = append(out, "### "+stage, "", "| 단계 | 할 일 | 문서 절 | 쓰는 것 | 다음 |", "|---|---|---|---|---|")
			for _, nid := range d.nodes.ordered() {
				node := d.nodes.sub(nid)
				if node.str("stage") != stage {
					continue
				}
				todo := node.strs("do")
				if pass := node.str("pass"); pass != "" {
					todo = append(todo, "**통과 조건**: "+pass)
				}
				var docs []string
				for _, doc := range node.strs("doc") {
					if n := checks.items[doc]; n > 0 {
						doc = fmt.Sprintf("%s (%d항목)", doc, n)
					}
					docs = append(docs, doc)
				}
				kind, _ := flowKindName(node.str("kind"))
				cells := []string{
					fmt.Sprintf("`%s`<br>%s<br>(%s)", nid, node.str("title"), kind), strings.Join(todo, "<br>"),
					strings.Join(docs, "<br>"), d.usesText(node), nextText(node),
				}
				for i, c := range cells {
					cells[i] = tableCell(c)
				}
				out = append(out, "| "+strings.Join(cells, " | ")+" |")
			}
			out = append(out, "")
		}
	}
	out = append(out, "## 도구", "")
	for _, tid := range d.tools.ordered() {
		tool := d.tools.sub(tid)
		out = append(out, fmt.Sprintf("### %s — `%s`", tool.str("title"), tool.str("path")), "", "```bash", tool.str("run"), "```", "")
		options, env := tool.sub("options"), tool.sub("env")
		if tool.has("options_from") {
			options = d.tools.sub(tool.str("options_from")).sub("options")
		}
		if tool.has("env_from") {
			env = d.tools.sub(tool.str("env_from")).sub("env")
		}
		var rows [][3]string
		for _, k := range options.ordered() {
			rows = append(rows, [3]string{"옵션", "`" + k + "`", options.str(k)})
		}
		for _, k := range env.ordered() {
			rows = append(rows, [3]string{"환경변수", "`" + k + "`", env.str(k)})
		}
		if tool.has("key_file") {
			rows = append(rows, [3]string{"키 파일", "`" + tool.str("key_file") + "`", "환경변수에 키가 없을 때 읽는다"})
		}
		exit := tool.sub("exit")
		for _, k := range exit.ordered() {
			rows = append(rows, [3]string{"종료 코드", "`" + k + "`", exit.str(k)})
		}
		out = append(out, "| 구분 | 이름 | 뜻 |", "|---|---|---|")
		for _, row := range rows {
			out = append(out, "| "+tableCell(row[0])+" | "+tableCell(row[1])+" | "+tableCell(row[2])+" |")
		}
		out = append(out, "")
	}
	modes := d.modes
	out = append(out, "## 검사기가 모드마다 보는 것", "", "| 절 | 기본 | `--chat` | `--prose` |", "|---|---|---|---|")
	for _, s := range modes.strs("sections") {
		chat, prose := "본다", "건너뛴다"
		if slices.Contains(modes.strs("chat_skips"), s) {
			chat = "건너뛴다"
		}
		if slices.Contains(modes.strs("prose_only"), s) {
			prose = "본다"
		}
		out = append(out, fmt.Sprintf("| %s | 본다 | %s | %s |", s, chat, prose))
	}
	for _, n := range modes.strs("notation") {
		out = append(out, fmt.Sprintf("| 표기 검사: %s | 프로필이 정한다 | 프로필이 정한다 | 프로필이 정한다 |", n))
	}
	source := modes.sub("source")
	out = append(out,
		"| 긴 문장 경고 | 본다 | 본다 | 건너뛴다 |", "",
		"`--source` 를 주면 원문 대조를 더한다.", "",
		"| 구분 | 내용 |", "|---|---|",
		"| 오류 | "+tableCell(source.str("errors"))+" |", "| 경고 | "+tableCell(source.str("warnings"))+" |",
		"| 줄 수 | "+tableCell(source.str("lines"))+" |", "",
		"## 파일", "", "| 경로 | 구실 |", "|---|---|",
	)
	for _, k := range d.files.ordered() {
		out = append(out, "| `"+k+"` | "+tableCell(d.files.str(k))+" |")
	}
	out = append(out, "",
		"## 지도를 고칠 때", "",
		"1. `flow.yaml` 을 고친다.",
		"2. `bash <스킬경로>/scripts/check-writing flow --write` 로 이 파일을 다시 만든다.",
		"3. `bash <스킬경로>/scripts/check-writing flow --check` 로 빠진 것이 없는지 본다.",
		"",
		"검증은 다음 가운데 하나라도 어긋나면 실패한다.", "",
		"- `SKILL.md` 의 절이 어느 단계에도 연결되지 않았다.",
		"- 도구에 있는 옵션이나 환경변수가 지도에 없다. 어느 도구에도 속하지 않은 Go 파일이 있다.",
		"- 스킬 폴더에 지도가 모르는 파일이 있다.",
		"- 시작에서 닿지 않거나 끝으로 이어지지 않는 단계가 있다.",
		"- 검사 모드의 절 목록이 금지 표현 파일이나 Go 엔진과 다르다.",
		"- 이 파일이 `flow.yaml` 과 다르다.",
	)
	return strings.Join(out, "\n") + "\n"
}
