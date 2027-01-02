package main

import (
	"encoding/json"
	"os/exec"
	"path/filepath"
	"testing"
)

func repoRoot(t *testing.T) string {
	t.Helper()
	root, err := filepath.Abs(filepath.Join("..", ".."))
	if err != nil {
		t.Fatalf("resolve repo root: %v", err)
	}
	return root
}

func TestEvaluateReport(t *testing.T) {
	r := evaluate(repoRoot(t))
	if r.MaxTotal != 100 {
		t.Fatalf("expected max_total=100, got %d", r.MaxTotal)
	}
	if len(r.Categories) != 6 {
		t.Fatalf("expected 6 categories, got %d", len(r.Categories))
	}
	sum := 0
	for _, c := range r.Categories {
		sum += c.Score
	}
	if sum != r.Total {
		t.Fatalf("category sum %d != total %d", sum, r.Total)
	}
	if r.Grade != "A" && r.Grade != "B" && r.Grade != "C" && r.Grade != "D" {
		t.Fatalf("unexpected grade %q", r.Grade)
	}
}

func TestCLIThresholds(t *testing.T) {
	root := repoRoot(t)
	out, err := exec.Command("go", "run", ".", "--root", root, "--json").Output()
	if err != nil {
		t.Fatalf("go run --json failed: %v", err)
	}
	var report Report
	if err := json.Unmarshal(out, &report); err != nil {
		t.Fatalf("invalid json: %v", err)
	}
	if report.MaxTotal != 100 || len(report.Categories) != 6 {
		t.Fatalf("unexpected report: %+v", report)
	}

	if err := exec.Command("go", "run", ".", "--root", root, "--min-score", "80").Run(); err != nil {
		t.Fatalf("expected --min-score 80 to pass, got %v", err)
	}
	if err := exec.Command("go", "run", ".", "--root", root, "--min-score", "999").Run(); err == nil {
		t.Fatalf("expected --min-score 999 to fail")
	}
}
