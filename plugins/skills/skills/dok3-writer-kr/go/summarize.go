package main

import (
	"fmt"
	"io"
	"regexp"
	"strconv"
	"strings"
	"unicode/utf8"
)

// check-writing summarize (#331, 원래 upstage_summarize.py, #118). LLM 요약 → 글 검사와 원문 대조 →
// 오류나 긴 줄이 남으면 그 목록과 원문을 붙여 한 번 더 고친다 → 그래도 줄 수가 넘치면 앞에서 --lines 줄만 남긴다.
// 결과는 요약 후보다. 경고로 남은 수치는 부른 쪽이 원문과 맞춰 본다.
// 긴 원문은 단락 경계에서 chunkChars 이하로 나눠 부분 요약을 만든 뒤 합쳐 다시 요약한다. 대조는 언제나 원문 전체와 한다.
//
// 종료 코드: 0 요약 완료(검사 오류 0), 1 요약했지만 검사 오류가 남음, 2 실행 불가

const summarizeUsage = `check-writing summarize — LLM 요약과 원문 대조
Usage: check-writing summarize [--lines N] [-o FILE] [--chat] [--profile 이름] FILE
  FILE           요약할 원문. - 는 표준 입력
  --lines N      요약 줄 수 상한 (기본 3)
  -o, --output   요약을 쓸 파일 (기본: 표준 출력)
  --chat         채팅 대화체
  --profile P    표기 프로필 (기본 doksam)
키와 엔드포인트는 proofread 와 같다`

// summaryMaxLen 은 요약 한 줄 길이 기준이다. 검사기의 긴 문장 경고 기준과 같다.
const summaryMaxLen = 60

// chunkChars 는 한 번에 보내는 원문 글자 수다. 넘으면 나눠 요약한다.
// 모델 한도가 아니라 응답 품질·시간을 보고 정한 보수적인 값이다. 테스트가 바꾼다.
var chunkChars = 12_000

const summarizeSystem = `너는 한국어 요약자다. 원문에서 독자가 알아야 할 것만 골라 {lines}줄로 쓴다.

줄 구성
{layout}

지킬 것
- 요약은 고르는 일이다. 원문을 다 담지 않는다. 줄을 늘리거나 쉼표·~며·~고 로 이어 붙이지 않는다.
- 한 줄은 "- " 로 시작하는 한 문장이고 {max_len}자 안팎이다.
- 원문에 없는 내용·해석·평가·추측을 더하지 않는다.
- 옮기는 수치·날짜·시각·이름·이슈 번호·경로·명령은 원문 표기 그대로 쓴다. 반올림하거나 단위를 바꾸지 않는다.
- 원문이 확인하지 못했다고 한 것은 그렇게 쓴다.
{style}
- 아래 금지 표현을 쓰지 않는다.

금지 표현 (왼쪽 → 오른쪽)
{banned}

예시 (세 줄)
원문: 로그인 API 응답이 2026-03-02 부터 평균 2.1초로 느려졌다. 세션 테이블에 인덱스가 없어 전체를 조회한다.
인덱스를 추가하면 0.2초가 된다. 2026-03-05 에 인덱스를 추가한다. 캐시 도입은 비용을 확인한 뒤 정한다.
요약:
- 2026-03-05 에 세션 테이블 인덱스를 추가해 로그인 지연을 고친다.
- 인덱스가 없어 2026-03-02 부터 응답이 평균 2.1초다.
- 캐시 도입은 비용을 확인한 뒤 정한다.

출력은 요약 본문만 쓴다. 머리말·제목·코드 펜스를 쓰지 않는다.`

var summaryLayouts = map[int]string{
	1: "- 1줄: 결론 하나. 원문이 정한 것이나 결과다.",
	2: "- 1줄: 결론 (정한 것·결과)\n- 2줄: 할 일·미결. 없으면 핵심 근거",
	3: "- 1줄: 결론 (정한 것·결과)\n- 2줄: 핵심 근거나 원인\n- 3줄: 할 일·미결. 없으면 다음 근거",
}

