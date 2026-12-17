package main

import (
	"fmt"
	"io"
	"regexp"
	"strings"
	"unicode/utf8"
)

// check-writing proofread (#331, 원래 upstage_proofread.py). LLM 교정 → 검사 → 오류가 남으면 그 목록을 붙여
// 한 번 더 교정 → 최종 검사 결과와 함께 낸다. 결과는 교정 후보다. 뜻이 바뀌지 않았는지는 부른 쪽이 원문과 비교한다.
// 금지 표현은 references/banned-expressions.md 를 그대로 프롬프트에 넣는다. 목록을 여기에 따로 두지 않는다.
//
// 종료 코드: 0 교정 완료(검사 오류 0), 1 교정했지만 검사 오류가 남음, 2 실행 불가

const proofreadUsage = `check-writing proofread — LLM 1차 교정과 검사
Usage: check-writing proofread [-o FILE] [--chat] [--profile 이름] FILE
  FILE           교정할 글. - 는 표준 입력
  -o, --output   고친 글을 쓸 파일 (기본: 표준 출력)
  --chat         채팅 대화체 (~요 유지)
  --profile P    표기 프로필 (기본 doksam)
키: UPSTAGE_API_KEY, 없으면 ~/workspace/.env.toml. WRITER_LLM_BASE_URL·WRITER_LLM_MODEL 을 주면 그 엔드포인트를 부른다`

const proofreadSystem = `너는 한국어 교정자다. 아래 규칙으로 글을 고친다.

지킬 것
- 뜻과 사실(수치·날짜·이름·이슈 번호·경로)은 바꾸지 않는다. 내용을 더하거나 빼지 않는다.
- 코드 블록, ` + "`인라인 코드`" + `, 표 안의 값, 인용(>), URL, Markdown 문법은 그대로 둔다.
- 한 문장에 생각 하나. 길면 마침표로 나눈다.
- 아래 금지 표현은 대체 표현으로 바꾼다. "현상이 발생한다" 같은 말은 증상을 직접 쓴다.
{style}

금지 표현 (왼쪽 → 오른쪽)
{banned}

출력은 고친 글 전체만 쓴다. 설명·머리말·코드 펜스로 감싸기를 하지 않는다.`

const (
	styleDoc    = "- 문체는 원문을 따른다. ~함·~임·~됨 으로 끝내지 않는다."
	stylePolite = "- 이 글은 ~합니다 체다. 모든 문장을 ~합니다·~습니다 로 끝낸다. ~한다·~이다 로 바꾸지 않는다."
	stylePlain  = "- 이 글은 ~한다 문어체다. 모든 문장을 ~한다·~이다 로 끝낸다."
	styleChat   = "- 채팅 대화체다. ~요·~함 같은 종결은 그대로 둔다."
)

var (
	politeEnd = regexp.MustCompile(`(니다|세요|까요)[.?!]?[` + space + `]*$`)
	plainEnd  = regexp.MustCompile(`다\.[` + space + `]*$`)
)

// docStyle 은 원문에서 많이 쓴 종결을 세어 문체를 명시한다.
// "원문을 따른다" 만 주면 Solar 가 ~합니다 체를 ~한다 로 바꾼다
// (2026-10-04 에이전트 시험에서 README 단락이 그렇게 바뀌었다).
func docStyle(text string) string {
	polite, plain := 0, 0
	for _, line := range proseLines(text) {
		if line.Heading {
			continue
		}
		for _, sentence := range sentences(line.Clean) {
			switch {
			case politeEnd.MatchString(sentence):
				polite++
			case plainEnd.MatchString(sentence):
				plain++
			}
		}
	}
	switch {
	case polite > plain:
		return stylePolite
	case plain > polite:
		return stylePlain
	}
	return styleDoc
}

type llmOptions struct {
	path, output, profile string
	chat                  bool
	lines                 int
}

func runProofread(args []string, rules string, stdin io.Reader, stdout, stderr io.Writer) int {
	return proofread(args, rules, stdin, stdout, stderr, nil)
}

func proofread(args []string, rules string, stdin io.Reader, stdout, stderr io.Writer, override completer) int {
	var opts llmOptions
	for i := 0; i < len(args); i++ {
		arg := args[i]
		switch {
		case arg == "--help" || arg == "-h":
			fmt.Fprintln(stdout, proofreadUsage)
			return 0
		case arg == "-o" || arg == "--output":
			if i+1 >= len(args) {
				return usageError(stderr, "proofread", arg+" 값이 없다")
			}
			i++
			opts.output = args[i]
		case arg == "--profile":
			if i+1 >= len(args) {
				return usageError(stderr, "proofread", arg+" 값이 없다")
			}
			i++
			opts.profile = args[i]
		case arg == "--chat":
			opts.chat = true
		case strings.HasPrefix(arg, "-") && arg != "-":
			return usageError(stderr, "proofread", "알 수 없는 옵션: "+arg)
		case opts.path != "":
			return usageError(stderr, "proofread", "파일은 하나만 준다")
		default:
			opts.path = arg
		}
	}
	if opts.path == "" {
		return usageError(stderr, "proofread", "교정할 파일을 지정한다. 표준 입력은 - 를 쓴다")
	}
	job := prepareLLM(opts.path, rules, opts.profile, stdin, stderr, override)
	if job == nil {
		return 2
	}
	style := styleChat
	if !opts.chat {
		style = docStyle(job.text)
	}
	system := fill(proofreadSystem, map[string]string{"style": style, "banned": bannedList(job.specs, opts.chat)})
	mode := CheckMode{Chat: opts.chat, MaxLen: 60}
	budget := utf8.RuneCountInString(job.text)*2 + 512
	fixed, err := job.complete(system, job.text, budget)
	if err == nil {
		if left := errorFindings(job.engine.check(fixed, mode)); len(left) > 0 {
			retry := "아래 글에 금지 표현이 남았다. 이것만 고치고 나머지는 그대로 둔다.\n\n" + findingsText(left) + "\n\n---\n" + fixed
			fixed, err = job.complete(system, retry, budget)
		}
	}
	if err != nil {
		fmt.Fprintf(stderr, "LLM 호출 실패: %v\n", err)
		return 2
	}
	return deliver(fixed, opts.output, job.engine.check(fixed, mode), stdout, stderr)
}

func usageError(stderr io.Writer, command, message string) int {
	fmt.Fprintf(stderr, "check-writing %s: %s. 사용법은 check-writing %s --help\n", command, message, command)
	return 2
}
