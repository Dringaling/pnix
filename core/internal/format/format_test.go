// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package format

import (
	"strings"
	"testing"
)

func TestDisplayWidthUTF8AndANSI(t *testing.T) {
	if w := DisplayWidth("Tiếng Việt"); w != 10 {
		t.Errorf("DisplayWidth(\"Tiếng Việt\") = %d, want 10", w)
	}
	ansi := "\x1b[32mTiếng Việt\x1b[0m"
	if w := DisplayWidth(ansi); w != 10 {
		t.Errorf("DisplayWidth(ANSI) = %d, want 10", w)
	}
}

func TestAlignTableVietnamese(t *testing.T) {
	headers := []string{"NAME", "DESC"}
	rows := [][]string{
		{"fcitx5", "Bộ gõ tiếng Việt"},
		{"git", "Version control"},
	}
	out := AlignTable(headers, rows, true)
	lines := strings.Split(strings.TrimSuffix(out, "\n"), "\n")
	if len(lines) != 4 {
		t.Fatalf("expected 4 lines (header + sep + 2 rows), got %d:\n%s", len(lines), out)
	}
	// Both data rows should have their second column starting at the exact same display column.
	col1 := strings.Index(lines[2], "Bộ gõ")
	col2 := strings.Index(lines[3], "Version")
	if col1 != col2 {
		t.Errorf("columns not aligned: col1=%d col2=%d\n%s", col1, col2, out)
	}
}
