package main

import (
	"bytes"
	"fmt"
	"html/template"
	"os"
	"path"
	"path/filepath"
	"strings"
)

type indexTemplateData struct {
	Report *Report
	CSS    template.CSS
}

type sourceTemplateData struct {
	View SourceFileView
	CSS  template.CSS
}

// Renderer writes the HTML coverage index and per-file source pages.
type Renderer struct {
	indexTmpl  *template.Template
	sourceTmpl *template.Template
}

// NewRenderer compiles the embedded HTML templates.
func NewRenderer() (*Renderer, error) {
	idx, err := template.New("index").Parse(indexHTMLTemplate)
	if err != nil {
		return nil, fmt.Errorf("parse index template: %w", err)
	}
	src, err := template.New("source").Parse(sourceHTMLTemplate)
	if err != nil {
		return nil, fmt.Errorf("parse source template: %w", err)
	}
	return &Renderer{
		indexTmpl:  idx,
		sourceTmpl: src,
	}, nil
}

// WriteReport writes <outDir>/index.html and <outDir>/files/<rel-path>.html,
// removing any stale <outDir>/files directory beforehand.
func (r *Renderer) WriteReport(report *Report, rootDir, outDir string) error {
	if strings.TrimSpace(outDir) == "" {
		return fmt.Errorf("output directory must not be empty")
	}
	if err := os.MkdirAll(outDir, 0o755); err != nil {
		return fmt.Errorf("create output dir %q: %w", outDir, err)
	}

	filesDir := filepath.Join(outDir, "files")
	if err := os.RemoveAll(filesDir); err != nil {
		return fmt.Errorf("clean stale files dir %q: %w", filesDir, err)
	}

	indexPath := filepath.Join(outDir, "index.html")
	if err := r.renderToFile(r.indexTmpl, indexTemplateData{
		Report: report,
		CSS:    reportCSS,
	}, indexPath); err != nil {
		return fmt.Errorf("write index page: %w", err)
	}

	for _, file := range report.Files {
		outPath := filepath.Join(outDir, filepath.FromSlash(file.HTMLRelPath))
		if err := os.MkdirAll(filepath.Dir(outPath), 0o755); err != nil {
			return fmt.Errorf("create directory for %q: %w", file.HTMLRelPath, err)
		}
		view := BuildSourceView(report.Title, file, rootDir)
		if err := r.renderToFile(r.sourceTmpl, sourceTemplateData{
			View: view,
			CSS:  reportCSS,
		}, outPath); err != nil {
			return fmt.Errorf("write file page %q: %w", file.RelPath, err)
		}
	}
	return nil
}

func (r *Renderer) renderToFile(tmpl *template.Template, data any, destPath string) error {
	var buf bytes.Buffer
	if err := tmpl.Execute(&buf, data); err != nil {
		return fmt.Errorf("execute template: %w", err)
	}
	if err := os.WriteFile(destPath, buf.Bytes(), 0o644); err != nil {
		return fmt.Errorf("write %q: %w", destPath, err)
	}
	return nil
}

// RelativeIndexHref computes a relative link from a file page (e.g. "files/a/b/c.go.html")
// back to "index.html".
func RelativeIndexHref(htmlRelPath string) string {
	dir := path.Dir(path.Clean(strings.ReplaceAll(htmlRelPath, "\\", "/")))
	if dir == "." || dir == "/" || dir == "" {
		return "index.html"
	}
	depth := len(strings.Split(strings.Trim(dir, "/"), "/"))
	parts := make([]string, depth+1)
	for i := 0; i < depth; i++ {
		parts[i] = ".."
	}
	parts[depth] = "index.html"
	return path.Join(parts...)
}
