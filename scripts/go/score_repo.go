package main

import (
	"bytes"
	"encoding/json"
	"flag"
	"fmt"
	"math"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
)

type CheckResult struct {
	ID       string `json:"id"`
	Label    string `json:"label"`
	Score    int    `json:"score"`
	MaxScore int    `json:"max_score"`
	Status   string `json:"status"` // pass | partial | fail
	Detail   string `json:"detail"`
}

type CategoryResult struct {
	ID       string        `json:"id"`
	Title    string        `json:"title"`
	Score    int           `json:"score"`
	MaxScore int           `json:"max_score"`
	Checks   []CheckResult `json:"checks"`
}

type Report struct {
	Version    string           `json:"version"`
	Total      int              `json:"total"`
	MaxTotal   int              `json:"max_total"`
	Grade      string           `json:"grade"`
	Categories []CategoryResult `json:"categories"`
	Findings   []string         `json:"findings"`
}

type harnessMatrix struct {
	Policy struct {
		FullMaxAgeDays int `json:"full_max_age_days"`
	} `json:"policy"`
	Harnesses []struct {
		ID string `json:"id"`
	} `json:"harnesses"`
}

var (
	reHarnesses = regexp.MustCompile(`export const HARNESSES\s*=\s*\[([^\]]+)\]`)
	reQuoted    = regexp.MustCompile(`"([a-z0-9_-]+)"`)
	reVersion   = regexp.MustCompile(`(?m)^SCAFFOLD_VERSION="([^"]+)"`)
	reStaleYD   = regexp.MustCompile(`\byd-\*`)
)

func readText(path string) string {
	b, err := os.ReadFile(path)
	if err != nil {
		return ""
	}
	return string(b)
}

func isFile(path string) bool {
	info, err := os.Stat(path)
	return err == nil && !info.IsDir()
}

func isDir(path string) bool {
	info, err := os.Stat(path)
	return err == nil && info.IsDir()
}

func globCount(dir, pattern string) int {
	matches, err := filepath.Glob(filepath.Join(dir, pattern))
	if err != nil {
		return 0
	}
	return len(matches)
}

func findRepoRoot() (string, error) {
	dir, err := os.Getwd()
	if err != nil {
		return "", err
	}
	for {
		if isFile(filepath.Join(dir, "bin", "agents-scaffold.sh")) &&
			isFile(filepath.Join(dir, "docs", "harness-matrix.json")) {
			return dir, nil
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			return "", fmt.Errorf("could not locate agents-scaffold repository root; pass --root <dir>")
		}
		dir = parent
	}
}

func runCmd(cwd string, name string, args ...string) (bool, string) {
	cmd := exec.Command(name, args...)
	cmd.Dir = cwd
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	err := cmd.Run()
	raw := strings.TrimSpace(stdout.String())
	if raw == "" {
		raw = strings.TrimSpace(stderr.String())
	}
	lines := strings.Split(raw, "\n")
	summary := ""
	if len(lines) > 0 && lines[len(lines)-1] != "" {
		summary = lines[len(lines)-1]
	} else if err != nil {
		summary = err.Error()
	} else {
		summary = "exit 0"
	}
	return err == nil, summary
}

func roundHalfUp(num, den int) int {
	if den <= 0 {
		return 0
	}
	return int(math.Floor(float64(num)/float64(den) + 0.5))
}

func gradeFor(score int) string {
	switch {
	case score >= 90:
		return "A"
	case score >= 80:
		return "B"
	case score >= 70:
		return "C"
	default:
		return "D"
	}
}

func makeCheck(id, label string, score, maxScore int, detail string) CheckResult {
	if score < 0 {
		score = 0
	}
	if score > maxScore {
		score = maxScore
	}
	status := "fail"
	if score == maxScore {
		status = "pass"
	} else if score > 0 {
		status = "partial"
	}
	return CheckResult{
		ID:       id,
		Label:    label,
		Score:    score,
		MaxScore: maxScore,
		Status:   status,
		Detail:   detail,
	}
}

func boolStr(v bool) string {
	if v {
		return "True"
	}
	return "False"
}

