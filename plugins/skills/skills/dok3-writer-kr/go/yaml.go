package main

import (
	"encoding/json"
	"fmt"
	"regexp"
	"strings"
	"unicode"
	"unicode/utf8"
)

// flow.yaml 을 읽는 YAML 일부 파서 (#143, #331 에서 flow_map.py 를 옮겼다).
// 폐쇄망에서 YAML 라이브러리 없이 돌아야 해서 맵, 목록, 한 줄 목록([a, b]), 큰따옴표 문자열만 읽는다.
// 값은 모두 문자열이다. YAML 이 다르게 읽을 값(true, 주석이 붙은 값, 여러 줄 문자열 등)은 오류로 막는다.
// 맵은 키 순서를 지킨다. flow.md 의 표 순서가 flow.yaml 의 순서를 따른다.

// flowError 는 flow.yaml 을 읽을 수 없다는 뜻이다. 종료 코드 2 로 알린다.
type flowError struct{ msg string }

func (e *flowError) Error() string { return e.msg }

func flowErrorf(format string, args ...any) error { return &flowError{fmt.Sprintf(format, args...)} }

// yamlMap 은 키 순서를 지키는 맵이다. 값은 string, []any, *yamlMap 가운데 하나다. nil 이어도 읽을 수 있다.
type yamlMap struct {
	keys   []string
	values map[string]any
}

func (m *yamlMap) get(key string) any {
	if m == nil {
		return nil
	}
	return m.values[key]
}

func (m *yamlMap) has(key string) bool {
	if m == nil {
		return false
	}
	_, ok := m.values[key]
	return ok
}

func (m *yamlMap) str(key string) string { s, _ := m.get(key).(string); return s }
func (m *yamlMap) sub(key string) *yamlMap {
	s, _ := m.get(key).(*yamlMap)
	return s
}

// strs 는 목록 값을 문자열 목록으로 돌려준다. 한 값만 적었으면 그 값 하나다.
func (m *yamlMap) strs(key string) []string {
	switch v := m.get(key).(type) {
	case string:
		return []string{v}
	case []any:
		out := make([]string, 0, len(v))
		for _, item := range v {
			if s, ok := item.(string); ok {
				out = append(out, s)
			}
		}
		return out
	}
	return nil
}

func (m *yamlMap) maps(key string) []*yamlMap {
	list, _ := m.get(key).([]any)
	out := make([]*yamlMap, 0, len(list))
	for _, item := range list {
		if sub, ok := item.(*yamlMap); ok {
			out = append(out, sub)
		}
	}
	return out
}

func (m *yamlMap) ordered() []string {
	if m == nil {
		return nil
	}
	return m.keys
}

func (m *yamlMap) set(key string, value any) {
	m.keys = append(m.keys, key)
	m.values[key] = value
}

var yamlReserved = map[string]bool{"true": true, "false": true, "null": true, "yes": true, "no": true, "on": true, "off": true, "~": true}

type yamlLine struct {
	indent int
	text   string
	number int
}

func yamlScalar(text, where string) (any, error) {
	text = strings.TrimSpace(text)
	if strings.HasPrefix(text, `"`) {
		var value string
		if err := json.Unmarshal([]byte(text), &value); err != nil {
			return nil, flowErrorf("%s: 큰따옴표 문자열을 읽을 수 없다 (%v)", where, err)
		}
		return value, nil
	}
	if strings.HasPrefix(text, "[") && strings.HasSuffix(text, "]") {
		out := []any{}
		for _, part := range splitCommas(text[1 : len(text)-1]) {
			if strings.TrimSpace(part) == "" {
				continue
			}
			value, err := yamlScalar(part, where)
			if err != nil {
				return nil, err
			}
			out = append(out, value)
		}
		return out, nil
	}
	if text == "" {
		return nil, flowErrorf("%s: 값이 비었다", where)
	}
	if strings.Contains(text, ": ") || strings.Contains(text, " #") || strings.ContainsRune("[{&*!|>%@`'", rune(text[0])) ||
		yamlReserved[strings.ToLower(text)] || strings.HasSuffix(text, ":") {
		return nil, flowErrorf("%s: 큰따옴표로 감싸야 하는 값이다: %s", where, text)
	}
	return text, nil
}

func splitCommas(text string) []string {
	var parts []string
	var current strings.Builder
	quoted, escaped := false, false
	for _, ch := range text {
		switch {
		case quoted:
			current.WriteRune(ch)
			quoted = escaped || ch != '"'
			escaped = ch == '\\' && !escaped
		case ch == ',':
			parts = append(parts, current.String())
			current.Reset()
		default:
			quoted = ch == '"'
			current.WriteRune(ch)
		}
	}
	return append(parts, current.String())
}

