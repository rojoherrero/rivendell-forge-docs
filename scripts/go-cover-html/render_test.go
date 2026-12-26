package main

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestRelativeIndexHref(t *testing.T) {
	cases := []struct {
		htmlRelPath string
		want        string
	}{
		{"files/main.go.html", "../index.html"},
		{"files/internal/app/service.go.html", "../../../index.html"},
		{"index.html", "index.html"},
	}
	for _, tc := range cases {
		if got := RelativeIndexHref(tc.htmlRelPath); got != tc.want {
			t.Errorf("RelativeIndexHref(%q) = %q, want %q", tc.htmlRelPath, got, tc.want)
		}
	}
}

func TestBuildSourceViewProjectionAndModes(t *testing.T) {
	root := t.TempDir()
	srcPath := filepath.Join(root, "internal", "demo", "sample.go")
	if err := os.MkdirAll(filepath.Dir(srcPath), 0o755); err != nil {
		t.Fatal(err)
	}
	source := strings.Join([]string{
		"package demo",
		"",
		"func Check(ok bool) int {",
		"\tif ok { return 1 }",
		"\treturn 0",
		"}",
		"",
	}, "\n")
	if err := os.WriteFile(srcPath, []byte(source), 0o644); err != nil {
		t.Fatal(err)
	}

	fp := &FileProfile{
		RawPath:     "example.com/mod/internal/demo/sample.go",
		RelPath:     "internal/demo/sample.go",
		BaseName:    "sample.go",
		PkgPath:     "internal/demo",
		HTMLRelPath: "files/internal/demo/sample.go.html",
		Mode:        ModeAtomic,
		Blocks: []Block{
			// Line 4 has both covered condition and missed body -> partial
			{StartLine: 4, StartCol: 2, EndLine: 4, EndCol: 8, NumStmt: 1, Count: 5},
			{StartLine: 4, StartCol: 9, EndLine: 4, EndCol: 19, NumStmt: 1, Count: 0},
			// Line 5 ends at line 6 col 1 (closing brace) -> only line 5 should be covered
			{StartLine: 5, StartCol: 2, EndLine: 6, EndCol: 1, NumStmt: 1, Count: 3},
		},
	}

	view := BuildSourceView("demo", fp, root)
	if view.SourceMissing {
		t.Fatalf("expected source to be found, got error: %s", view.SourceError)
	}
	if len(view.Lines) != 6 {
		t.Fatalf("len(Lines) = %d, want 6", len(view.Lines))
	}
	if view.RootRelHref != "../../../index.html" {
		t.Errorf("RootRelHref = %q, want ../../../index.html", view.RootRelHref)
	}
	if view.Lines[0].Status != LineNeutral || view.Lines[2].Status != LineNeutral {
		t.Errorf("expected lines 1 and 3 neutral, got %q and %q", view.Lines[0].Status, view.Lines[2].Status)
	}
	if view.Lines[3].Status != LinePartial || view.Lines[3].GutterTxt != "5×" {
		t.Errorf("line 4 = (%q, %q), want (partial, 5×)", view.Lines[3].Status, view.Lines[3].GutterTxt)
	}
	if view.Lines[4].Status != LineCovered || view.Lines[4].GutterTxt != "3×" {
		t.Errorf("line 5 = (%q, %q), want (covered, 3×)", view.Lines[4].Status, view.Lines[4].GutterTxt)
	}
	if view.Lines[5].Status != LineNeutral {
		t.Errorf("closing brace line 6 status = %q, want neutral", view.Lines[5].Status)
	}

	// Verify set mode uses check/cross symbols instead of numeric counts.
	fp.Mode = ModeSet
	setView := BuildSourceView("demo", fp, root)
	if setView.ShowCounts {
		t.Errorf("ShowCounts should be false in set mode")
	}
	if setView.Lines[4].GutterTxt != "✓" {
		t.Errorf("set mode covered gutter = %q, want ✓", setView.Lines[4].GutterTxt)
	}
}

func TestBuildSourceViewMissingFileFallback(t *testing.T) {
	fp := &FileProfile{
		RawPath:     "example.com/mod/missing.go",
		RelPath:     "missing.go",
		BaseName:    "missing.go",
		PkgPath:     ".",
		HTMLRelPath: "files/missing.go.html",
		Mode:        ModeSet,
	}
	view := BuildSourceView("demo", fp, t.TempDir())
	if !view.SourceMissing || view.SourceError == "" {
		t.Fatalf("expected SourceMissing=true with diagnostic error")
	}
}

