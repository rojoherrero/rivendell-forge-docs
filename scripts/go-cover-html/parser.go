package main

import (
	"bufio"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
)

// ReadModulePath extracts the module path from <rootDir>/go.mod.
// If go.mod does not exist, it returns an empty string and nil error.
func ReadModulePath(rootDir string) (string, error) {
	modFile := filepath.Join(rootDir, "go.mod")
	f, err := os.Open(modFile)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return "", nil
		}
		return "", fmt.Errorf("open go.mod: %w", err)
	}
	defer f.Close()

	return parseModulePath(f)
}

func parseModulePath(r io.Reader) (string, error) {
	scanner := bufio.NewScanner(r)
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if idx := strings.Index(line, "//"); idx >= 0 {
			line = strings.TrimSpace(line[:idx])
		}
		if !strings.HasPrefix(line, "module") {
			continue
		}
		rest := strings.TrimSpace(strings.TrimPrefix(line, "module"))
		if rest == "" {
			continue
		}
		fields := strings.Fields(rest)
		if len(fields) == 0 {
			continue
		}
		mod := fields[0]
		if unquoted, err := strconv.Unquote(mod); err == nil {
			return unquoted, nil
		}
		return mod, nil
	}
	if err := scanner.Err(); err != nil {
		return "", fmt.Errorf("scan go.mod: %w", err)
	}
	return "", nil
}

// StripModulePrefix removes "<modulePath>/" from rawPath when present and normalizes path separators.
func StripModulePrefix(rawPath, modulePath string) string {
	normalized := strings.ReplaceAll(rawPath, "\\", "/")
	if modulePath != "" {
		prefix := strings.TrimSuffix(modulePath, "/") + "/"
		if strings.HasPrefix(normalized, prefix) {
			normalized = strings.TrimPrefix(normalized, prefix)
		}
	}
	cleaned := path.Clean(normalized)
	if cleaned == "." {
		return normalized
	}
	return cleaned
}

// ParseProfileFile reads and parses a Go coverprofile from disk.
func ParseProfileFile(profilePath string) (string, []*FileProfile, error) {
	f, err := os.Open(profilePath)
	if err != nil {
		return "", nil, fmt.Errorf("open coverprofile %q: %w", profilePath, err)
	}
	defer f.Close()
	return ParseProfile(f)
}

// ParseProfile parses a Go coverprofile stream, merging repeated blocks across packages
// so statement totals match `go tool cover -func`.
func ParseProfile(r io.Reader) (string, []*FileProfile, error) {
	scanner := bufio.NewScanner(r)
	scanner.Buffer(make([]byte, 0, 64*1024), 1024*1024)

	files := make(map[string]*FileProfile)
	var mode string
	lineNum := 0

	for scanner.Scan() {
		lineNum++
		line := strings.TrimSpace(scanner.Text())
		if line == "" {
			continue
		}
		if strings.HasPrefix(line, "mode:") {
			parsedMode := strings.TrimSpace(strings.TrimPrefix(line, "mode:"))
			if !isValidMode(parsedMode) {
				return "", nil, fmt.Errorf("line %d: unsupported coverage mode %q", lineNum, parsedMode)
			}
			if mode == "" {
				mode = parsedMode
			} else if mode != parsedMode {
				return "", nil, fmt.Errorf("line %d: conflicting coverage mode %q (already %q)", lineNum, parsedMode, mode)
			}
			continue
		}
		if mode == "" {
			return "", nil, fmt.Errorf("line %d: missing mode header before profile entry", lineNum)
		}

		fn, blk, err := parseProfileLine(line)
		if err != nil {
			return "", nil, fmt.Errorf("line %d: %w", lineNum, err)
		}
		fp, ok := files[fn]
		if !ok {
			fp = &FileProfile{
				RawPath: fn,
				Mode:    mode,
			}
			files[fn] = fp
		}
		fp.Blocks = append(fp.Blocks, blk)
	}
	if err := scanner.Err(); err != nil {
		return "", nil, fmt.Errorf("scan coverprofile: %w", err)
	}
	if mode == "" {
		return "", nil, errors.New("empty coverprofile: missing mode header")
	}

	profiles := make([]*FileProfile, 0, len(files))
	for _, fp := range files {
		merged, err := mergeBlocks(fp.Blocks, mode)
		if err != nil {
			return "", nil, fmt.Errorf("merge blocks for %s: %w", fp.RawPath, err)
		}
		fp.Blocks = merged
		profiles = append(profiles, fp)
	}

	sort.Slice(profiles, func(i, j int) bool {
		return profiles[i].RawPath < profiles[j].RawPath
	})
	return mode, profiles, nil
}

