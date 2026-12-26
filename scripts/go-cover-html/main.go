package main

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"path"
	"path/filepath"
	"strings"
	"time"
)

func main() {
	if err := run(os.Args[1:], os.Stdout, os.Stderr); err != nil {
		fmt.Fprintf(os.Stderr, "go-cover-html: %v\n", err)
		os.Exit(1)
	}
}

func run(args []string, stdout, stderr io.Writer) error {
	fs := flag.NewFlagSet("go-cover-html", flag.ContinueOnError)
	fs.SetOutput(stderr)

	var (
		inPath  string
		outDir  string
		rootDir string
		title   string
	)
	fs.StringVar(&inPath, "in", "", "path to Go coverprofile (required)")
	fs.StringVar(&outDir, "out", "", "output directory for HTML report (required)")
	fs.StringVar(&rootDir, "root", ".", "module root directory containing go.mod")
	fs.StringVar(&title, "title", "", "report title (defaults to module name or root folder basename)")

	if err := fs.Parse(args); err != nil {
		return err
	}
	if strings.TrimSpace(inPath) == "" {
		return errors.New("missing required -in flag")
	}
	if strings.TrimSpace(outDir) == "" {
		return errors.New("missing required -out flag")
	}

	absRoot, err := filepath.Abs(rootDir)
	if err != nil {
		return fmt.Errorf("resolve root dir %q: %w", rootDir, err)
	}

	modulePath, err := ReadModulePath(absRoot)
	if err != nil {
		return err
	}

	mode, profiles, err := ParseProfileFile(inPath)
	if err != nil {
		return err
	}

	resolvedTitle := deriveTitle(title, modulePath, absRoot)
	report := BuildReport(resolvedTitle, modulePath, mode, profiles, time.Now().UTC())

	renderer, err := NewRenderer()
	if err != nil {
		return err
	}
	if err := renderer.WriteReport(report, absRoot, outDir); err != nil {
		return err
	}

	fmt.Fprintf(
		stdout,
		"Generated HTML coverage report: %s (%d/%d statements, %.1f%%)\n",
		filepath.Join(outDir, "index.html"),
		report.Stats.CoveredStmts,
		report.Stats.TotalStmts,
		report.Stats.Percent,
	)
	return nil
}

func deriveTitle(explicit, modulePath, absRoot string) string {
	if trimmed := strings.TrimSpace(explicit); trimmed != "" {
		return trimmed
	}
	if modulePath != "" {
		if base := path.Base(strings.TrimSuffix(modulePath, "/")); base != "" && base != "." && base != "/" {
			return base
		}
		return modulePath
	}
	if base := filepath.Base(absRoot); base != "" && base != "." && base != string(filepath.Separator) {
		return base
	}
	return "Go Coverage Report"
}
