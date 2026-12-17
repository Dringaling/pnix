// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package format

import (
	"bytes"
	"strings"
	"testing"
)

func TestRenderTableVIHeadersNotTruncated(t *testing.T) {
	var buf bytes.Buffer
	err := RenderTable(&buf, TableOptions{
		Columns: []string{"scope", "source", "state", "is_installed", "name", "desc"},
		Headers: []string{"PHẠM VI", "NGUỒN", "TRẠNG THÁI", "ĐÃ CÀI", "TÊN", "MÔ TẢ"},
		Width:   110,
		Format:  "table",
		Rows: []TableRow{
			{
				Payload: "profile:demo",
				Cells:   []string{"profile", "local", "installed", "yes", "demo", "Mô tả rất dài cần được cắt gọn bằng dấu ba chấm ở cuối dòng hiển thị"},
			},
		},
	})
	if err != nil {
		t.Fatalf("RenderTable() error = %v", err)
	}
	lines := strings.Split(strings.TrimRight(buf.String(), "\n"), "\n")
	if len(lines) != 2 {
		t.Fatalf("expected 2 lines, got %d", len(lines))
	}
	header := lines[0]
	for _, want := range []string{"PHẠM VI", "NGUỒN", "TRẠNG THÁI", "ĐÃ CÀI", "TÊN", "MÔ TẢ"} {
		if !strings.Contains(header, want) {
			t.Errorf("header %q truncated or missing %q", header, want)
		}
	}
	if !strings.HasSuffix(lines[1], "…") {
		t.Errorf("expected trailing desc to truncate with ellipsis, got %q", lines[1])
	}
}