func okStr(v bool) string {
	if v {
		return "OK"
	}
	return "FAIL"
}

func yesStr(v bool) string {
	if v {
		return "yes"
	}
	return "no"
}

func parseCLIHarnesses(root string) []string {
	text := readText(filepath.Join(root, "harnesses", "addons.ts"))
	m := reHarnesses.FindStringSubmatch(text)
	if len(m) < 2 {
		return nil
	}
	sub := reQuoted.FindAllStringSubmatch(m[1], -1)
	out := make([]string, 0, len(sub))
	for _, s := range sub {
		out = append(out, s[1])
	}
	return out
}

func parseScaffoldVersion(root string) string {
	text := readText(filepath.Join(root, "bin", "agents-scaffold.sh"))
	m := reVersion.FindStringSubmatch(text)
	if len(m) < 2 {
		return ""
	}
	return m[1]
}

func contains(slice []string, target string) bool {
	for _, s := range slice {
		if s == target {
			return true
		}
	}
	return false
}

func evaluate(root string) Report {
	var categories []CategoryResult
	findings := make([]string, 0)

	addCat := func(id, title string, checks []CheckResult) {
		score, maxScore := 0, 0
		for _, c := range checks {
			score += c.Score
			maxScore += c.MaxScore
			if c.Score < c.MaxScore {
				findings = append(findings, fmt.Sprintf("[%s] %s (%d/%d): %s", id, c.Label, c.Score, c.MaxScore, c.Detail))
			}
		}
		categories = append(categories, CategoryResult{
			ID:       id,
			Title:    title,
			Score:    score,
			MaxScore: maxScore,
			Checks:   checks,
		})
	}

	python := "python3"
	if _, err := exec.LookPath(python); err != nil {
		python = "python"
	}

	docNumOK, docNumMsg := runCmd(root, python, filepath.Join(root, "scripts", "dev", "check-doc-numbers.py"), "--root", root)
	relOK, relMsg := runCmd(root, python, filepath.Join(root, "scripts", "dev", "check-related-repos.py"))
	kgOK, kgMsg := runCmd(root, python, filepath.Join(root, ".claude", "scripts", "knowledge_graph.py"), "--check")
	hmNoExpOK, hmNoExpMsg := runCmd(root, python, filepath.Join(root, "scripts", "dev", "check-harness-matrix.py"), "--no-expiry")
	hmExpOK, hmExpMsg := runCmd(root, python, filepath.Join(root, "scripts", "dev", "check-harness-matrix.py"))

	bpOK, bpMsg := false, "bun not found"
	if bunPath, err := exec.LookPath("bun"); err == nil {
		bpOK, bpMsg = runCmd(root, bunPath, filepath.Join(root, "scripts", "dev", "build-plugins.ts"), "--check")
	}

	// 1. Architecture & Enforcement (20)
	preCommit := readText(filepath.Join(root, ".claude", "hooks", "pre-commit.sh"))
	oobScore := 0
	oobDetail := "missing .env block in pre-commit.sh"
	if preCommit != "" && strings.Contains(preCommit, ".env") {
		oobScore = 6
		oobDetail = ".claude/hooks/pre-commit.sh blocks staged .env"
	}
	cOOB := makeCheck("oob_gate", "OOB git pre-commit gate", oobScore, 6, oobDetail)

	var adapters []string
	for _, a := range []string{"claude", "codex", "agy", "pi", "omp"} {
		if isFile(filepath.Join(root, "harnesses", a, "adapter.sh")) {
			adapters = append(adapters, a)
		}
	}
	srcDir := isDir(filepath.Join(root, ".agents", "src"))
	archScore := 0
	if srcDir && len(adapters) == 5 {
		archScore = 5
	} else if srcDir {
		archScore = 3
	}
	cArch := makeCheck("neutral_adapters", "Neutral source and harness adapters", archScore, 5,
		fmt.Sprintf(".agents/src=%s, adapters=%s", yesStr(srcDir), strings.Join(adapters, ",")))

	installer := readText(filepath.Join(root, "bin", "agents-scaffold.sh"))
	var lifeTokens []string
	for _, tok := range []string{"--dry-run", "--update", "--uninstall", ".scaffold.json"} {
		if strings.Contains(installer, tok) {
			lifeTokens = append(lifeTokens, tok)
		}
	}
	cLife := makeCheck("lifecycle", "Reversible, idempotent lifecycle", roundHalfUp(5*len(lifeTokens), 4), 5,
		"present: "+strings.Join(lifeTokens, ", "))

	offlineParts := []bool{
		isFile(filepath.Join(root, "bin", "agents-scaffold.cmd")),
		isFile(filepath.Join(root, "scripts", "make-offline-bundle.sh")),
		isFile(filepath.Join(root, "docs", "OFFLINE_INSTALL.md")),
		isFile(filepath.Join(root, "docs", "OFFLINE_INSTALL.en.md")),
	}
	offCount := 0
	for _, ok := range offlineParts {
		if ok {
			offCount++
		}
	}
	cOff := makeCheck("offline_windows", "Air-gapped and Windows readiness", offCount, 4, fmt.Sprintf("%d/4 artifacts present", offCount))
	addCat("architecture", "Architecture & Enforcement", []CheckResult{cOOB, cArch, cLife, cOff})

	// 2. Testing, CI & Automated Checks (20)
	testsDir := filepath.Join(root, "tests")
	batsN := globCount(testsDir, "*.bats")
	pyN := globCount(testsDir, "test_*.py")
	tsN := globCount(testsDir, "*.test.ts")
	smokeOK := isFile(filepath.Join(testsDir, "smoke-install.sh"))
	suiteHits := 0
	for _, ok := range []bool{batsN > 0, pyN > 0, tsN > 0, smokeOK} {
		if ok {
			suiteHits++
		}
	}
	suiteScore := 6
	if suiteHits != 4 {
		suiteScore = roundHalfUp(6*suiteHits, 4)
	}
	cSuites := makeCheck("test_suites", "Core test suites", suiteScore, 6,
		fmt.Sprintf("bats=%d, py=%d, bun_ts=%d, smoke=%s", batsN, pyN, tsN, boolStr(smokeOK)))

	testYML := readText(filepath.Join(root, ".github", "workflows", "test.yml"))
	var platforms []string
	for _, p := range []string{"ubuntu-latest", "macos-latest", "windows-latest"} {
		if strings.Contains(testYML, p) {
			platforms = append(platforms, p)
		}
	}
	xplatScore := 5
	if len(platforms) != 3 {
		xplatScore = roundHalfUp(5*len(platforms), 3)
	}
	cXplat := makeCheck("cross_platform_ci", "Cross-platform CI", xplatScore, 5, "runners: "+strings.Join(platforms, ", "))

	var linters []string
	for _, l := range []string{"shellcheck", "ruff", "actionlint"} {
		if strings.Contains(testYML, l) {
			linters = append(linters, l)
		}
	}
	lintScore := 5
	if len(linters) != 3 {
		lintScore = roundHalfUp(5*len(linters), 3)
	}
	cLint := makeCheck("static_analysis_ci", "Static analysis CI", lintScore, 5, "tools: "+strings.Join(linters, ", "))

	driftCount := 0
	for _, ok := range []bool{docNumOK, relOK, kgOK, bpOK} {
		if ok {
			driftCount++
		}
	}
	driftDetail := fmt.Sprintf("doc-numbers=%s; related-repos=%s; knowledge-graph=%s; build-plugins=%s",
		okStr(docNumOK), okStr(relOK), okStr(kgOK), okStr(bpOK))
	_ = bpMsg
	cDrift := makeCheck("drift_gates", "Automated drift gates", driftCount, 4, driftDetail)
	addCat("testing", "Testing, CI & Automated Checks", []CheckResult{cSuites, cXplat, cLint, cDrift})

	// 3. Evidence-Based Trust (15)
	hmScore := 0
	if hmNoExpOK {
		hmScore = 5
	}
	cHM := makeCheck("matrix_check", "Harness matrix consistency", hmScore, 5, hmNoExpMsg)

	cliH := parseCLIHarnesses(root)
	var matrix harnessMatrix
	_ = json.Unmarshal([]byte(readText(filepath.Join(root, "docs", "harness-matrix.json"))), &matrix)
	matrixIDs := make([]string, 0, len(matrix.Harnesses))
	for _, h := range matrix.Harnesses {
		matrixIDs = append(matrixIDs, h.ID)
	}
	var missingH []string
	for _, h := range cliH {
		if !contains(matrixIDs, h) {
			missingH = append(missingH, h)
		}
	}
	covPts := 0
	if len(cliH) > 0 {
		covPts = roundHalfUp(6*(len(cliH)-len(missingH)), len(cliH))
	}
	covDetail := fmt.Sprintf("%d/%d covered", len(cliH)-len(missingH), len(cliH))
	if len(missingH) > 0 {
		covDetail += " (missing: " + strings.Join(missingH, ", ") + ")"
	}
	cCov := makeCheck("harness_coverage", "Harness matrix coverage", covPts, 6, covDetail)

	policyOK := matrix.Policy.FullMaxAgeDays > 0
	wfOK := isFile(filepath.Join(root, ".github", "workflows", "harness-matrix.yml"))
	expPts := 0
	if policyOK && wfOK {
		expPts += 2
	}
	if hmExpOK {
		expPts += 2
	}
	expCheckStr := hmExpMsg
	if hmExpOK {
		expCheckStr = "OK"
	}
	cExp := makeCheck("expiry_policy", "Full-tier expiry policy", expPts, 4,
		fmt.Sprintf("policy=%s, workflow=%s, check=%s", boolStr(policyOK), boolStr(wfOK), expCheckStr))
	addCat("evidence", "Evidence-Based Trust", []CheckResult{cHM, cCov, cExp})

	// 4. Documentation, Consistency & Onboarding (20)
	reqDocs := []string{
		"README.md", "README.ko.md", "README.zh.md", "README.ja.md",
		"docs/OPTIONS.md", "docs/OPTIONS.en.md", "docs/INTERNALS.md", "docs/INTERNALS.en.md",
		"docs/TROUBLESHOOTING.md", "docs/TROUBLESHOOTING.en.md", "docs/SKILLS.md", "docs/SKILLS.en.md",
		"docs/OFFLINE_INSTALL.md", "docs/OFFLINE_INSTALL.en.md", "docs/PRESET_SPEC.md",
	}
	presentDocs := 0
	for _, p := range reqDocs {
		if isFile(filepath.Join(root, p)) {
			presentDocs++
		}
	}
	cDocs := makeCheck("core_docs", "Multilingual README & core docs", roundHalfUp(6*presentDocs, len(reqDocs)), 6,
		fmt.Sprintf("%d/%d present", presentDocs, len(reqDocs)))

	linkPts := 0
	if docNumOK {
		linkPts += 2
	}
	if kgOK {
		linkPts += 2
	}
	if relOK {
		linkPts += 2
	}
	cLinks := makeCheck("doc_integrity", "Doc numbers & link integrity", linkPts, 6,
		fmt.Sprintf("doc-numbers=%s; kg=%s; related=%s", docNumMsg, kgMsg, relMsg))

	agentsYAML := readText(filepath.Join(root, "AGENTS.yaml"))
	contrib := readText(filepath.Join(root, "CONTRIBUTING.md"))
	var staleYD []string
	for _, p := range []string{"docs/INTERNALS.md", "docs/INTERNALS.en.md", "docs/INTERNALS.ja.md", "docs/INTERNALS.zh.md", "docs/index.html"} {
		if reStaleYD.MatchString(readText(filepath.Join(root, p))) {
			staleYD = append(staleYD, p)
		}
	}
	hygienePts := 4
	var hygieneIssues []string
	if !strings.Contains(agentsYAML, "path: harnesses") {
		hygienePts -= 2
		hygieneIssues = append(hygieneIssues, "AGENTS.yaml missing harnesses node")
	}
	if len(staleYD) > 0 {
		hygienePts--
		hygieneIssues = append(hygieneIssues, "stale yd-* in "+strings.Join(staleYD, ", "))
	}
	if strings.Contains(contrib, ".claude/skills/dok3-writer-kr") {
		hygienePts--
		hygieneIssues = append(hygieneIssues, "stale path in CONTRIBUTING.md")
	}
	hygieneDetail := "clean"
	if len(hygieneIssues) > 0 {
		hygieneDetail = strings.Join(hygieneIssues, "; ")
	}
	cHygiene := makeCheck("metadata_hygiene", "Metadata & drift hygiene", hygienePts, 4, hygieneDetail)

	llmsTxt := readText(filepath.Join(root, "docs", "llms.txt"))
	indexHTML := readText(filepath.Join(root, "docs", "index.html"))
	allMentioned := len(cliH) > 0
	for _, h := range cliH {
		if !strings.Contains(llmsTxt, h) || !strings.Contains(indexHTML, h) {
			allMentioned = false
			break
		}
	}
	discPts := 0
	if llmsTxt != "" {
		discPts++
	}
	if indexHTML != "" {
		discPts++
	}
	if allMentioned {
		discPts += 2
	}
	cDisc := makeCheck("discoverability", "External & LLM discoverability", discPts, 4,
		fmt.Sprintf("llms.txt=%s, index.html=%s, all_harnesses=%s", yesStr(llmsTxt != ""), yesStr(indexHTML != ""), boolStr(allMentioned)))
	addCat("documentation", "Documentation, Consistency & Onboarding", []CheckResult{cDocs, cLinks, cHygiene, cDisc})

	// 5. Security, Safety & Governance (15)
	govCount := 0
	for _, p := range []string{"LICENSE", "SECURITY.md", "CONTRIBUTING.md", "CODE_OF_CONDUCT.md"} {
		if isFile(filepath.Join(root, p)) {
			govCount++
		}
	}
	cGov := makeCheck("governance", "Open-source governance", govCount, 4, fmt.Sprintf("%d/4 present", govCount))

	secMD := readText(filepath.Join(root, "SECURITY.md"))
	pinOK := strings.Contains(installer, "AGENTS_SCAFFOLD_REF") &&
		strings.Contains(installer, "AGENTS_SCAFFOLD_SHA256") &&
		strings.Contains(secMD, "AGENTS_SCAFFOLD_REF") &&
		strings.Contains(secMD, "AGENTS_SCAFFOLD_SHA256")
	pinScore := 0
	pinDetail := "missing pin/verify support"
	if pinOK {
		pinScore = 4
		pinDetail = "REF+SHA256 supported"
	}
	cPin := makeCheck("pinned_install", "Pinned & verified install", pinScore, 4, pinDetail)

	persistOK := strings.Contains(testYML, "persist-credentials: false")
	roOK := strings.Contains(testYML, "contents: read")
	ciSecPts := 0
	if persistOK {
		ciSecPts += 2
	}
	if roOK {
		ciSecPts += 2
	}
	cCISec := makeCheck("ci_security", "CI security hygiene", ciSecPts, 4,
		fmt.Sprintf("persist-credentials=%s, read-only=%s", boolStr(persistOK), boolStr(roOK)))

	settingsTxt := readText(filepath.Join(root, ".claude", "settings.json"))
	denyOK := strings.Contains(settingsTxt, `"deny"`) && strings.Contains(preCommit, ".env")
	safeScore := 0
	safeDetail := "missing deny or .env block"
	if denyOK {
		safeScore = 3
		safeDetail = "settings deny + pre-commit .env block"
	}
	cSafe := makeCheck("agent_defaults", "Safe agent defaults", safeScore, 3, safeDetail)
	addCat("security", "Security, Safety & Governance", []CheckResult{cGov, cPin, cCISec, cSafe})

	// 6. Release & Operational Maturity (10)
	tplOK := isDir(filepath.Join(root, ".github", "ISSUE_TEMPLATE")) &&
		isFile(filepath.Join(root, ".github", "PULL_REQUEST_TEMPLATE.md"))
	tplScore, tplDetail := 0, "missing issue/PR templates"
	if tplOK {
		tplScore, tplDetail = 3, "present"
	}
	cTpl := makeCheck("templates", "Issue & PR templates", tplScore, 3, tplDetail)

	relFilesOK := isFile(filepath.Join(root, "CHANGELOG.md")) &&
		isFile(filepath.Join(root, ".github", "workflows", "release.yml"))
	relScore, relDetail := 0, "missing CHANGELOG or release.yml"
	if relFilesOK {
		relScore, relDetail = 3, "present"
	}
	cRel := makeCheck("release_wf", "Changelog & release workflow", relScore, 3, relDetail)

	version := parseScaffoldVersion(root)
	tagName := ""
	if version != "" {
		tagName = "v" + version
	}
	tagExists := false
	if tagName != "" {
		okGit, outGit := runCmd(root, "git", "tag", "--list", tagName)
		tagExists = okGit && strings.TrimSpace(outGit) == tagName
	}
	tagScore := 1
	tagDetail := "tag <unknown> not released yet"
	if tagExists {
		tagScore = 4
		tagDetail = fmt.Sprintf("tag %s exists", tagName)
	} else if tagName != "" {
		tagDetail = fmt.Sprintf("tag %s not released yet", tagName)
	}
	cTag := makeCheck("release_tag", "Tagged release matching SCAFFOLD_VERSION", tagScore, 4, tagDetail)
	addCat("release", "Release & Operational Maturity", []CheckResult{cTpl, cRel, cTag})

	total, maxTotal := 0, 0
	for _, cat := range categories {
		total += cat.Score
		maxTotal += cat.MaxScore
	}

	return Report{
		Version:    version,
		Total:      total,
		MaxTotal:   maxTotal,
		Grade:      gradeFor(total),
		Categories: categories,
		Findings:   findings,
	}
}

