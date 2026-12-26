// check-writing 은 dok3-writer-kr 의 한국어 글 검사기다 (#117). --source 는 요약을 원문과 대조한다 (#118).
//
// 표준 라이브러리만 쓴다. 외부 모듈이 없어 첫 빌드에 네트워크가 필요 없고 몇 초 안에 끝난다.
// Rust 판(#115)은 release 빌드가 CPU 를 오래 점유해 Go 로 옮겼다.
package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"unicode/utf8"
)

const version = "0.4.0"

const usage = `dok3-writer-kr 글 검사기
Usage: check-writing [--chat] [--prose] [--strict] [--max-len N] [--rules FILE] [--profile 이름] [--json]
                     [--source 원문] [--lines N] FILE...
  -             표준 입력
  --chat        채팅 답장. 명사형 종결(~함·~임)을 보지 않는다
  --prose       소설·에세이 같은 문학 산문. 피동형·중복 수식·일본어 투·영어 번역투만 보고 긴 문장 경고를 끈다
  --source F    요약을 원문 F 와 대조한다. 날짜·시각·이슈 번호·코드·URL 이 원문에 없으면 오류, 수치는 경고
  --lines N     요약 줄 수(제목·빈 줄 제외)가 N 을 넘으면 오류
  --rules F     금지 표현 표. 지정하지 않으면 환경변수 CHECK_WRITING_RULES, 실행 파일 위쪽의 references/ 순으로 찾는다
  --profile P   표기 프로필. 규칙 파일 옆 profiles/P.md 를 읽는다(.md 경로도 된다). 기본 doksam
심각도: 오류 → 종료 코드 1, 경고 → --strict 일 때만 1, 참고 → 종료 코드에 영향 없음
종료 코드: 0 오류 없음, 1 글 검사 위반, 2 실행 불가

하위 명령 (check-writing [--rules FILE] <명령> --help 로 자세히 본다)
  proofread     LLM 1차 교정과 검사
  summarize     LLM 요약과 원문 대조
  flow          흐름 지도 검증과 flow.md 생성
  score         글쓰기 과제 채점`

// subcommand 는 검사 말고 다른 일을 하는 하위 명령이다. rules 는 금지 표현 표의 경로다.
type subcommand func(args []string, rules string, stdin io.Reader, stdout, stderr io.Writer) int

var subcommands = map[string]subcommand{
	"proofread": runProofread,
	"summarize": runSummarize,
	"flow":      runFlow,
	"score":     runScore,
}

// splitSubcommand 는 앞에 온 --rules 를 떼고 하위 명령을 찾는다. bash 래퍼가 --rules 를 맨 앞에 붙인다.
func splitSubcommand(args []string) (subcommand, string, []string) {
	rules, rest := "", args
	for len(rest) > 0 {
		if value, ok := strings.CutPrefix(rest[0], "--rules="); ok {
			rules, rest = value, rest[1:]
		} else if rest[0] == "--rules" && len(rest) > 1 {
			rules, rest = rest[1], rest[2:]
		} else {
			break
		}
	}
	if len(rest) == 0 || subcommands[rest[0]] == nil {
		return nil, "", nil
	}
	if rules == "" {
		rules = defaultRules()
	}
	return subcommands[rest[0]], rules, rest[1:]
}

type options struct {
	paths   []string
	rules   string
	chat    bool
	prose   bool
	strict  bool
	maxLen  int
	json    bool
	source  string
	lines   int
	profile string
}

func (o *options) mode() CheckMode {
	return CheckMode{Chat: o.chat, Prose: o.prose, MaxLen: o.maxLen}
}

var errHelp = errors.New("help")

func marshal(value any) ([]byte, error) {
	var buf bytes.Buffer
	encoder := json.NewEncoder(&buf)
	encoder.SetEscapeHTML(false)
	if err := encoder.Encode(value); err != nil {
		return nil, err
	}
	return bytes.TrimRight(buf.Bytes(), "\n"), nil
}

func defaultRules() string {
	// 윈도우처럼 bash 래퍼 없이 실행 파일을 바로 부를 때 규칙 파일 위치를 알려 준다 (#137).
	if path := os.Getenv("CHECK_WRITING_RULES"); path != "" {
		return path
	}
	if executable, err := os.Executable(); err == nil {
		dir := filepath.Dir(executable)
		for range 2 {
			dir = filepath.Dir(dir)
			if path := filepath.Join(dir, "references", "banned-expressions.md"); fileExists(path) {
				return path
			}
		}
	}
	return filepath.Join("..", "references", "banned-expressions.md")
}

func fileExists(path string) bool {
	info, err := os.Stat(path)
	return err == nil && !info.IsDir()
}

func positive(name, value string) (int, error) {
	n, err := strconv.Atoi(value)
	if err != nil || n <= 0 {
		return 0, fmt.Errorf("%s 은 양의 정수여야 한다", name)
	}
	return n, nil
}

