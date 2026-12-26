package main

import (
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

const (
	LineNeutral = "neutral"
	LineCovered = "covered"
	LineMissed  = "missed"
	LinePartial = "partial"
)

// SourceLine represents one rendered line of Go source code with coverage metadata.
type SourceLine struct {
	Number    int
	Text      string
	Status    string
	Count     int
	GutterTxt string
}

// SourceFileView is the view model for a per-file HTML coverage page.
type SourceFileView struct {
	ReportTitle   string
	File          *FileProfile
	RootRelHref   string
	Mode          string
	ShowCounts    bool
	Lines         []SourceLine
	SourceMissing bool
	SourceError   string
}

type lineCoverage struct {
	covered  bool
	missed   bool
	maxCount int
}

// BuildSourceView loads the source file from disk and projects block coverage onto lines.
func BuildSourceView(reportTitle string, file *FileProfile, rootDir string) SourceFileView {
	view := SourceFileView{
		ReportTitle: reportTitle,
		File:        file,
		RootRelHref: RelativeIndexHref(file.HTMLRelPath),
		Mode:        file.Mode,
		ShowCounts:  file.Mode != ModeSet,
	}

	diskPath := resolveSourcePath(rootDir, file)
	raw, err := os.ReadFile(diskPath)
	if err != nil {
		view.SourceMissing = true
		view.SourceError = fmt.Sprintf("Source file unavailable at %s (%v)", diskPath, err)
		return view
	}

	text := strings.ReplaceAll(string(raw), "\r\n", "\n")
	rawLines := strings.Split(text, "\n")
	// Drop a single trailing empty element produced by a final newline.
	if len(rawLines) > 0 && rawLines[len(rawLines)-1] == "" {
		rawLines = rawLines[:len(rawLines)-1]
	}

	covByLine := projectBlocksToLines(file.Blocks, len(rawLines))
	lines := make([]SourceLine, len(rawLines))
	for i, srcLine := range rawLines {
		lineNum := i + 1
		lc := covByLine[lineNum]
		status := classifyLine(lc)
		lines[i] = SourceLine{
			Number:    lineNum,
			Text:      srcLine,
			Status:    status,
			Count:     lc.maxCount,
			GutterTxt: formatGutter(status, lc.maxCount, view.ShowCounts),
		}
	}
	view.Lines = lines
	return view
}

func resolveSourcePath(rootDir string, file *FileProfile) string {
	candidate := filepath.Join(rootDir, filepath.FromSlash(file.RelPath))
	if _, err := os.Stat(candidate); err == nil {
		return candidate
	}
	if filepath.IsAbs(file.RawPath) {
		if _, err := os.Stat(file.RawPath); err == nil {
			return file.RawPath
		}
	}
	return candidate
}

func projectBlocksToLines(blocks []Block, totalLines int) []lineCoverage {
	cov := make([]lineCoverage, totalLines+1)
	for _, b := range blocks {
		startLine := b.StartLine
		endLine := b.EndLine
		// When a multi-line block ends at column 1 of the next line (typically a closing brace line),
		// exclude that boundary line so closing braces remain neutral.
		if endLine > startLine && b.EndCol <= 1 {
			endLine--
		}
		if startLine < 1 {
			startLine = 1
		}
		if endLine > totalLines {
			endLine = totalLines
		}
		for ln := startLine; ln <= endLine; ln++ {
			entry := &cov[ln]
			if b.Count > 0 {
				entry.covered = true
				if b.Count > entry.maxCount {
					entry.maxCount = b.Count
				}
			} else {
				entry.missed = true
			}
		}
	}
	return cov
}

func classifyLine(lc lineCoverage) string {
	switch {
	case lc.covered && lc.missed:
		return LinePartial
	case lc.covered:
		return LineCovered
	case lc.missed:
		return LineMissed
	default:
		return LineNeutral
	}
}

func formatGutter(status string, count int, showCounts bool) string {
	if status == LineNeutral {
		return ""
	}
	if !showCounts {
		if status == LineCovered {
			return "✓"
		}
		if status == LinePartial {
			return "◐"
		}
		return "✗"
	}
	if status == LineMissed {
		return "0"
	}
	return strconv.Itoa(count) + "×"
}