const summaryLayoutMany = "- 1줄: 결론 (정한 것·결과)\n- 이어서 근거를 중요한 순서로\n- 마지막 줄: 할 일·미결"

const (
	summaryStyleDoc  = "- 문장은 ~한다·~이다 로 끝낸다. ~함·~임·~됨 으로 끝내지 않는다."
	summaryStyleChat = "- 채팅 대화체로 쓴다. ~요·~함 같은 종결을 써도 된다."
)

const summaryPart = `아래는 긴 글의 {index}/{total} 부분이다. 이 부분의 결론·근거·할 일·미결을 원문 표기 그대로
"- " 로 시작하는 줄 {lines}개 이하로 뽑는다. 다른 부분은 보지 못하니 짐작해 잇지 않는다.

---
{text}`

const summaryFinal = `아래는 한 글을 부분별로 요약한 것이다. 이것을 합쳐 전체 요약을 쓴다.

---
{text}`

const summaryRetry = `아래 요약에 검사 오류가 있다. 오류만 고치고 나머지는 그대로 둔다.
원문에 없는 값은 원문 값으로 고치거나 그 줄에서 뺀다. 긴 줄은 덜 중요한 내용을 빼서 줄인다.
줄 수는 {lines}줄 이하로 맞추고, 줄 구성은 처음 지시를 따른다.

오류
{errors}

---
원문
{source}

---
요약
{summary}`

func summaryLayout(lines int) string {
	if layout, ok := summaryLayouts[lines]; ok {
		return layout
	}
	return summaryLayoutMany
}

var paragraphBreak = regexp.MustCompile(`\n[ \t]*\n`)

// chunks 는 단락 경계에서 limit 글자 이하 묶음으로 나눈다. 한 단락이 넘치면 줄, 줄도 넘치면 글자 수로 자른다.
func chunks(text string, limit int) []string {
	var units []string
	for _, para := range paragraphBreak.Split(strings.TrimSpace(text), -1) {
		if utf8.RuneCountInString(para) <= limit {
			units = append(units, para)
			continue
		}
		for _, line := range strings.Split(para, "\n") {
			runes := []rune(line)
			for i := 0; i < len(runes); i += limit {
				units = append(units, string(runes[i:min(i+limit, len(runes))]))
			}
		}
	}
	var out []string
	current := ""
	for _, unit := range units {
		if current != "" && utf8.RuneCountInString(current)+2+utf8.RuneCountInString(unit) > limit {
			out = append(out, current)
			current = unit
		} else if current != "" {
			current += "\n\n" + unit
		} else {
			current = unit
		}
	}
	if current != "" {
		out = append(out, current)
	}
	return out
}

// keepLines 는 빈 줄을 뺀 앞 lines 줄만 남긴다. 줄 구성상 앞줄이 결론이다.
func keepLines(summary string, lines int) string {
	var kept []string
	for _, line := range strings.Split(summary, "\n") {
		if strings.TrimSpace(line) != "" && len(kept) < lines {
			kept = append(kept, strings.TrimRight(line, "\r"))
		}
	}
	return strings.Join(kept, "\n")
}

// summarizeText 는 (요약, 재시도 때 붙일 근거) 를 돌려준다. 나눠 요약했으면 근거는 부분 요약을 이은 것이다.
func summarizeText(complete completer, system, text string, lines, budget int) (string, string, error) {
	parts := chunks(text, chunkChars)
	if len(parts) <= 1 {
		summary, err := complete(system, text, budget)
		return summary, text, err
	}
	partials := make([]string, len(parts))
	for i, part := range parts {
		prompt := fill(summaryPart, map[string]string{"index": strconv.Itoa(i + 1), "total": strconv.Itoa(len(parts)),
			"lines": strconv.Itoa(max(lines, 5)), "text": part})
		var err error
		if partials[i], err = complete(system, prompt, budget); err != nil {
			return "", "", err
		}
	}
	joined := strings.Join(partials, "\n\n")
	summary, err := complete(system, fill(summaryFinal, map[string]string{"text": joined}), budget)
	return summary, joined, err
}