var quotedKey = regexp.MustCompile(`^"(?:[^"\\]|\\.)*"`)

// splitPair 는 '키: 값' 을 가른다. 맵 항목이 아니면 ok 가 false 다.
func splitPair(text string) (key, value string, ok bool) {
	if strings.HasPrefix(text, `"`) {
		end := quotedKey.FindString(text)
		if end == "" || !strings.HasPrefix(text[len(end):], ":") {
			return "", "", false
		}
		if err := json.Unmarshal([]byte(end), &key); err != nil {
			return "", "", false
		}
		return key, strings.TrimSpace(text[len(end)+1:]), true
	}
	if strings.HasSuffix(text, ":") {
		return text[:len(text)-1], "", true
	}
	key, value, ok = strings.Cut(text, ": ")
	return key, strings.TrimSpace(value), ok
}

func parseYAML(text string) (any, error) {
	var lines []yamlLine
	for index, raw := range strings.Split(strings.ReplaceAll(text, "\r\n", "\n"), "\n") {
		number := index + 1
		body := strings.TrimLeftFunc(raw, unicode.IsSpace)
		lead := raw[:len(raw)-len(body)]
		if strings.Contains(lead, "\t") {
			return nil, flowErrorf("%d행: 들여쓰기에 탭을 쓰지 않는다", number)
		}
		if strings.TrimSpace(raw) != "" && !strings.HasPrefix(body, "#") {
			lines = append(lines, yamlLine{utf8.RuneCountInString(lead), strings.TrimSpace(raw), number})
		}
	}
	if len(lines) == 0 {
		return nil, flowErrorf("내용이 없다")
	}
	value, index, err := parseYAMLBlock(lines, 0, lines[0].indent)
	if err != nil {
		return nil, err
	}
	if index != len(lines) {
		return nil, flowErrorf("%d행: 들여쓰기가 맞지 않는다", lines[index].number)
	}
	return value, nil
}

func parseYAMLBlock(lines []yamlLine, index, indent int) (any, int, error) {
	if strings.HasPrefix(lines[index].text, "- ") {
		return parseYAMLList(lines, index, indent)
	}
	return parseYAMLMap(lines, index, indent)
}

func parseYAMLList(lines []yamlLine, index, indent int) (any, int, error) {
	out := []any{}
	for index < len(lines) && lines[index].indent == indent && strings.HasPrefix(lines[index].text, "- ") {
		line := lines[index]
		rest := strings.TrimSpace(line.text[2:])
		if _, _, ok := splitPair(rest); !ok {
			value, err := yamlScalar(rest, fmt.Sprintf("%d행", line.number))
			if err != nil {
				return nil, 0, err
			}
			out = append(out, value)
			index++
			continue
		}
		// '- 키: 값' 은 맵 항목이다. 첫 쌍을 두 칸 안쪽의 줄로 보고 맵으로 읽는다.
		lines[index] = yamlLine{indent + 2, rest, line.number}
		item, next, err := parseYAMLMap(lines, index, indent+2)
		if err != nil {
			return nil, 0, err
		}
		out = append(out, item)
		index = next
	}
	return out, index, nil
}

func parseYAMLMap(lines []yamlLine, index, indent int) (any, int, error) {
	out := &yamlMap{values: map[string]any{}}
	for index < len(lines) && lines[index].indent == indent && !strings.HasPrefix(lines[index].text, "- ") {
		line := lines[index]
		key, value, ok := splitPair(line.text)
		if !ok {
			return nil, 0, flowErrorf("%d행: '키: 값' 꼴이 아니다", line.number)
		}
		if out.has(key) {
			return nil, 0, flowErrorf("%d행: 키가 겹친다: %s", line.number, key)
		}
		index++
		switch {
		case value != "":
			parsed, err := yamlScalar(value, fmt.Sprintf("%d행", line.number))
			if err != nil {
				return nil, 0, err
			}
			out.set(key, parsed)
		case index < len(lines) && lines[index].indent > indent:
			block, next, err := parseYAMLBlock(lines, index, lines[index].indent)
			if err != nil {
				return nil, 0, err
			}
			out.set(key, block)
			index = next
		default:
			return nil, 0, flowErrorf("%d행: %s 의 값이 없다", line.number, key)
		}
	}
	if index < len(lines) && lines[index].indent > indent {
		return nil, 0, flowErrorf("%d행: 들여쓰기가 맞지 않는다", lines[index].number)
	}
	return out, index, nil
}