func renderText(r Report) string {
	var b strings.Builder
	fmt.Fprintf(&b, "agents-scaffold evaluation: %d/%d (Grade %s)\n", r.Total, r.MaxTotal, r.Grade)
	if r.Version != "" {
		fmt.Fprintf(&b, "version: %s\n", r.Version)
	}
	b.WriteByte('\n')
	for _, cat := range r.Categories {
		fmt.Fprintf(&b, "- %s: %d/%d\n", cat.Title, cat.Score, cat.MaxScore)
		for _, chk := range cat.Checks {
			mark := "FAIL"
			if chk.Status == "pass" {
				mark = "PASS"
			} else if chk.Status == "partial" {
				mark = "PART"
			}
			fmt.Fprintf(&b, "    [%s] %s: %d/%d — %s\n", mark, chk.Label, chk.Score, chk.MaxScore, chk.Detail)
		}
	}
	if len(r.Findings) > 0 {
		b.WriteString("\nDeductions:\n")
		for _, item := range r.Findings {
			fmt.Fprintf(&b, "  - %s\n", item)
		}
	}
	return strings.TrimRight(b.String(), "\n")
}

func main() {
	rootFlag := flag.String("root", "", "Repository root directory (auto-detected if omitted)")
	jsonFlag := flag.Bool("json", false, "Print JSON report")
	minScore := flag.Int("min-score", -1, "Exit 1 if total score is below this threshold")
	flag.Parse()

	root := *rootFlag
	if root == "" {
		found, err := findRepoRoot()
		if err != nil {
			fmt.Fprintf(os.Stderr, "Error: %v\n", err)
			os.Exit(2)
		}
		root = found
	} else {
		abs, err := filepath.Abs(root)
		if err != nil {
			fmt.Fprintf(os.Stderr, "Error: %v\n", err)
			os.Exit(2)
		}
		root = abs
	}

	report := evaluate(root)
	if *jsonFlag {
		enc := json.NewEncoder(os.Stdout)
		enc.SetEscapeHTML(false)
		enc.SetIndent("", "  ")
		if err := enc.Encode(report); err != nil {
			fmt.Fprintf(os.Stderr, "Error: %v\n", err)
			os.Exit(2)
		}
	} else {
		fmt.Println(renderText(report))
	}

	if *minScore >= 0 && report.Total < *minScore {
		os.Exit(1)
	}
}