func runSummarize(args []string, rules string, stdin io.Reader, stdout, stderr io.Writer) int {
	return summarize(args, rules, stdin, stdout, stderr, nil)
}

func summarize(args []string, rules string, stdin io.Reader, stdout, stderr io.Writer, override completer) int {
	opts := llmOptions{lines: 3}
	for i := 0; i < len(args); i++ {
		arg := args[i]
		switch {
		case arg == "--help" || arg == "-h":
			fmt.Fprintln(stdout, summarizeUsage)
			return 0
		case arg == "-o" || arg == "--output" || arg == "--profile" || arg == "--lines":
			if i+1 >= len(args) {
				return usageError(stderr, "summarize", arg+" 값이 없다")
			}
			i++
			switch arg {
			case "--profile":
				opts.profile = args[i]
			case "--lines":
				n, err := strconv.Atoi(args[i])
				if err != nil || n < 1 {
					return usageError(stderr, "summarize", "--lines 는 1 이상이어야 한다")
				}
				opts.lines = n
			default:
				opts.output = args[i]
			}
		case arg == "--chat":
			opts.chat = true
		case strings.HasPrefix(arg, "-") && arg != "-":
			return usageError(stderr, "summarize", "알 수 없는 옵션: "+arg)
		case opts.path != "":
			return usageError(stderr, "summarize", "파일은 하나만 준다")
		default:
			opts.path = arg
		}
	}
	if opts.path == "" {
		return usageError(stderr, "summarize", "요약할 원문을 지정한다. 표준 입력은 - 를 쓴다")
	}
	job := prepareLLM(opts.path, rules, opts.profile, stdin, stderr, override)
	if job == nil {
		return 2
	}
	style := summaryStyleDoc
	if opts.chat {
		style = summaryStyleChat
	}
	system := fill(summarizeSystem, map[string]string{"lines": strconv.Itoa(opts.lines), "layout": summaryLayout(opts.lines),
		"max_len": strconv.Itoa(summaryMaxLen), "style": style, "banned": bannedList(job.specs, opts.chat)})
	source := newSourceFacts(job.text)
	mode := CheckMode{Chat: opts.chat, MaxLen: summaryMaxLen}
	checked := func(summary string) ([]Finding, []Finding) {
		found := withSummaryChecks(job.engine.check(summary, mode), summary, source, opts.lines)
		if strings.TrimSpace(summary) == "" {
			found = append(found, newFinding(1, levelError, "요약 내용", "빈 요약", "원문에서 요약문을 작성한다", ""))
		}
		return found, errorFindings(found)
	}
	budget := max(minMaxTokens, opts.lines*300+512)
	summary, basis, err := summarizeText(job.complete, system, job.text, opts.lines, budget)
	if err != nil {
		fmt.Fprintf(stderr, "LLM 호출 실패: %v\n", err)
		return 2
	}
	final, errs := checked(summary)
	// 원문에 없는 수치 경고는 세거나 계산한 값일 수 있어 다시 고치게 하지 않는다. 긴 줄은 요약 실패라 고치게 한다.
	fix := errs
	for _, f := range final {
		if f.Kind == "긴 문장" {
			fix = append(fix, f)
		}
	}
	if len(fix) > 0 {
		retry := fill(summaryRetry, map[string]string{"errors": findingsText(fix), "lines": strconv.Itoa(opts.lines),
			"source": basis, "summary": summary})
		if summary, err = job.complete(system, retry, budget); err != nil {
			fmt.Fprintf(stderr, "LLM 호출 실패: %v\n", err)
			return 2
		}
		final, errs = checked(summary)
	}
	for _, f := range errs {
		if f.Kind == "요약 분량" {
			// 줄 구성상 앞줄이 결론이라 넘친 줄은 뒤에서 버린다 (2026-11-13 실측: 한 줄 요청에 재시도 뒤에도 2줄).
			summary = keepLines(summary, opts.lines)
			final, _ = checked(summary)
			break
		}
	}
	return deliver(summary, opts.output, final, stdout, stderr)
}
