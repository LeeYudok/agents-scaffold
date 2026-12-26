package main

import (
	"bufio"
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"time"
)

// LLM 호출 (#331, 원래 upstage_proofread.py). Upstage Solar 나 OpenAI 호환 사내 엔드포인트(#137)를 부른다.
// 본문이 외부 API 로 나간다. 엔드포인트가 어디든 시크릿처럼 보이는 문자열이 있으면 보내지 않는다.
// 고객 데이터·비공개 문서인지는 판단할 수 없다 — 부르는 쪽이 정한다.

const (
	upstageModel = "solar-pro4"
	// solar-pro4 는 reasoning 과 본문이 토큰 상한을 함께 쓴다. 너무 낮으면 본문이 잘린다.
	minMaxTokens = 1024
	llmTimeout   = 120 * time.Second
)

// upstageAPI 는 기본 엔드포인트다. 테스트가 바꿔 끼운다.
var upstageAPI = "https://api.upstage.ai/v1/chat/completions"

var secretPattern = regexp.MustCompile(`glpat-|ghp_|github_pat_|sk-[A-Za-z0-9]{20}|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY`)

const secretRefusal = "시크릿처럼 보이는 문자열이 있어 외부 API 로 보내지 않는다"

// completer 는 시스템 지시와 본문을 보내고 모델의 답을 받는다. 테스트가 가짜로 바꿔 끼운다.
type completer func(system, user string, maxTokens int) (string, error)

type llmClient struct {
	url, model, key string
	http            *http.Client
}

// newLLM 은 엔드포인트를 고른다. WRITER_LLM_BASE_URL 을 주면 그 OpenAI 호환 엔드포인트, 아니면 Upstage 다.
// 사내 엔드포인트에는 WRITER_LLM_API_KEY 만 보낸다. Upstage 키를 다른 호스트로 보내지 않는다.
// 부를 수 없으면 그 이유를 오류로 돌려준다.
func newLLM() (*llmClient, error) {
	client := &http.Client{Timeout: llmTimeout}
	base := strings.TrimRight(strings.TrimSpace(os.Getenv("WRITER_LLM_BASE_URL")), "/")
	if base == "" {
		key, err := upstageKey()
		if err != nil {
			return nil, err
		}
		if key == "" {
			return nil, errors.New("UPSTAGE_API_KEY 가 없다 (환경변수 또는 ~/workspace/.env.toml)")
		}
		return &llmClient{upstageAPI, upstageModel, key, client}, nil
	}
	model := strings.TrimSpace(os.Getenv("WRITER_LLM_MODEL"))
	if model == "" {
		return nil, errors.New("WRITER_LLM_BASE_URL 을 지정하면 WRITER_LLM_MODEL 도 지정한다")
	}
	return &llmClient{base + "/chat/completions", model, os.Getenv("WRITER_LLM_API_KEY"), client}, nil
}

// upstageKey 는 환경변수 UPSTAGE_API_KEY, 없으면 ~/workspace/.env.toml 의 최상위나 [llm] 표의 값을 읽는다.
func upstageKey() (string, error) {
	if key := os.Getenv("UPSTAGE_API_KEY"); key != "" {
		return key, nil
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return "", nil
	}
	path := filepath.Join(home, "workspace", ".env.toml")
	data, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return "", nil
	} else if err != nil {
		return "", err
	}
	values, err := tomlStrings(string(data))
	if err != nil {
		return "", fmt.Errorf("%s: %w", path, err)
	}
	if key := values["UPSTAGE_API_KEY"]; key != "" {
		return key, nil
	}
	return values["llm.UPSTAGE_API_KEY"], nil
}

var (
	tomlTable = regexp.MustCompile(`^\[([A-Za-z0-9_.-]+)\]$`)
	tomlPair  = regexp.MustCompile(`^([A-Za-z0-9_-]+)\s*=\s*(.*)$`)
)

// tomlStrings 는 TOML 의 `키 = "문자열"` 줄만 읽어 `표.키` 이름으로 돌려준다.
// 키 파일에는 문자열 값만 있어 표준 라이브러리로 충분하다. 문자열이 아닌 값과 배열 표는 건너뛴다.
func tomlStrings(text string) (map[string]string, error) {
	out := map[string]string{}
	table := ""
	scanner := bufio.NewScanner(strings.NewReader(strings.TrimPrefix(text, "\uFEFF")))
	for number := 1; scanner.Scan(); number++ {
		line := strings.TrimSpace(scanner.Text())
		if line == "" || strings.HasPrefix(line, "#") || strings.HasPrefix(line, "[[") {
			continue
		}
		if m := tomlTable.FindStringSubmatch(line); m != nil {
			table = m[1] + "."
			continue
		}
		m := tomlPair.FindStringSubmatch(line)
		if m == nil {
			continue
		}
		value, ok, err := tomlString(m[2])
		if err != nil {
			return nil, fmt.Errorf("%d행: %w", number, err)
		}
		if ok {
			out[table+m[1]] = value
		}
	}
	return out, scanner.Err()
}

// tomlString 은 큰따옴표(이스케이프 있음)나 작은따옴표(그대로) 문자열을 푼다. 뒤의 주석은 버린다.
func tomlString(raw string) (string, bool, error) {
	switch {
	case strings.HasPrefix(raw, `"`):
		for end := 1; end < len(raw); end++ {
			if raw[end] == '\\' {
				end++
				continue
			}
			if raw[end] == '"' {
				value, err := strconv.Unquote(raw[:end+1])
				return value, err == nil, err
			}
		}
		return "", false, errors.New("닫히지 않은 문자열")
	case strings.HasPrefix(raw, "'"):
		end := strings.IndexByte(raw[1:], '\'')
		if end < 0 {
			return "", false, errors.New("닫히지 않은 문자열")
		}
		return raw[1 : end+1], true, nil
	}
	return "", false, nil
}

