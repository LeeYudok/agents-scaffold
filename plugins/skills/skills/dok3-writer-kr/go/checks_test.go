package main

import (
	"bytes"
	"reflect"
	"strings"
	"testing"
)

// 검사기의 판정 규칙 (#331 에서 Python 테스트를 옮겼다). 예문은 모두 직접 쓴 문장이다.

func TestNounEndingDocOnly(t *testing.T) {
	engine := testEngine(t)
	if len(errorsOf(engine, "배포를 완료함.", false)) == 0 {
		t.Error("문어체의 ~함 종결을 잡아야 한다")
	}
	if got := errorsOf(engine, "배포를 완료함.", true); len(got) != 0 {
		t.Errorf("채팅은 명사형 종결을 보지 않는다: %+v", got)
	}
	if got := errorsOf(engine, "설정 파일도 포함.", false); len(got) != 0 {
		t.Errorf("포함 은 명사형 종결이 아니다: %+v", got)
	}
}

func TestIsoTimeAndEmoji(t *testing.T) {
	engine := testEngine(t)
	for text, kind := range map[string]string{"2026-10-04T16:00:00+09:00 에 끝났다.": kindISOTime, "배포가 끝났다 \U0001F680": kindEmoji} {
		if got := errorsOf(engine, text, false); len(got) == 0 || got[0].Kind != kind {
			t.Errorf("%q 는 [%s] 오류여야 한다: %+v", text, kind, got)
		}
	}
	if got := errorsOf(engine, "2026-10-04 16:00:00.000 에 끝났다.", false); len(got) != 0 {
		t.Errorf("doksam 시각 표기는 통과해야 한다: %+v", got)
	}
}

func TestSkippedZones(t *testing.T) {
	text := strings.Join([]string{
		"```", "에 있어서 되어지다", "```",
		"`에 있어서` 는 코드다.",
		"| 에 있어서 | 표 |",
		"> 에 있어서 인용이다",
		"에 있어서 면제한다 <!-- writer:allow -->",
		"<!--", "에 있어서", "-->",
		"[에 있어서](https://example.com/에-있어서) 링크 글자는 본다",
	}, "\n")
	var lines []int
	for _, f := range errorsOf(testEngine(t), text, false) {
		lines = append(lines, f.Line)
	}
	if !reflect.DeepEqual(lines, []int{11}) {
		t.Errorf("링크 글자(11행)만 잡아야 한다: %v", lines)
	}
}

func TestHashNumberIsNotHeading(t *testing.T) {
	if len(errorsOf(testEngine(t), "#418 이슈 관련하여 고쳤다.", false)) == 0 {
		t.Error("#418 은 제목이 아니므로 검사해야 한다")
	}
}

func TestHeadingSkipsNounEndingAndLength(t *testing.T) {
	if got := testEngine(t).check("## 설치 방법 정리함", plain); len(got) != 0 {
		t.Errorf("제목은 명사형 종결과 길이를 보지 않는다: %+v", got)
	}
}

func TestFrontmatterSkipped(t *testing.T) {
	if got := errorsOf(testEngine(t), "---\ndescription: 에 있어서\n---\n본문이다.", false); len(got) != 0 {
		t.Errorf("front matter 는 보지 않는다: %+v", got)
	}
}

// runText 는 글을 파일로 써서 CLI 로 검사한다. 종료 코드와 표준 출력을 돌려준다.
func runText(t *testing.T, text string, args ...string) (int, string) {
	t.Helper()
	path := writeFile(t, t.TempDir(), "글.md", text)
	var stdout, stderr bytes.Buffer
	code := run(append(append([]string{"--rules", rulesPath}, args...), path), strings.NewReader(""), &stdout, &stderr)
	return code, stdout.String() + stderr.String()
}

func TestLongSentenceWarningAndStrict(t *testing.T) {
	long := strings.Repeat("가", 70) + "다."
	got := testEngine(t).check(long, plain)
	if len(got) != 1 || got[0].Level != levelWarning || got[0].Kind != "긴 문장" {
		t.Errorf("긴 문장은 경고 한 건이다: %+v", got)
	}
	if code, out := runText(t, long); code != 0 {
		t.Errorf("경고만 있으면 종료 코드 0: %d %s", code, out)
	}
	if code, out := runText(t, long, "--strict"); code != 1 || !strings.Contains(out, "(--strict)") {
		t.Errorf("--strict 는 경고도 위반으로 센다: %d %s", code, out)
	}
}

