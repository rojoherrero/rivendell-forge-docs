package main

import "html/template"

const reportCSS = template.CSS(`
:root {
  color-scheme: light dark;
  --bg: #f8fafc; --surface: #ffffff; --surface-alt: #f1f5f9;
  --border: #e2e8f0; --border-strong: #cbd5e1;
  --text: #0f172a; --text-muted: #475569; --text-subtle: #64748b;
  --accent: #4f46e5; --accent-soft: #eef2ff;
  --high: #16a34a; --high-bg: #dcfce7; --high-text: #166534;
  --medium: #d97706; --medium-bg: #fef3c7; --medium-text: #92400e;
  --low: #dc2626; --low-bg: #fee2e2; --low-text: #991b1b;
  --line-cov-bg: rgba(22, 163, 74, 0.14); --line-cov-gutter: rgba(22, 163, 74, 0.24);
  --line-miss-bg: rgba(220, 38, 38, 0.14); --line-miss-gutter: rgba(220, 38, 38, 0.24);
  --line-partial-bg: rgba(217, 119, 6, 0.16); --line-partial-gutter: rgba(217, 119, 6, 0.26);
  --shadow: 0 1px 2px rgba(15, 23, 42, 0.06), 0 1px 3px rgba(15, 23, 42, 0.08);
  --radius: 10px;
  --font-sans: ui-sans-serif, system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
  --font-mono: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, "Liberation Mono", monospace;
}
@media (prefers-color-scheme: dark) {
  :root {
    --bg: #0f172a; --surface: #1e293b; --surface-alt: #162032;
    --border: #334155; --border-strong: #475569;
    --text: #f8fafc; --text-muted: #cbd5e1; --text-subtle: #94a3b8;
    --accent: #818cf8; --accent-soft: rgba(99, 102, 241, 0.18);
    --high: #22c55e; --high-bg: rgba(34, 197, 94, 0.18); --high-text: #86efac;
    --medium: #f59e0b; --medium-bg: rgba(245, 158, 11, 0.18); --medium-text: #fcd34d;
    --low: #ef4444; --low-bg: rgba(239, 68, 68, 0.18); --low-text: #fca5a5;
    --line-cov-bg: rgba(34, 197, 94, 0.16); --line-cov-gutter: rgba(34, 197, 94, 0.28);
    --line-miss-bg: rgba(239, 68, 68, 0.18); --line-miss-gutter: rgba(239, 68, 68, 0.30);
    --line-partial-bg: rgba(245, 158, 11, 0.18); --line-partial-gutter: rgba(245, 158, 11, 0.30);
    --shadow: 0 1px 3px rgba(0, 0, 0, 0.35);
  }
}

* { box-sizing: border-box; }
body {
  margin: 0;
  background: var(--bg);
  color: var(--text);
  font-family: var(--font-sans);
  font-size: 14px;
  line-height: 1.5;
}
a { color: var(--accent); text-decoration: none; }
a:hover { text-decoration: underline; }
.mono { font-family: var(--font-mono); }

.container { max-width: 1240px; margin: 0 auto; padding: 24px 20px 48px; }
.topbar {
  display: flex; flex-wrap: wrap; align-items: center;
  justify-content: space-between; gap: 16px; margin-bottom: 20px;
}
.title-group h1 { margin: 0; font-size: 22px; font-weight: 700; letter-spacing: -0.02em; }
.subtitle {
  margin: 4px 0 0; color: var(--text-muted); font-size: 13px;
  display: flex; flex-wrap: wrap; align-items: center; gap: 8px;
}

.pill {
  display: inline-flex; align-items: center; padding: 2px 9px; border-radius: 999px;
  font-size: 12px; font-weight: 600; background: var(--accent-soft); color: var(--accent);
}
.badge {
  display: inline-flex; align-items: center; justify-content: center; min-width: 58px;
  padding: 3px 9px; border-radius: 999px; font-size: 12px; font-weight: 700;
  font-variant-numeric: tabular-nums;
}
.badge.lg { font-size: 16px; padding: 6px 14px; }
.badge.high { background: var(--high-bg); color: var(--high-text); }
.badge.medium { background: var(--medium-bg); color: var(--medium-text); }
.badge.low { background: var(--low-bg); color: var(--low-text); }

.cards {
  display: grid; grid-template-columns: repeat(auto-fit, minmax(160px, 1fr));
  gap: 12px; margin-bottom: 20px;
}
.card {
  background: var(--surface); border: 1px solid var(--border);
  border-radius: var(--radius); padding: 14px 16px; box-shadow: var(--shadow);
}
.card-label {
  font-size: 12px; font-weight: 600; color: var(--text-subtle);
  text-transform: uppercase; letter-spacing: 0.04em;
}
.card-value { margin-top: 6px; font-size: 24px; font-weight: 700; font-variant-numeric: tabular-nums; }
.card-value.high { color: var(--high); }
.card-value.medium { color: var(--medium); }
.card-value.low { color: var(--low); }

.progress {
  width: 100%; height: 8px; background: var(--surface-alt);
  border: 1px solid var(--border); border-radius: 999px; overflow: hidden;
}
.progress-fill { height: 100%; border-radius: 999px; }
.progress-fill.high { background: var(--high); }
.progress-fill.medium { background: var(--medium); }
.progress-fill.low { background: var(--low); }

.toolbar {
  display: flex; flex-wrap: wrap; align-items: center;
  justify-content: space-between; gap: 10px; margin-bottom: 16px;
}
.search-input {
  flex: 1 1 260px; max-width: 420px; padding: 8px 12px; border-radius: 8px;
  border: 1px solid var(--border-strong); background: var(--surface); color: var(--text); font-size: 13px;
}
.search-input:focus { outline: 2px solid var(--accent); outline-offset: 1px; }
.btn-group { display: flex; gap: 8px; }
.btn {
  padding: 7px 12px; border-radius: 8px; border: 1px solid var(--border-strong);
  background: var(--surface); color: var(--text); font-size: 12px; font-weight: 600; cursor: pointer;
}
.btn:hover { background: var(--surface-alt); }

details.pkg {
  background: var(--surface); border: 1px solid var(--border);
  border-radius: var(--radius); box-shadow: var(--shadow); margin-bottom: 14px; overflow: hidden;
}
details.pkg > summary {
  list-style: none; cursor: pointer; padding: 12px 16px;
  background: var(--surface-alt); border-bottom: 1px solid transparent;
  display: grid; grid-template-columns: minmax(200px, 1fr) 150px 120px 80px;
  align-items: center; gap: 12px;
}
details.pkg[open] > summary { border-bottom-color: var(--border); }
details.pkg > summary::-webkit-details-marker { display: none; }
.pkg-name {
  font-family: var(--font-mono); font-weight: 600;
  display: flex; align-items: center; gap: 8px; overflow-wrap: anywhere;
}
.pkg-caret { display: inline-block; font-size: 11px; color: var(--text-subtle); transition: transform 0.15s ease; }
details.pkg[open] .pkg-caret { transform: rotate(90deg); }
.pkg-meta { color: var(--text-subtle); font-size: 12px; font-weight: 400; font-family: var(--font-sans); }

table.files { width: 100%; border-collapse: collapse; }
table.files th, table.files td {
  padding: 9px 16px; border-bottom: 1px solid var(--border);
  text-align: left; font-variant-numeric: tabular-nums;
}
table.files tr:last-child td { border-bottom: none; }
table.files th {
  font-size: 11px; font-weight: 600; text-transform: uppercase;
  letter-spacing: 0.04em; color: var(--text-subtle);
}
table.files tbody tr:hover { background: var(--surface-alt); }
.col-bar { width: 150px; }
.col-num { width: 120px; text-align: right !important; color: var(--text-muted); }
.col-pct { width: 80px; text-align: right !important; }

.breadcrumb {
  display: flex; flex-wrap: wrap; align-items: center; gap: 8px;
  margin-bottom: 14px; font-size: 13px; color: var(--text-muted);
}
.file-summary {
  background: var(--surface); border: 1px solid var(--border); border-radius: var(--radius);
  padding: 14px 16px; box-shadow: var(--shadow); margin-bottom: 16px;
  display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 14px;
}
.file-summary-metrics {
  display: flex; flex-wrap: wrap; align-items: center; gap: 16px;
  font-size: 13px; color: var(--text-muted);
}

.legend { display: flex; flex-wrap: wrap; gap: 14px; margin-bottom: 12px; font-size: 12px; color: var(--text-muted); }
.legend-item { display: inline-flex; align-items: center; gap: 6px; }
.swatch { width: 12px; height: 12px; border-radius: 3px; border: 1px solid var(--border-strong); }
.swatch.cov { background: var(--line-cov-gutter); border-color: var(--high); }
.swatch.miss { background: var(--line-miss-gutter); border-color: var(--low); }
.swatch.partial { background: var(--line-partial-gutter); border-color: var(--medium); }
.swatch.neutral { background: var(--surface); }

.warning-banner {
  background: var(--medium-bg); color: var(--medium-text);
  border: 1px solid var(--medium); border-radius: var(--radius);
  padding: 12px 16px; margin-bottom: 16px; font-size: 13px;
}

.code-shell {
  background: var(--surface); border: 1px solid var(--border);
  border-radius: var(--radius); box-shadow: var(--shadow); overflow-x: auto;
}
table.source {
  width: 100%; border-collapse: collapse; font-family: var(--font-mono);
  font-size: 12.5px; line-height: 1.55; tab-size: 4;
}
table.source td { padding: 0 10px; vertical-align: top; }
td.ln {
  width: 1%; min-width: 52px; text-align: right; color: var(--text-subtle);
  user-select: none; border-right: 1px solid var(--border);
}
td.ln a { color: inherit; }
td.hits {
  width: 1%; min-width: 48px; text-align: right; font-size: 11.5px; font-weight: 600;
  color: var(--text-subtle); user-select: none; border-right: 1px solid var(--border);
}
td.code { white-space: pre; padding-left: 14px; }

tr.line-covered td.hits { background: var(--line-cov-gutter); color: var(--high-text); }
tr.line-covered td.code { background: var(--line-cov-bg); }
tr.line-missed td.hits { background: var(--line-miss-gutter); color: var(--low-text); }
tr.line-missed td.code { background: var(--line-miss-bg); }
tr.line-partial td.hits { background: var(--line-partial-gutter); color: var(--medium-text); }
tr.line-partial td.code { background: var(--line-partial-bg); }

.footer {
  margin-top: 24px; font-size: 12px; color: var(--text-subtle);
  display: flex; flex-wrap: wrap; justify-content: space-between; gap: 8px;
}

@media (max-width: 720px) {
  details.pkg > summary { grid-template-columns: 1fr auto; }
  details.pkg > summary .progress, details.pkg > summary .col-num, .col-bar { display: none; }
}
`)
