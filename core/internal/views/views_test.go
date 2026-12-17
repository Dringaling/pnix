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

func TestViewsSpaceSeparatedAndFrontendNormalization(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "views.tsv")
	content := "fzf_list\tall\tname source state token snapshot desc\n" +
		"fzf_list\tlist\tname source state token snapshot desc\n" +
		"fzf_list\tsearch\tname scope source state repo_id desc\n"
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}

	cfg, err := Load(path, "")
	if err != nil {
		t.Fatalf("Load() error = %v", err)
	}
	got, err := cfg.Resolve("fzf_list", "pnix-search")
	if err != nil {
		t.Fatalf("Resolve(pnix-search) error = %v", err)
	}
	if strings.Join(got, " ") != "name scope source state repo_id desc" {
		t.Errorf("got %v, want [name scope source state repo_id desc]", got)
	}
}

func TestRepoViewsTSVSpecCompliance(t *testing.T) {
	repoViews := filepath.Join("..", "..", "..", "views.tsv")
	cfg, err := Load(repoViews, "")
	if err != nil {
		t.Fatalf("Load(%s) error = %v", repoViews, err)
	}
	for _, mode := range []string{"fzf_list", "plain"} {
		for _, fe := range []string{"all", "list", "search", "flow", "install", "remove", "edit", "recover", "recommend", "contribute", "profile-sync"} {
			cols, err := cfg.Resolve(mode, fe)
			if err != nil {
				t.Fatalf("Resolve(%s, %s) error = %v", mode, fe, err)
			}
			for _, col := range cols {
				if col == "version" {
					t.Errorf("(%s, %s) must not include version column: %v", mode, fe, cols)
				}
			}
		}
	}
	prev, err := cfg.Resolve("fzf_preview", "all")
	if err != nil {
		t.Fatalf("Resolve(fzf_preview, all) error = %v", err)
	}
	prevJoined := " " + strings.Join(prev, " ") + " "
	for _, req := range []string{"sources", "states", "conf_details", "hooks_details", "sync-state"} {
		if !strings.Contains(prevJoined, " "+req+" ") {
			t.Errorf("fzf_preview all missing %q: %v", req, prev)
		}
	}

	plainLong, err := cfg.Resolve("plain_long", "all")
	if err != nil {
		t.Fatalf("Resolve(plain_long, all) error = %v", err)
	}
	if got, want := strings.Join(plainLong, " "), "name source state token snapshot conf_path desc"; got != want {
		t.Errorf("Resolve(plain_long, all) = %q, want %q", got, want)
	}

	for _, mode := range []string{"fzf_list", "plain"} {
		sel, err := cfg.Resolve(mode, "select")
		if err != nil {
			t.Fatalf("Resolve(%s, select) error = %v", mode, err)
		}
		if got, want := strings.Join(sel, " "), "name scope source state repo_id desc"; got != want {
			t.Errorf("Resolve(%s, select) = %q, want %q", mode, got, want)
		}
	}
}
