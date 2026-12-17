// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package views

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestViewsInheritanceAndLocalOverride(t *testing.T) {
	dir := t.TempDir()
	defaultPath := filepath.Join(dir, "views.tsv")
	localPath := filepath.Join(dir, "local_views.tsv")

	defaultContent := "fzf_list\tall\tscope,source,state,name,desc\nfzf_list\tpnix-list\tsource,state,name,version,desc\n"
	if err := os.WriteFile(defaultPath, []byte(defaultContent), 0o644); err != nil {
		t.Fatal(err)
	}
	localContent := "fzf_list\tpnix-list\tstate,name,desc\n"
	if err := os.WriteFile(localPath, []byte(localContent), 0o644); err != nil {
		t.Fatal(err)
	}

	cfg, err := Load(defaultPath, localPath)
	if err != nil {
		t.Fatalf("Load() error = %v", err)
	}

	// Specific frontend overridden by local file.
	gotList, err := cfg.Resolve("fzf_list", "pnix-list")
	if err != nil {
		t.Fatalf("Resolve(pnix-list) error = %v", err)
	}
	if strings.Join(gotList, ",") != "state,name,desc" {
		t.Errorf("pnix-list fields = %v, want [state name desc]", gotList)
	}

	// Unknown frontend falls back to (mode, all).
	gotFallback, err := cfg.Resolve("fzf_list", "pnix-search")
	if err != nil {
		t.Fatalf("Resolve(pnix-search) error = %v", err)
	}
	if strings.Join(gotFallback, ",") != "scope,source,state,name,desc" {
		t.Errorf("fallback fields = %v, want [scope source state name desc]", gotFallback)
	}
}

func TestViewsFailFastUnknownField(t *testing.T) {
	dir := t.TempDir()
	badPath := filepath.Join(dir, "views.tsv")
	badContent := "# comment\nfzf_list\tall\tscope,bogus_col,name\n"
	if err := os.WriteFile(badPath, []byte(badContent), 0o644); err != nil {
		t.Fatal(err)
	}

	_, err := Load(badPath, "")
	if err == nil {
		t.Fatal("expected error for unknown field, got nil")
	}
	msg := err.Error()
	if !strings.Contains(msg, badPath) || !strings.Contains(msg, "2") || !strings.Contains(msg, "bogus_col") {
		t.Errorf("error %q must include file path, line number, and unknown field name", msg)
	}
}
