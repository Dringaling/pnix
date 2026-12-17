// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package format

import (
	"fmt"
	"io"
	"strings"
	"unicode"
)

// StripANSI removes ANSI CSI escape sequences from s.
func StripANSI(s string) string {
	var b strings.Builder
	b.Grow(len(s))
	for i := 0; i < len(s); i++ {
		if s[i] == '\x1b' && i+1 < len(s) && s[i+1] == '[' {
			i += 2
			for i < len(s) && !((s[i] >= 'A' && s[i] <= 'Z') || (s[i] >= 'a' && s[i] <= 'z')) {
				i++
			}
			continue
		}
		b.WriteByte(s[i])
	}
	return b.String()
}

// DisplayWidth computes terminal display columns for UTF-8 strings (ANSI-aware).
func DisplayWidth(s string) int {
	clean := StripANSI(s)
	w := 0
	for _, r := range clean {
		if unicode.Is(unicode.Mn, r) || unicode.Is(unicode.Me, r) || unicode.Is(unicode.Cf, r) {
			continue
		}
		if isWideRune(r) {
			w += 2
		} else {
			w += 1
		}
	}
	return w
}

func isWideRune(r rune) bool {
	return (r >= 0x1100 && r <= 0x115F) ||
		(r >= 0x2E80 && r <= 0xA4CF && r != 0x303F) ||
		(r >= 0xAC00 && r <= 0xD7A3) ||
		(r >= 0xF900 && r <= 0xFAFF) ||
		(r >= 0xFE10 && r <= 0xFE19) ||
		(r >= 0xFE30 && r <= 0xFE6F) ||
		(r >= 0xFF00 && r <= 0xFF60) ||
		(r >= 0xFFE0 && r <= 0xFFE6) ||
		(r >= 0x20000 && r <= 0x2FFFD)
}

// PadRight pads s with spaces on the right to reach target display width.
func PadRight(s string, width int) string {
	dw := DisplayWidth(s)
	if dw >= width {
		return s
	}
	return s + strings.Repeat(" ", width-dw)
}

// AlignTable formats headers and rows with UTF-8 display-width alignment.
func AlignTable(headers []string, rows [][]string, withSep bool) string {
	ncol := len(headers)
	widths := make([]int, ncol)
	for c, h := range headers {
		widths[c] = DisplayWidth(h)
	}
	for _, row := range rows {
		for c := 0; c < ncol && c < len(row); c++ {
			v := row[c]
			if v == "" {
				v = "-"
			}
			if dw := DisplayWidth(v); dw > widths[c] {
				widths[c] = dw
			}
		}
	}

	var b strings.Builder
	writeRow := func(cols []string) {
		for c := 0; c < ncol; c++ {
			v := "-"
			if c < len(cols) && cols[c] != "" {
				v = cols[c]
			}
			if c < ncol-1 {
				b.WriteString(PadRight(v, widths[c]))
				b.WriteString("  ")
			} else {
				b.WriteString(v)
			}
		}
		b.WriteByte('\n')
	}

	writeRow(headers)
	if withSep {
		seps := make([]string, ncol)
		for c, h := range headers {
			seps[c] = strings.Repeat("-", DisplayWidth(h))
		}
		writeRow(seps)
	}
	for _, row := range rows {
		writeRow(row)
	}
	return b.String()
}

// TableRow represents one table row with an optional hidden payload for fzf.
type TableRow struct {
	Payload string
	Cells   []string
}

// TableOptions configures anti-jitter fixed-width table rendering.
type TableOptions struct {
	Columns []string
	Headers []string // optional localized headers matching Columns
	Width   int
	Format  string // "table" | "fzf"
	Rows    []TableRow
}

func fixedColumnWidth(col string) int {
	switch strings.ToLower(strings.TrimSpace(col)) {
	case "scope":
		return 10
	case "source":
		return 10
	case "state", "status":
		return 14
	case "is_installed", "is_enabled":
		return 10
	case "sync-state", "sync_state":
		return 16
	case "name":
		return 24
	case "token":
		return 12
	case "version":
		return 12
	case "deps":
		return 10
	case "repo", "repo_id":
		return 12
	default:
		return 12
	}
}

