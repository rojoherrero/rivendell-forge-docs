package main

import (
	"math"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestParseProfileModesAndMerging(t *testing.T) {
	t.Run("atomic merges repeated coverpkg blocks by summing counts", func(t *testing.T) {
		input := strings.Join([]string{
			"mode: atomic",
			"github.com/acme/svc/internal/app/service.go:10.2,12.1 2 0",
			"github.com/acme/svc/internal/app/service.go:15.2,17.1 3 1",
			// Same blocks repeated from another package's test run under -coverpkg=./...
			"github.com/acme/svc/internal/app/service.go:10.2,12.1 2 4",
			"github.com/acme/svc/internal/app/service.go:15.2,17.1 3 2",
			"github.com/acme/svc/internal/app/service.go:20.2,22.1 5 0",
		}, "\n")

		mode, profiles, err := ParseProfile(strings.NewReader(input))
		if err != nil {
			t.Fatalf("ParseProfile returned error: %v", err)
		}
		if mode != ModeAtomic {
			t.Fatalf("mode = %q, want %q", mode, ModeAtomic)
		}
		if len(profiles) != 1 {
			t.Fatalf("len(profiles) = %d, want 1", len(profiles))
		}

		blocks := profiles[0].Blocks
		if len(blocks) != 3 {
			t.Fatalf("len(blocks) = %d, want 3", len(blocks))
		}
		if blocks[0].Count != 4 {
			t.Errorf("block[0].Count = %d, want 4", blocks[0].Count)
		}
		if blocks[1].Count != 3 {
			t.Errorf("block[1].Count = %d, want 3", blocks[1].Count)
		}
		if blocks[2].Count != 0 {
			t.Errorf("block[2].Count = %d, want 0", blocks[2].Count)
		}

		stats := ComputeStats(blocks)
		if stats.TotalStmts != 10 || stats.CoveredStmts != 5 || stats.MissedStmts != 5 {
			t.Errorf("unexpected stats: %+v", stats)
		}
		if math.Abs(stats.Percent-50.0) > 1e-6 {
			t.Errorf("Percent = %.4f, want 50.0", stats.Percent)
		}
	})

	t.Run("set mode merges repeated blocks with max instead of sum", func(t *testing.T) {
		input := strings.Join([]string{
			"mode: set",
			"github.com/acme/svc/a.go:1.1,2.1 2 1",
			"github.com/acme/svc/a.go:1.1,2.1 2 1",
			"github.com/acme/svc/a.go:3.1,4.1 2 0",
			"github.com/acme/svc/a.go:3.1,4.1 2 1",
		}, "\n")

		mode, profiles, err := ParseProfile(strings.NewReader(input))
		if err != nil {
			t.Fatalf("ParseProfile returned error: %v", err)
		}
		if mode != ModeSet {
			t.Fatalf("mode = %q, want %q", mode, ModeSet)
		}
		for i, b := range profiles[0].Blocks {
			if b.Count != 1 {
				t.Errorf("block[%d].Count = %d, want 1", i, b.Count)
			}
		}
	})

	t.Run("count mode sums repeated blocks across concatenated profiles", func(t *testing.T) {
		input := strings.Join([]string{
			"mode: count",
			"github.com/acme/svc/a.go:1.1,2.1 1 3",
			"mode: count",
			"github.com/acme/svc/a.go:1.1,2.1 1 7",
		}, "\n")

		mode, profiles, err := ParseProfile(strings.NewReader(input))
		if err != nil {
			t.Fatalf("ParseProfile returned error: %v", err)
		}
		if mode != ModeCount {
			t.Fatalf("mode = %q, want %q", mode, ModeCount)
		}
		if profiles[0].Blocks[0].Count != 10 {
			t.Errorf("Count = %d, want 10", profiles[0].Blocks[0].Count)
		}
	})
}

func TestParseProfileErrors(t *testing.T) {
	cases := []struct {
		name  string
		input string
	}{
		{name: "empty input", input: ""},
		{name: "missing mode header", input: "a.go:1.1,2.1 1 1\n"},
		{name: "unsupported mode", input: "mode: bogus\na.go:1.1,2.1 1 1\n"},
		{name: "conflicting mode", input: "mode: set\nmode: atomic\n"},
		{name: "malformed line", input: "mode: set\nnot-a-valid-line\n"},
		{name: "blank filename", input: "mode: set\n:1.1,2.1 1 1\n"},
		{name: "negative count", input: "mode: count\na.go:1.1,2.1 1 -1\n"},
		{
			name: "inconsistent NumStmt",
			input: "mode: count\n" +
				"a.go:1.1,2.1 2 1\n" +
				"a.go:1.1,2.1 3 1\n",
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if _, _, err := ParseProfile(strings.NewReader(tc.input)); err == nil {
				t.Fatalf("expected error for %s, got nil", tc.name)
			}
		})
	}
}