func isValidMode(mode string) bool {
	return mode == ModeSet || mode == ModeCount || mode == ModeAtomic
}

// parseProfileLine parses "<file>:<startLine>.<startCol>,<endLine>.<endCol> <numStmt> <count>".
func parseProfileLine(line string) (string, Block, error) {
	end := len(line)
	var b Block
	var err error

	if b.Count, end, err = seekBackInt(line, ' ', end, "count"); err != nil {
		return "", Block{}, err
	}
	if b.NumStmt, end, err = seekBackInt(line, ' ', end, "numStmt"); err != nil {
		return "", Block{}, err
	}
	if b.EndCol, end, err = seekBackInt(line, '.', end, "endCol"); err != nil {
		return "", Block{}, err
	}
	if b.EndLine, end, err = seekBackInt(line, ',', end, "endLine"); err != nil {
		return "", Block{}, err
	}
	if b.StartCol, end, err = seekBackInt(line, '.', end, "startCol"); err != nil {
		return "", Block{}, err
	}
	if b.StartLine, end, err = seekBackInt(line, ':', end, "startLine"); err != nil {
		return "", Block{}, err
	}

	fileName := line[:end]
	if fileName == "" {
		return "", Block{}, errors.New("blank filename in profile line")
	}
	return fileName, b, nil
}

func seekBackInt(line string, sep byte, end int, field string) (int, int, error) {
	for i := end - 1; i >= 0; i-- {
		if line[i] == sep {
			v, err := strconv.Atoi(line[i+1 : end])
			if err != nil {
				return 0, 0, fmt.Errorf("invalid %s: %w", field, err)
			}
			if v < 0 {
				return 0, 0, fmt.Errorf("negative %s: %d", field, v)
			}
			return v, i, nil
		}
	}
	return 0, 0, fmt.Errorf("missing %q separator before %s", string(sep), field)
}

func mergeBlocks(blocks []Block, mode string) ([]Block, error) {
	if len(blocks) <= 1 {
		return blocks, nil
	}

	sorted := make([]Block, len(blocks))
	copy(sorted, blocks)
	sort.Slice(sorted, func(i, j int) bool {
		a, b := sorted[i], sorted[j]
		if a.StartLine != b.StartLine {
			return a.StartLine < b.StartLine
		}
		if a.StartCol != b.StartCol {
			return a.StartCol < b.StartCol
		}
		if a.EndLine != b.EndLine {
			return a.EndLine < b.EndLine
		}
		return a.EndCol < b.EndCol
	})

	merged := sorted[:1]
	for _, cur := range sorted[1:] {
		last := &merged[len(merged)-1]
		if cur.StartLine == last.StartLine &&
			cur.StartCol == last.StartCol &&
			cur.EndLine == last.EndLine &&
			cur.EndCol == last.EndCol {
			if cur.NumStmt != last.NumStmt {
				return nil, fmt.Errorf(
					"inconsistent NumStmt at %d.%d,%d.%d: %d vs %d",
					cur.StartLine, cur.StartCol, cur.EndLine, cur.EndCol,
					last.NumStmt, cur.NumStmt,
				)
			}
			if mode == ModeSet {
				if cur.Count > last.Count {
					last.Count = cur.Count
				}
			} else {
				last.Count += cur.Count
			}
			continue
		}
		merged = append(merged, cur)
	}
	return merged, nil
}