func TestProseModeCLI(t *testing.T) {
	narration := "그 말에 그는 웃지 않을 수 없었다. " + strings.Repeat("가", 70) + "다."
	if code, out := runText(t, narration, "--prose", "--strict"); code != 0 {
		t.Errorf("산문 모드는 서술 습관과 긴 문장을 보지 않는다: %d %s", code, out)
	}
	if code, _ := runText(t, narration); code != 1 {
		t.Errorf("기본 모드는 잡아야 한다: %d", code)
	}
	got := testEngine(t).check("그 일에 대해 오래 생각했다.", CheckMode{Prose: true, MaxLen: 60})
	if len(got) != 1 || got[0].Kind != "영어 번역투" || got[0].Match != "에 대해" {
		t.Errorf("산문 모드도 번역투는 잡는다: %+v", got)
	}
}

// #118 에서 더한 번역투·군더더기 규칙. 잡을 문장과, 고쳐 쓴 뒤 통과할 문장을 함께 둔다.
func TestNewRulesCatchAndSpare(t *testing.T) {
	engine := testEngine(t)
	cases := []struct{ bad, match, good string }{
		{"설정을 다시 확인할 필요가 있다.", "필요가 있다", "설정을 다시 확인할 필요는 없다."},
		{"이 작업은 관리자 권한을 필요로 한다.", "을 필요로 한", "이 작업에는 관리자 권한이 필요하다."},
		{"가장 많이 쓰는 명령 중 하나다.", "가장 많이 쓰는 명령 중 하나", "가장 많이 쓰는 명령은 `ls` 다."},
		{"경고에도 불구하고 배포했다.", "에도 불구하고", "경고가 있었는데도 배포했다."},
		{"사용자로 하여금 다시 로그인하게 한다.", "로 하여금", "사용자가 다시 로그인하게 한다."},
		{"키를 바꾸지 않으면 안 된다.", "지 않으면 안 된", "키를 바꿔야 한다."},
		{"내일까지 고치도록 하겠습니다.", "도록 하겠", "내일까지 고치겠습니다."},
		{"롤백하지 않을 수 없다.", "지 않을 수 없", "롤백해야 한다."},
		{"백필을 수행한다.", "을 수행한", "백필을 돌린다."},
		{"점검을 실시했다.", "을 실시했", "점검했다."},
		// 2026-11-15 번역 소설 검사에서 놓친 꼴 (#126)
		{"문이 저절로 닫혀졌다.", "닫혀졌", "문이 저절로 닫혔다."},
		{"배포를 실수로 해 버렸다.", "해 버렸", "배포를 실수로 했다."},
		{"공동생활에 있어서는 인내가 필요하다.", "에 있어서", "공동생활에는 인내가 필요하다."},
		// 근거 없는 평가어 (#132)
		{"혁신적인 구조로 바꿨다.", "혁신적", "구조를 모듈 3개로 나눴다."},
		{"획기적으로 빨라졌다.", "획기적", "응답 시간이 2초에서 0.4초로 줄었다."},
	}
	for _, c := range cases {
		found := false
		for _, f := range errorsOf(engine, c.bad, false) {
			found = found || f.Match == c.match
		}
		if !found {
			t.Errorf("%q 는 %q 로 잡아야 한다: %+v", c.bad, c.match, errorsOf(engine, c.bad, false))
		}
		if got := errorsOf(engine, c.good, false); len(got) != 0 {
			t.Errorf("%q 는 통과해야 한다: %+v", c.good, got)
		}
	}
}

// --source 원문 대조와 --lines 줄 수 상한 (#118).
const sourceCheckText = "2026-11-14 16:00 에 `closed_at` 인덱스를 추가한다(#418). 처리량은 하루 4,000건이다."

func summaryCheck(t *testing.T, summary string, lines int) []Finding {
	t.Helper()
	return withSummaryChecks(testEngine(t).check(summary, plain), summary, newSourceFacts(sourceCheckText), lines)
}

func TestCopiedValuesPass(t *testing.T) {
	summary := "- 2026년 11월 14일 16:00 에 `closed_at` 인덱스를 추가한다(#418).\n- 하루 4000건이다."
	if got := summaryCheck(t, summary, 2); len(got) != 0 {
		t.Errorf("원문에서 옮긴 값은 통과해야 한다: %+v", got)
	}
}

func TestValuesMissingFromSource(t *testing.T) {
	summary := "- 2026-11-15 17:00 에 `created_at` 인덱스를 추가한다(#419).\n- 하루 5,000건이다."
	got := map[string]string{}
	for _, f := range summaryCheck(t, summary, 1) {
		got[f.Match] = f.Level
	}
	want := map[string]string{"2026-11-15": levelError, "17:00": levelError, "created_at": levelError,
		"#419": levelError, "5,000": levelWarning, "2줄": levelError}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("got %v\nwant %v", got, want)
	}
}

