// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package format

import (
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