// Truncate trims s to at most maxWidth display columns (ANSI-aware), appending "…" when truncated.
func Truncate(s string, maxWidth int) string {
	if maxWidth <= 0 {
		return ""
	}
	if DisplayWidth(s) <= maxWidth {
		return s
	}
	if maxWidth == 1 {
		return "…"
	}
	limit := maxWidth - 1
	var b strings.Builder
	w := 0
	hasANSI := false
	for i := 0; i < len(s); {
		if s[i] == '\x1b' && i+1 < len(s) && s[i+1] == '[' {
			hasANSI = true
			start := i
			i += 2
			for i < len(s) && !((s[i] >= 'A' && s[i] <= 'Z') || (s[i] >= 'a' && s[i] <= 'z')) {
				i++
			}
			if i < len(s) {
				i++
			}
			b.WriteString(s[start:i])
			continue
		}
		r, size := decodeRuneAt(s, i)
		rw := runeDisplayWidth(r)
		if w+rw > limit {
			break
		}
		b.WriteString(s[i : i+size])
		w += rw
		i += size
	}
	b.WriteString("…")
	if hasANSI {
		b.WriteString("\x1b[0m")
	}
	return b.String()
}

func decodeRuneAt(s string, idx int) (rune, int) {
	for _, r := range s[idx:] {
		return r, len(string(r))
	}
	return 0, 0
}

func runeDisplayWidth(r rune) int {
	if unicode.Is(unicode.Mn, r) || unicode.Is(unicode.Me, r) || unicode.Is(unicode.Cf, r) {
		return 0
	}
	if isWideRune(r) {
		return 2
	}
	return 1
}

// RenderTable writes an anti-jitter fixed-width table to w.
// Short columns use fixed widths; only the trailing column stretches to Width and truncates with "…".
func RenderTable(w io.Writer, opts TableOptions) error {
	if len(opts.Columns) == 0 {
		return nil
	}
	totalWidth := opts.Width
	if totalWidth <= 0 {
		totalWidth = 120
	}
	ncol := len(opts.Columns)
	headers := make([]string, ncol)
	for c, col := range opts.Columns {
		if c < len(opts.Headers) && strings.TrimSpace(opts.Headers[c]) != "" {
			headers[c] = opts.Headers[c]
		} else {
			headers[c] = strings.ToUpper(strings.TrimSpace(col))
		}
	}

	widths := make([]int, ncol)
	used := 0
	for c := 0; c < ncol-1; c++ {
		colKey := strings.ToLower(strings.TrimSpace(opts.Columns[c]))
		if opts.Format != "fzf" && (colKey == "conf_path" || colKey == "state" || colKey == "status") {
			w := DisplayWidth(headers[c])
			if minW := fixedColumnWidth(opts.Columns[c]); minW > w {
				w = minW
			}
			for _, row := range opts.Rows {
				if c < len(row.Cells) && row.Cells[c] != "" {
					if dw := DisplayWidth(row.Cells[c]); dw > w {
						w = dw
					}
				}
			}
			widths[c] = w
		} else {
			widths[c] = fixedColumnWidth(opts.Columns[c])
		}
		used += widths[c] + 2
	}
	lastWidth := totalWidth - used
	if lastWidth < 16 {
		lastWidth = 16
	}
	widths[ncol-1] = lastWidth

	renderCells := func(cells []string) string {
		var b strings.Builder
		for c := 0; c < ncol; c++ {
			v := "-"
			if c < len(cells) && cells[c] != "" {
				v = cells[c]
			}
			if c < ncol-1 {
				v = Truncate(v, widths[c])
				b.WriteString(PadRight(v, widths[c]))
				b.WriteString("  ")
			} else {
				b.WriteString(Truncate(v, widths[c]))
			}
		}
		return b.String()
	}

	headerLine := renderCells(headers)
	if opts.Format == "fzf" {
		if _, err := fmt.Fprintf(w, "\t%s\n", headerLine); err != nil {
			return fmt.Errorf("write fzf header: %w", err)
		}
	} else {
		if _, err := fmt.Fprintf(w, "%s\n", headerLine); err != nil {
			return fmt.Errorf("write table header: %w", err)
		}
	}

	for _, row := range opts.Rows {
		rendered := renderCells(row.Cells)
		if opts.Format == "fzf" {
			if _, err := fmt.Fprintf(w, "%s\t%s\n", row.Payload, rendered); err != nil {
				return fmt.Errorf("write fzf row: %w", err)
			}
		} else {
			if _, err := fmt.Fprintf(w, "%s\n", rendered); err != nil {
				return fmt.Errorf("write table row: %w", err)
			}
		}
	}
	return nil
}
