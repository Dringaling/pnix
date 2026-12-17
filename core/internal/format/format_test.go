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

func TestRenderTableAntiJitterFixedWidths(t *testing.T) {
	var b1, b2 strings.Builder
	err := RenderTable(&b1, TableOptions{
		Columns: []string{"source", "name", "desc"},
		Width:   80,
		Format:  "table",
		Rows: []TableRow{
			{Cells: []string{"enabled", "git", "Short name desc"}},
		},
	})
	if err != nil {
		t.Fatalf("RenderTable(short) error: %v", err)
	}
	err = RenderTable(&b2, TableOptions{
		Columns: []string{"source", "name", "desc"},
		Width:   80,
		Format:  "table",
		Rows: []TableRow{
			{Cells: []string{"enabled", "fcitx5-lotus-vietnamese", "Longer name desc"}},
		},
	})
	if err != nil {
		t.Fatalf("RenderTable(long) error: %v", err)
	}

	lines1 := strings.Split(strings.TrimSuffix(b1.String(), "\n"), "\n")
	lines2 := strings.Split(strings.TrimSuffix(b2.String(), "\n"), "\n")
	if len(lines1) != 2 || len(lines2) != 2 {
		t.Fatalf("expected 2 lines each (header + 1 row), got %d and %d", len(lines1), len(lines2))
	}
	col1 := strings.Index(lines1[1], "Short name desc")
	col2 := strings.Index(lines2[1], "Longer name desc")
	if col1 <= 0 || col1 != col2 {
		t.Errorf("DESC column jittered: short=%d, long=%d\n---1---\n%s---2---\n%s", col1, col2, b1.String(), b2.String())
	}
}

func TestRenderTableTruncatesDescWithEllipsis(t *testing.T) {
	var b strings.Builder
	longDesc := "Bộ gõ tiếng Việt cực kỳ dài vượt quá chiều rộng tám mươi ký tự của terminal hiện tại"
	err := RenderTable(&b, TableOptions{
		Columns: []string{"source", "name", "desc"},
		Width:   60,
		Format:  "table",
		Rows: []TableRow{
			{Cells: []string{"enabled", "fcitx5-lotus", longDesc}},
		},
	})
	if err != nil {
		t.Fatalf("RenderTable error: %v", err)
	}
	lines := strings.Split(strings.TrimSuffix(b.String(), "\n"), "\n")
	if len(lines) != 2 {
		t.Fatalf("expected 2 lines, got %d", len(lines))
	}
	row := lines[1]
	if !strings.HasSuffix(row, "…") {
		t.Errorf("expected truncated row to end with ellipsis '…', got %q", row)
	}
	if dw := DisplayWidth(row); dw > 60 {
		t.Errorf("row display width %d exceeds width 60: %q", dw, row)
	}
}

func TestRenderTableFzfTabPayloadAndEmptyResult(t *testing.T) {
	var b strings.Builder
	err := RenderTable(&b, TableOptions{
		Columns: []string{"source", "name", "desc"},
		Width:   80,
		Format:  "fzf",
		Rows: []TableRow{
			{Payload: "profile:fcitx5-lotus", Cells: []string{"enabled", "fcitx5-lotus", "Bộ gõ tiếng Việt"}},
		},
	})
	if err != nil {
		t.Fatalf("RenderTable(fzf) error: %v", err)
	}
	lines := strings.Split(strings.TrimSuffix(b.String(), "\n"), "\n")
	if len(lines) != 2 {
		t.Fatalf("expected 2 lines, got %d", len(lines))
	}
	if !strings.HasPrefix(lines[0], "\t") {
		t.Errorf("fzf header must start with TAB, got %q", lines[0])
	}
	if strings.Count(lines[1], "\t") != 1 {
		t.Errorf("fzf row must contain exactly 1 TAB separating payload and row, got %q", lines[1])
	}
	parts := strings.SplitN(lines[1], "\t", 2)
	if parts[0] != "profile:fcitx5-lotus" {
		t.Errorf("fzf payload = %q, want %q", parts[0], "profile:fcitx5-lotus")
	}

	// Empty result still prints header line.
	var empty strings.Builder
	if err := RenderTable(&empty, TableOptions{
		Columns: []string{"source", "name", "desc"},
		Width:   80,
		Format:  "fzf",
		Rows:    nil,
	}); err != nil {
		t.Fatalf("RenderTable(empty) error: %v", err)
	}
	emptyLines := strings.Split(strings.TrimSuffix(empty.String(), "\n"), "\n")
	if len(emptyLines) != 1 || !strings.HasPrefix(emptyLines[0], "\t") {
		t.Errorf("empty fzf output should print 1 header line starting with TAB, got %q", empty.String())
	}
}

func TestRenderTableConfPathAutoWidthNonTTY(t *testing.T) {
	longPath := "/home/void/.config/pnix/local/cached_profiles/void/very-long-profile-name-directory/very-long-profile-name.conf"
	if len(longPath) <= 80 {
		t.Fatalf("test path must be > 80 chars, got %d", len(longPath))
	}
	var b strings.Builder
	err := RenderTable(&b, TableOptions{
		Columns: []string{"name", "source", "state", "token", "snapshot", "conf_path", "desc"},
		Width:   120,
		Format:  "table",
		Rows: []TableRow{
			{Cells: []string{"tmux", "local", "installed", "a1b2c3d4e5", "valid", longPath, "Terminal multiplexer"}},
		},
	})
	if err != nil {
		t.Fatalf("RenderTable(plain_long) error: %v", err)
	}
	lines := strings.Split(strings.TrimSuffix(b.String(), "\n"), "\n")
	if len(lines) != 2 {
		t.Fatalf("expected 2 lines, got %d:\n%s", len(lines), b.String())
	}
	if !strings.Contains(lines[1], longPath) {
		t.Errorf("conf_path was truncated in non-TTY table:\n%s", lines[1])
	}
	idxPath := strings.Index(lines[1], longPath)
	idxDesc := strings.Index(lines[1], "Terminal")
	if idxPath < 0 || idxDesc < 0 || idxPath >= idxDesc {
		t.Errorf("expected conf_path before desc in row: %q", lines[1])
	}
}