func TestRendererWriteReportCleansStaleFilesAndEscapesHTML(t *testing.T) {
	root := t.TempDir()
	outDir := t.TempDir()

	// Seed a stale file under <outDir>/files to ensure WriteReport cleans it.
	stalePath := filepath.Join(outDir, "files", "old", "stale.go.html")
	if err := os.MkdirAll(filepath.Dir(stalePath), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(stalePath, []byte("stale"), 0o644); err != nil {
		t.Fatal(err)
	}

	// Create a Go source file containing HTML-sensitive characters.
	srcFile := filepath.Join(root, "pkg", "xss.go")
	if err := os.MkdirAll(filepath.Dir(srcFile), 0o755); err != nil {
		t.Fatal(err)
	}
	srcCode := "package pkg\n\nfunc Tag() string {\n\treturn \"<script>alert('xss')</script>\"\n}\n"
	if err := os.WriteFile(srcFile, []byte(srcCode), 0o644); err != nil {
		t.Fatal(err)
	}

	report := BuildReport(
		"Test <Title>",
		"example.com/demo",
		ModeCount,
		[]*FileProfile{
			{
				RawPath: "example.com/demo/pkg/xss.go",
				Mode:    ModeCount,
				Blocks: []Block{
					{StartLine: 4, StartCol: 2, EndLine: 5, EndCol: 1, NumStmt: 1, Count: 2},
				},
			},
		},
		time.Date(2026, 4, 15, 12, 0, 0, 0, time.UTC),
	)

	renderer, err := NewRenderer()
	if err != nil {
		t.Fatalf("NewRenderer failed: %v", err)
	}
	if err := renderer.WriteReport(report, root, outDir); err != nil {
		t.Fatalf("WriteReport failed: %v", err)
	}

	// Stale file must be removed.
	if _, err := os.Stat(stalePath); !os.IsNotExist(err) {
		t.Errorf("expected stale file %s to be deleted", stalePath)
	}

	// Check index.html contents.
	indexBytes, err := os.ReadFile(filepath.Join(outDir, "index.html"))
	if err != nil {
		t.Fatalf("read index.html: %v", err)
	}
	indexHTML := string(indexBytes)
	if !strings.Contains(indexHTML, "Test &lt;Title&gt;") {
		t.Errorf("index.html did not escape report title")
	}
	if !strings.Contains(indexHTML, "prefers-color-scheme: dark") {
		t.Errorf("index.html missing dark mode media query")
	}
	if strings.Contains(indexHTML, "https://") || strings.Contains(indexHTML, "http://") {
		t.Errorf("index.html should not reference external URLs")
	}
	if !strings.Contains(indexHTML, "files/pkg/xss.go.html") {
		t.Errorf("index.html missing link to files/pkg/xss.go.html")
	}

	// Check per-file source page escaping & breadcrumb.
	fileBytes, err := os.ReadFile(filepath.Join(outDir, "files", "pkg", "xss.go.html"))
	if err != nil {
		t.Fatalf("read per-file HTML: %v", err)
	}
	fileHTML := string(fileBytes)
	if strings.Contains(fileHTML, "<script>alert") {
		t.Fatalf("source page contains unescaped <script> tag")
	}
	if !strings.Contains(fileHTML, "&lt;script&gt;alert(&#39;xss&#39;)&lt;/script&gt;") {
		t.Errorf("source page did not properly escape Go source code")
	}
	if !strings.Contains(fileHTML, `href="../../index.html"`) {
		t.Errorf("source page missing relative breadcrumb back to index.html")
	}
}

func TestRunCLI(t *testing.T) {
	t.Run("rejects missing required flags", func(t *testing.T) {
		var out, errBuf bytes.Buffer
		if err := run([]string{"-out", t.TempDir()}, &out, &errBuf); err == nil {
			t.Fatal("expected error for missing -in")
		}
		if err := run([]string{"-in", "cov.out"}, &out, &errBuf); err == nil {
			t.Fatal("expected error for missing -out")
		}
	})

	t.Run("runs end-to-end and derives title from go.mod", func(t *testing.T) {
		root := t.TempDir()
		outDir := filepath.Join(t.TempDir(), "report")
		if err := os.WriteFile(filepath.Join(root, "go.mod"), []byte("module github.com/acme/forge-demo\n\ngo 1.27.5\n"), 0o644); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(root, "app.go"), []byte("package main\nfunc main() { println(1) }\n"), 0o644); err != nil {
			t.Fatal(err)
		}
		covFile := filepath.Join(root, "coverage.out")
		covData := "mode: atomic\ngithub.com/acme/forge-demo/app.go:2.13,2.27 1 1\n"
		if err := os.WriteFile(covFile, []byte(covData), 0o644); err != nil {
			t.Fatal(err)
		}

		var stdout, stderr bytes.Buffer
		err := run([]string{"-in", covFile, "-out", outDir, "-root", root}, &stdout, &stderr)
		if err != nil {
			t.Fatalf("run returned error: %v (stderr: %s)", err, stderr.String())
		}
		if !strings.Contains(stdout.String(), "1/1 statements, 100.0%") {
			t.Errorf("unexpected stdout: %q", stdout.String())
		}
		indexBytes, err := os.ReadFile(filepath.Join(outDir, "index.html"))
		if err != nil {
			t.Fatal(err)
		}
		if !strings.Contains(string(indexBytes), "<h1>forge-demo</h1>") {
			t.Errorf("expected derived title forge-demo in index.html")
		}
	})
}