func TestReadModulePath(t *testing.T) {
	t.Run("missing go.mod returns empty without error", func(t *testing.T) {
		dir := t.TempDir()
		mod, err := ReadModulePath(dir)
		if err != nil {
			t.Fatalf("unexpected error: %v", err)
		}
		if mod != "" {
			t.Fatalf("mod = %q, want empty", mod)
		}
	})

	t.Run("parses standard module directive", func(t *testing.T) {
		dir := t.TempDir()
		content := "// comment\nmodule github.com/rojoherrero/rivendell-forge-commissions // trailing\n\ngo 1.27.5\n"
		if err := os.WriteFile(filepath.Join(dir, "go.mod"), []byte(content), 0o644); err != nil {
			t.Fatal(err)
		}
		mod, err := ReadModulePath(dir)
		if err != nil {
			t.Fatalf("unexpected error: %v", err)
		}
		if mod != "github.com/rojoherrero/rivendell-forge-commissions" {
			t.Fatalf("mod = %q, want github.com/rojoherrero/rivendell-forge-commissions", mod)
		}
	})

	t.Run("parses quoted module directive", func(t *testing.T) {
		dir := t.TempDir()
		content := "module \"example.com/quoted/mod\"\n"
		if err := os.WriteFile(filepath.Join(dir, "go.mod"), []byte(content), 0o644); err != nil {
			t.Fatal(err)
		}
		mod, err := ReadModulePath(dir)
		if err != nil {
			t.Fatalf("unexpected error: %v", err)
		}
		if mod != "example.com/quoted/mod" {
			t.Fatalf("mod = %q, want example.com/quoted/mod", mod)
		}
	})
}

func TestStripModulePrefixAndBuildReport(t *testing.T) {
	if got := StripModulePrefix("github.com/acme/app/internal/svc/a.go", "github.com/acme/app"); got != "internal/svc/a.go" {
		t.Errorf("StripModulePrefix = %q, want internal/svc/a.go", got)
	}
	if got := StripModulePrefix("other.com/pkg/b.go", "github.com/acme/app"); got != "other.com/pkg/b.go" {
		t.Errorf("StripModulePrefix = %q, want other.com/pkg/b.go", got)
	}
	if got := SanitizeRelPath("../escape/../../foo.go"); got != "foo.go" {
		t.Errorf("SanitizeRelPath = %q, want foo.go", got)
	}
	if got := SanitizeRelPath("../a/b/foo.go"); got != "a/b/foo.go" {
		t.Errorf("SanitizeRelPath = %q, want a/b/foo.go", got)
	}

	raw := []*FileProfile{
		{
			RawPath: "github.com/acme/app/internal/b/b.go",
			Mode:    ModeAtomic,
			Blocks:  []Block{{StartLine: 1, StartCol: 1, EndLine: 2, EndCol: 1, NumStmt: 10, Count: 1}},
		},
		{
			RawPath: "github.com/acme/app/internal/a/a.go",
			Mode:    ModeAtomic,
			Blocks: []Block{
				{StartLine: 1, StartCol: 1, EndLine: 2, EndCol: 1, NumStmt: 7, Count: 2},
				{StartLine: 3, StartCol: 1, EndLine: 4, EndCol: 1, NumStmt: 3, Count: 0},
			},
		},
		{
			RawPath: "github.com/acme/app/main.go",
			Mode:    ModeAtomic,
			Blocks:  []Block{{StartLine: 1, StartCol: 1, EndLine: 2, EndCol: 1, NumStmt: 10, Count: 0}},
		},
	}

	report := BuildReport("acme", "github.com/acme/app", ModeAtomic, raw, time.Unix(1700000000, 0).UTC())
	if len(report.Packages) != 3 {
		t.Fatalf("len(Packages) = %d, want 3", len(report.Packages))
	}
	if report.Packages[0].Name != "." || report.Packages[1].Name != "internal/a" || report.Packages[2].Name != "internal/b" {
		t.Errorf("unexpected package order: %q, %q, %q", report.Packages[0].Name, report.Packages[1].Name, report.Packages[2].Name)
	}
	if report.Packages[0].Stats.Tier() != "low" {
		t.Errorf("main.go tier = %q, want low", report.Packages[0].Stats.Tier())
	}
	if report.Packages[1].Stats.Tier() != "medium" {
		t.Errorf("internal/a tier = %q, want medium", report.Packages[1].Stats.Tier())
	}
	if report.Packages[2].Stats.Tier() != "high" {
		t.Errorf("internal/b tier = %q, want high", report.Packages[2].Stats.Tier())
	}
	if report.Stats.TotalStmts != 30 || report.Stats.CoveredStmts != 17 || report.Stats.MissedStmts != 13 {
		t.Errorf("unexpected overall stats: %+v", report.Stats)
	}
}

func TestTierClassBoundaries(t *testing.T) {
	cases := []struct {
		pct  float64
		want string
	}{
		{0.0, "low"},
		{69.9, "low"},
		{70.0, "medium"},
		{84.9, "medium"},
		{85.0, "high"},
		{100.0, "high"},
	}
	for _, tc := range cases {
		if got := TierClass(tc.pct); got != tc.want {
			t.Errorf("TierClass(%.1f) = %q, want %q", tc.pct, got, tc.want)
		}
	}
}