func parseArgs(args []string, stdout io.Writer) (*options, error) {
	opts := &options{rules: defaultRules(), maxLen: 60}
	var expanded []string
	for _, arg := range args {
		if key, value, ok := strings.Cut(arg, "="); ok && (key == "--max-len" || key == "--rules" || key == "--source" || key == "--lines" || key == "--profile") {
			expanded = append(expanded, key, value)
		} else {
			expanded = append(expanded, arg)
		}
	}
	next := func(i *int, name string) (string, error) {
		if *i+1 >= len(expanded) {
			return "", fmt.Errorf("%s 값이 없다", name)
		}
		*i++
		return expanded[*i], nil
	}
	for i := 0; i < len(expanded); i++ {
		arg := expanded[i]
		switch {
		case arg == "--help" || arg == "-h":
			fmt.Fprintln(stdout, usage)
			return nil, errHelp
		case arg == "--version" || arg == "-V":
			fmt.Fprintln(stdout, "check-writing", version)
			return nil, errHelp
		case arg == "--chat":
			opts.chat = true
		case arg == "--prose":
			opts.prose = true
		case arg == "--strict":
			opts.strict = true
		case arg == "--json":
			opts.json = true
		case arg == "--rules":
			value, err := next(&i, "--rules")
			if err != nil {
				return nil, err
			}
			opts.rules = value
		case arg == "--profile":
			value, err := next(&i, "--profile")
			if err != nil {
				return nil, err
			}
			opts.profile = value
		case arg == "--max-len":
			value, err := next(&i, "--max-len")
			if err != nil {
				return nil, err
			}
			if opts.maxLen, err = positive("--max-len", value); err != nil {
				return nil, err
			}
		case arg == "--source":
			value, err := next(&i, "--source")
			if err != nil {
				return nil, err
			}
			opts.source = value
		case arg == "--lines":
			value, err := next(&i, "--lines")
			if err != nil {
				return nil, err
			}
			if opts.lines, err = positive("--lines", value); err != nil {
				return nil, err
			}
		case arg == "--":
			opts.paths = append(opts.paths, expanded[i+1:]...)
			i = len(expanded)
		case arg == "-":
			opts.paths = append(opts.paths, arg)
		case strings.HasPrefix(arg, "-"):
			return nil, fmt.Errorf("알 수 없는 옵션: %s", arg)
		default:
			opts.paths = append(opts.paths, arg)
		}
	}
	if len(opts.paths) == 0 {
		return nil, errors.New("검사할 파일을 지정한다. 표준 입력은 - 를 쓴다")
	}
	if opts.source == "-" && slices.Contains(opts.paths, "-") {
		return nil, errors.New("원문과 요약을 모두 표준 입력으로 받을 수 없다")
	}
	return opts, nil
}

func readInput(path string, stdin io.Reader) (string, error) {
	if path == "-" {
		data, err := io.ReadAll(stdin)
		if err != nil {
			return "", fmt.Errorf("표준 입력: %w", err)
		}
		return decode("표준 입력", data)
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return "", fmt.Errorf("%s: 파일을 읽을 수 없다: %w", path, err)
	}
	return decode(path, data)
}

// decode 는 윈도우 편집기가 붙이는 BOM 을 떼고, UTF-8 이 아닌 글(CP949 등)은 엉뚱한 결과 대신 실행 불가로 알린다 (#137).
func decode(name string, data []byte) (string, error) {
	if !utf8.Valid(data) {
		return "", fmt.Errorf("%s: UTF-8 이 아니다. UTF-8 로 저장한 뒤 다시 검사한다", name)
	}
	return strings.TrimPrefix(string(data), "\uFEFF"), nil
}

func report(opts *options, stdin io.Reader, stdout io.Writer) (int, error) {
	specs, err := loadRules(opts.rules)
	if err != nil {
		return 0, err
	}
	profile, err := loadProfile(opts.profile, opts.rules)
	if err != nil {
		return 0, err
	}
	engine, err := newProfileEngine(specs, profile)
	if err != nil {
		return 0, err
	}
	type fileReport struct {
		Path     string    `json:"path"`
		Findings []Finding `json:"findings"`
	}
	var source *sourceFacts
	if opts.source != "" {
		text, err := readInput(opts.source, stdin)
		if err != nil {
			return 0, err
		}
		source = newSourceFacts(text)
	}
	errorsCount, warnings, notes := 0, 0, 0
	var reports []fileReport
	for _, path := range opts.paths {
		name := path
		if path == "-" {
			name = "<stdin>"
		}
		text, err := readInput(path, stdin)
		if err != nil {
			return 0, err
		}
		findings := withSummaryChecks(engine.check(text, opts.mode()), text, source, opts.lines)
		for _, f := range findings {
			switch f.Level {
			case levelError:
				errorsCount++
			case levelNote:
				notes++
			default:
				warnings++
			}
			if !opts.json {
				fmt.Fprintf(stdout, "%s:%d: %s [%s] '%s' — %s  | %s\n", name, f.Line, f.Level, f.Kind, f.Match, f.Hint, f.Context)
			}
		}
		reports = append(reports, fileReport{name, findings})
	}
	if opts.json {
		data, err := marshal(map[string]any{"files": reports, "errors": errorsCount, "warnings": warnings, "notes": notes})
		if err != nil {
			return 0, err
		}
		fmt.Fprintln(stdout, string(data))
	} else {
		suffix := ""
		if opts.strict {
			suffix = " (--strict)"
		}
		if notes > 0 {
			suffix = fmt.Sprintf(", 참고 %d건", notes) + suffix
		}
		fmt.Fprintf(stdout, "오류 %d건, 경고 %d건%s\n", errorsCount, warnings, suffix)
	}
	if errorsCount > 0 || (opts.strict && warnings > 0) {
		return 1, nil
	}
	return 0, nil
}

func run(args []string, stdin io.Reader, stdout, stderr io.Writer) int {
	if command, rules, rest := splitSubcommand(args); command != nil {
		return command(rest, rules, stdin, stdout, stderr)
	}
	opts, err := parseArgs(args, stdout)
	if errors.Is(err, errHelp) {
		return 0
	}
	if err == nil {
		var code int
		if code, err = report(opts, stdin, stdout); err == nil {
			return code
		}
	}
	fmt.Fprintf(stderr, "check-writing: %v\n", err)
	return 2
}

func main() {
	os.Exit(run(os.Args[1:], os.Stdin, os.Stdout, os.Stderr))
}
