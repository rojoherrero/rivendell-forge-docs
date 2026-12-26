package main

import (
	"path"
	"sort"
	"strings"
	"time"
)

const (
	ModeSet    = "set"
	ModeCount  = "count"
	ModeAtomic = "atomic"
)

// Block represents a merged basic-block entry from a Go coverprofile.
type Block struct {
	StartLine int
	StartCol  int
	EndLine   int
	EndCol    int
	NumStmt   int
	Count     int
}

// Stats holds statement-level coverage totals and derived percentage.
type Stats struct {
	TotalStmts   int
	CoveredStmts int
	MissedStmts  int
	Percent      float64
}

// Tier returns the CSS badge/bar tier ("high", "medium", or "low") for Stats.
func (s Stats) Tier() string {
	return TierClass(s.Percent)
}

// TierClass maps a coverage percentage to its visual severity tier:
// high >= 85%, medium >= 70%, low < 70%.
func TierClass(pct float64) string {
	switch {
	case pct >= 85.0:
		return "high"
	case pct >= 70.0:
		return "medium"
	default:
		return "low"
	}
}

// ComputeStats calculates statement coverage totals from merged blocks.
func ComputeStats(blocks []Block) Stats {
	var total, covered int
	for _, b := range blocks {
		total += b.NumStmt
		if b.Count > 0 {
			covered += b.NumStmt
		}
	}
	return newStats(covered, total)
}

func newStats(covered, total int) Stats {
	pct := 0.0
	if total > 0 {
		pct = (float64(covered) / float64(total)) * 100.0
	}
	return Stats{
		TotalStmts:   total,
		CoveredStmts: covered,
		MissedStmts:  total - covered,
		Percent:      pct,
	}
}

// FileProfile represents parsed and normalized coverage data for a single Go source file.
type FileProfile struct {
	RawPath     string
	RelPath     string
	BaseName    string
	PkgPath     string
	HTMLRelPath string
	Mode        string
	Blocks      []Block
	Stats       Stats
}

// PackageSummary aggregates coverage across all files in a single Go package.
type PackageSummary struct {
	Name  string
	Stats Stats
	Files []*FileProfile
}

// Report is the top-level view model for the generated HTML coverage report.
type Report struct {
	Title       string
	ModulePath  string
	Mode        string
	GeneratedAt time.Time
	Stats       Stats
	Packages    []*PackageSummary
	Files       []*FileProfile
}

// BuildReport normalizes file paths, groups files by package, and aggregates statement coverage.
func BuildReport(title, modulePath, mode string, rawProfiles []*FileProfile, generatedAt time.Time) *Report {
	pkgMap := make(map[string]*PackageSummary)
	allFiles := make([]*FileProfile, 0, len(rawProfiles))

	var totalStmts, coveredStmts int
	for _, src := range rawProfiles {
		rel := StripModulePrefix(src.RawPath, modulePath)
		pkg := path.Dir(rel)
		if pkg == "" {
			pkg = "."
		}
		stats := ComputeStats(src.Blocks)
		fp := &FileProfile{
			RawPath:     src.RawPath,
			RelPath:     rel,
			BaseName:    path.Base(rel),
			PkgPath:     pkg,
			HTMLRelPath: path.Join("files", SanitizeRelPath(rel)+".html"),
			Mode:        src.Mode,
			Blocks:      src.Blocks,
			Stats:       stats,
		}
		allFiles = append(allFiles, fp)

		ps, ok := pkgMap[pkg]
		if !ok {
			ps = &PackageSummary{Name: pkg}
			pkgMap[pkg] = ps
		}
		ps.Files = append(ps.Files, fp)
		totalStmts += stats.TotalStmts
		coveredStmts += stats.CoveredStmts
	}

	sort.Slice(allFiles, func(i, j int) bool {
		return allFiles[i].RelPath < allFiles[j].RelPath
	})

	pkgs := make([]*PackageSummary, 0, len(pkgMap))
	for _, ps := range pkgMap {
		sort.Slice(ps.Files, func(i, j int) bool {
			return ps.Files[i].RelPath < ps.Files[j].RelPath
		})
		var pkgTotal, pkgCovered int
		for _, f := range ps.Files {
			pkgTotal += f.Stats.TotalStmts
			pkgCovered += f.Stats.CoveredStmts
		}
		ps.Stats = newStats(pkgCovered, pkgTotal)
		pkgs = append(pkgs, ps)
	}

	sort.Slice(pkgs, func(i, j int) bool {
		return pkgs[i].Name < pkgs[j].Name
	})

	return &Report{
		Title:       title,
		ModulePath:  modulePath,
		Mode:        mode,
		GeneratedAt: generatedAt,
		Stats:       newStats(coveredStmts, totalStmts),
		Packages:    pkgs,
		Files:       allFiles,
	}
}

// SanitizeRelPath removes leading slashes and parent traversal segments from a slash-separated path.
func SanitizeRelPath(relPath string) string {
	cleaned := path.Clean(strings.ReplaceAll(relPath, "\\", "/"))
	cleaned = strings.TrimPrefix(cleaned, "/")
	parts := strings.Split(cleaned, "/")
	safe := make([]string, 0, len(parts))
	for _, part := range parts {
		if part == "" || part == "." || part == ".." {
			continue
		}
		safe = append(safe, part)
	}
	if len(safe) == 0 {
		return "unknown.go"
	}
	return strings.Join(safe, "/")
}