func TestWithoutSourceNoFactCheck(t *testing.T) {
	text := "- #999 를 고쳤다."
	if got := withSummaryChecks(testEngine(t).check(text, plain), text, nil, 0); len(got) != 0 {
		t.Errorf("--source 없이는 원문 대조를 하지 않는다: %+v", got)
	}
}

func TestCLISourceAndLines(t *testing.T) {
	source := writeFile(t, t.TempDir(), "원문.md", sourceCheckText)
	code, out := runText(t, "- #419 를 고쳤다.\n- 둘째 줄이다.\n", "--source", source, "--lines", "1")
	if code != 1 || !strings.Contains(out, "'#419'") || !strings.Contains(out, "'2줄'") {
		t.Errorf("exit %d\n%s", code, out)
	}
}

// 금지 표현 표의 #137 확장 절. 절마다 규칙별 예문을 fixture 에서 읽어 판정한다.
func expectSection(t *testing.T, section string) {
	t.Helper()
	specs, err := loadRules(rulesPath)
	if err != nil {
		t.Fatal(err)
	}
	banned := map[string]bool{}
	for _, spec := range specs {
		if spec.Section == section {
			banned[spec.Banned] = true
		}
	}
	if len(banned) == 0 {
		t.Fatalf("금지 표현 표에 %q 절이 없다", section)
	}
	engine := testEngine(t)
	prose := CheckMode{Prose: true, MaxLen: 60}
	covered := map[string]bool{}
	for _, c := range loadExpansionCases(t) {
		if !banned[c.Banned] {
			continue
		}
		covered[c.Banned] = true
		for _, text := range c.Flagged {
			got := byBanned(engine.check(text, plain), c.Banned)
			if len(got) != 1 || got[0].Match != c.Want || got[0].Level != c.Level {
				t.Errorf("%q 는 [%s] %s %q 로 잡아야 한다: %+v", text, c.Banned, c.Level, c.Want, got)
			}
			if got := byBanned(engine.check(text, prose), c.Banned); len(got) != 0 {
				t.Errorf("산문 모드는 %q 의 [%s] 를 보지 않는다", text, c.Banned)
			}
		}
		for _, text := range c.Passed {
			if got := byBanned(engine.check(text, plain), c.Banned); len(got) != 0 {
				t.Errorf("%q 는 [%s] 로 잡지 않는다: %+v", text, c.Banned, got)
			}
		}
	}
	for name := range banned {
		if !covered[name] {
			t.Errorf("[%s] %q 규칙에 예문이 없다", section, name)
		}
	}
}

func TestRedundantPairsCatchAndSpare(t *testing.T) { expectSection(t, "겹말") }
func TestStackedParticlesCatchAndSpare(t *testing.T) {
	expectSection(t, "조사 겹침·일본어 투 보강")
}
func TestStretchedPredicatesCatchAndSpare(t *testing.T) { expectSection(t, "늘어지는 서술어") }
func TestFillerWordsCatchAndSpare(t *testing.T)         { expectSection(t, "군더더기 낱말") }
func TestOveruseCountsCatchAndSpare(t *testing.T) {
	expectSection(t, "남용 (한 문장 안의 횟수)")
}

func TestEveryCaseBelongsToARule(t *testing.T) {
	specs, err := loadRules(rulesPath)
	if err != nil {
		t.Fatal(err)
	}
	banned := map[string]bool{}
	for _, spec := range specs {
		banned[spec.Banned] = true
	}
	for _, c := range loadExpansionCases(t) {
		if !banned[c.Banned] {
			t.Errorf("예문이 없는 규칙을 가리킨다: %q", c.Banned)
		}
	}
}

func TestCountRuleFiresOncePerSentenceAsWarning(t *testing.T) {
	specs, err := loadRules(rulesPath)
	if err != nil {
		t.Fatal(err)
	}
	found := false
	for _, spec := range specs {
		if spec.Banned == "한 문장에 ~의 3개 이상" {
			found = spec.Level == levelWarning && spec.MinCount == 3
		}
	}
	if !found {
		t.Error("~의 남용 규칙은 경고, 3회여야 한다")
	}
	got := testEngine(t).check("서버의 설정의 기본값의 출처의 기록을 찾는다. 서버의 설정을 찾는다.", plain)
	if len(got) != 1 || got[0].Match != "4회" || got[0].Level != levelWarning {
		t.Errorf("한 문장에 한 건, 횟수로 낸다: %+v", got)
	}
}