type chatMessage struct {
	Role    string `json:"role"`
	Content string `json:"content"`
}

func (c *llmClient) complete(system, user string, maxTokens int) (string, error) {
	body, err := json.Marshal(struct {
		Model       string        `json:"model"`
		Temperature int           `json:"temperature"`
		MaxTokens   int           `json:"max_tokens"`
		Messages    []chatMessage `json:"messages"`
	}{c.model, 0, max(maxTokens, minMaxTokens), []chatMessage{{"system", system}, {"user", user}}})
	if err != nil {
		return "", err
	}
	req, err := http.NewRequest(http.MethodPost, c.url, bytes.NewReader(body))
	if err != nil {
		return "", err
	}
	req.Header.Set("Content-Type", "application/json")
	if c.key != "" {
		req.Header.Set("Authorization", "Bearer "+c.key)
	}
	resp, err := c.http.Do(req)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(resp.Body)
	if err != nil {
		return "", err
	}
	if resp.StatusCode/100 != 2 {
		return "", fmt.Errorf("HTTP %d: %s", resp.StatusCode, firstRunes(strings.TrimSpace(string(data)), 200))
	}
	var reply struct {
		Choices []struct {
			Message struct {
				Content *string `json:"content"`
			} `json:"message"`
		} `json:"choices"`
	}
	if err := json.Unmarshal(data, &reply); err != nil {
		return "", fmt.Errorf("응답을 읽을 수 없다: %w", err)
	}
	if len(reply.Choices) == 0 {
		return "", errors.New("응답에 choices 가 없다")
	}
	if content := reply.Choices[0].Message.Content; content != nil {
		return strings.TrimSpace(*content), nil
	}
	return "", nil
}

// llmJob 은 교정·요약이 함께 쓰는 입력과 검사 준비물이다.
type llmJob struct {
	text     string
	rules    string
	specs    []RuleSpec
	engine   *Engine
	complete completer
}

// prepareLLM 은 글을 읽고, 시크릿을 막고, 엔드포인트와 검사기를 준비한다. 실패하면 stderr 에 이유를 쓰고 nil 이다.
// override 가 있으면 엔드포인트 확인은 그대로 하고 호출만 바꾼다(테스트용).
func prepareLLM(path, rules, profile string, stdin io.Reader, stderr io.Writer, override completer) *llmJob {
	text, err := readInput(path, stdin)
	if err != nil {
		fmt.Fprintln(stderr, err)
		return nil
	}
	text = strings.ReplaceAll(text, "\r\n", "\n")
	if secretPattern.MatchString(text) {
		fmt.Fprintln(stderr, secretRefusal)
		return nil
	}
	client, err := newLLM()
	if err != nil {
		fmt.Fprintln(stderr, err)
		return nil
	}
	specs, err := loadRules(rules)
	if err == nil {
		var prof Profile
		if prof, err = loadProfile(profile, rules); err == nil {
			var engine *Engine
			if engine, err = newProfileEngine(specs, prof); err == nil {
				complete := client.complete
				if override != nil {
					complete = override
				}
				return &llmJob{text, rules, specs, engine, complete}
			}
		}
	}
	fmt.Fprintf(stderr, "검사기를 준비할 수 없다: %v\n", err)
	return nil
}

// bannedList 는 금지 표현 표를 프롬프트용 목록으로 만든다. 채팅은 명사형 종결 절을 뺀다.
func bannedList(specs []RuleSpec, chat bool) string {
	var rows []string
	for _, spec := range specs {
		if chat && strings.HasPrefix(spec.Section, nounEnding) {
			continue
		}
		rows = append(rows, "- "+spec.Banned+" → "+spec.Replacement)
	}
	return strings.Join(rows, "\n")
}

func errorFindings(findings []Finding) []Finding {
	var out []Finding
	for _, f := range findings {
		if f.Level == levelError {
			out = append(out, f)
		}
	}
	return out
}

func findingsText(findings []Finding) string {
	rows := make([]string, len(findings))
	for i, f := range findings {
		rows[i] = fmt.Sprintf("- %d행 '%s': %s", f.Line, f.Match, f.Hint)
	}
	return strings.Join(rows, "\n")
}

// deliver 는 결과 글을 파일이나 표준 출력으로 내고, 검사 결과를 stderr 에 쓴다. 검사 오류가 남으면 1 이다.
func deliver(result, output string, final []Finding, stdout, stderr io.Writer) int {
	if output != "" {
		if err := os.WriteFile(output, []byte(result+"\n"), 0o644); err != nil {
			fmt.Fprintln(stderr, err)
			return 2
		}
	} else {
		fmt.Fprintln(stdout, result)
	}
	errorsCount := len(errorFindings(final))
	for _, f := range final {
		fmt.Fprintf(stderr, "검사 %d: %s [%s] '%s' — %s\n", f.Line, f.Level, f.Kind, f.Match, f.Hint)
	}
	fmt.Fprintf(stderr, "검사: 오류 %d건, 경고 %d건\n", errorsCount, len(final)-errorsCount)
	if errorsCount > 0 {
		return 1
	}
	return 0
}

// fill 은 {이름} 자리를 값으로 바꾼다.
func fill(template string, values map[string]string) string {
	pairs := make([]string, 0, 2*len(values))
	for name, value := range values {
		pairs = append(pairs, "{"+name+"}", value)
	}
	return strings.NewReplacer(pairs...).Replace(template)
}
