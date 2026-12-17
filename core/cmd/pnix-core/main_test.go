// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package main

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func setupQueryFixture(t *testing.T) (string, string, string) {
	t.Helper()
	root := t.TempDir()
	profilesRoot := filepath.Join(root, "profiles-root")
	localRoot := filepath.Join(root, "local-root")
	catDir := filepath.Join(profilesRoot, "catalog")
	if err := os.MkdirAll(catDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(localRoot, "profiles", "void"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(localRoot, "cached_profiles", "void"), 0o755); err != nil {
		t.Fatal(err)
	}

	profilesTSV := "name\tversion\tdesc\tlong_desc\ttags\tdeps_count\tconf_relpath\n" +
		"tmux\t1.0.0\tTerminal multiplexer\t-\tterminal\t2\tcached_profiles/void/tmux/tmux.conf\n"
	officialTSV := "# keywords\tpackage\tdesc\ttags\tprofiles\tnote\n" +
		"pdf\tzathura\tPDF viewer\tpdf\t-\t-\n"
	commTSV := "pkg\trepo_id\trepo_url\tdesc\tlong_desc\ttags\n" +
		"librewolf\tlibrewolf\thttps://example.org/lw\tPrivacy browser\t-\tbrowser\n"

	if err := os.WriteFile(filepath.Join(catDir, "void-profiles.tsv"), []byte(profilesTSV), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(catDir, "void-official.tsv"), []byte(officialTSV), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(catDir, "void-community.tsv"), []byte(commTSV), 0o644); err != nil {
		t.Fatal(err)
	}

	t.Setenv("PNIX_PROFILES_ROOT", profilesRoot)
	t.Setenv("PNIX_LOCAL_PROFILES_ROOT", localRoot)
	t.Setenv("PNIX_DISTRO", "void")
	return root, profilesRoot, localRoot
}

func TestCmdQueryFlagValidation(t *testing.T) {
	setupQueryFixture(t)

	cases := []struct {
		name    string
		args    []string
		wantErr string
	}{
		{
			name:    "invalid scope",
			args:    []string{"--distro", "void", "--scope", "invalid", "--format", "tsv"},
			wantErr: "invalid --scope",
		},
		{
			name:    "legacy scope catalog rejected",
			args:    []string{"--distro", "void", "--scope", "catalog", "--format", "tsv"},
			wantErr: "invalid --scope",
		},
		{
			name:    "invalid source",
			args:    []string{"--distro", "void", "--source", "installed", "--format", "tsv"},
			wantErr: "invalid --source",
		},
		{
			name:    "invalid state",
			args:    []string{"--distro", "void", "--state", "bogus", "--format", "tsv"},
			wantErr: "invalid --state",
		},
		{
			name:    "state installed without backend data fails fast",
			args:    []string{"--distro", "void", "--scope", "profile", "--state", "installed", "--format", "tsv"},
			wantErr: "--state installed",
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			err := cmdQuery(tc.args)
			if err == nil {
				t.Fatalf("expected error containing %q, got nil", tc.wantErr)
			}
			if !strings.Contains(err.Error(), tc.wantErr) {
				t.Fatalf("error = %q, want substring %q", err.Error(), tc.wantErr)
			}
		})
	}
}

func TestCmdQueryValidFlagsAndStateInstalledWithCandidates(t *testing.T) {
	root, _, _ := setupQueryFixture(t)
	candFile := filepath.Join(root, "installed.txt")
	if err := os.WriteFile(candFile, []byte("tmux\n"), 0o644); err != nil {
		t.Fatal(err)
	}

	validCases := [][]string{
		{"--distro", "void", "--scope", "profile", "--source", "available", "--state", "all", "--format", "tsv"},
		{"--distro", "void", "--scope", "void", "--format", "tsv"},
		{"--distro", "void", "--scope", "community", "--format", "tsv"},
		{"--distro", "void", "--scope", "all", "--format", "tsv"},
		{"--distro", "void", "--scope", "profile", "--state", "installed", "--candidates-file", candFile, "--format", "tsv"},
	}

	for _, args := range validCases {
		if err := cmdQuery(args); err != nil {
			t.Errorf("cmdQuery(%v) unexpected error: %v", args, err)
		}
	}
}

func TestLoadCoreConfigReadsXDGConfigByDefault(t *testing.T) {
	xdg := t.TempDir()
	cfgDir := filepath.Join(xdg, "pnix")
	if err := os.MkdirAll(cfgDir, 0o755); err != nil {
		t.Fatal(err)
	}
	cfgContent := "PNIX_LANG=vi\nPNIX_SOURCE_PRIORITY=\"cached local\"\nPNIX_STATE_PRIORITY=\"enabled installed\"\n"
	if err := os.WriteFile(filepath.Join(cfgDir, "config"), []byte(cfgContent), 0o644); err != nil {
		t.Fatal(err)
	}

	t.Setenv("XDG_CONFIG_HOME", xdg)
	t.Setenv("PNIX_CONFIG_FILE", "")
	t.Setenv("PNIX_LANG", "")
	t.Setenv("PNIX_SOURCE_PRIORITY", "")
	t.Setenv("PNIX_STATE_PRIORITY", "")

	pnixRoot, err := filepath.Abs(filepath.Join("..", "..", ".."))
	if err != nil {
		t.Fatal(err)
	}
	cfg, err := loadCoreConfig(pnixRoot)
	if err != nil {
		t.Fatalf("loadCoreConfig() error = %v", err)
	}
	if cfg.Lang != "vi" {
		t.Errorf("Lang = %q, want vi", cfg.Lang)
	}
	if got := cfg.TopSource([]string{"local", "cached"}); got != "cached" {
		t.Errorf("TopSource([local cached]) = %q, want cached", got)
	}
	if got := cfg.TopState([]string{"installed", "enabled"}); got != "enabled" {
		t.Errorf("TopState([installed enabled]) = %q, want enabled", got)
	}
}

func TestCmdQuerySourceNeverEnabledAndViHeadersFromXDGConfig(t *testing.T) {
	_, profilesRoot, localRoot := setupQueryFixture(t)

	// Create upstream tmux conf and enable it via symlink in local/profiles/void/.
	tmuxDir := filepath.Join(profilesRoot, "cached_profiles", "void", "tmux")
	if err := os.MkdirAll(tmuxDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(tmuxDir, "tmux.conf"), []byte("NAME=\"tmux\"\nDESC=\"Terminal multiplexer\"\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(tmuxDir, filepath.Join(localRoot, "profiles", "void", "tmux")); err != nil {
		t.Fatal(err)
	}

	xdg := t.TempDir()
	if err := os.MkdirAll(filepath.Join(xdg, "pnix"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(xdg, "pnix", "config"), []byte("PNIX_LANG=vi\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	pnixRoot, err := filepath.Abs(filepath.Join("..", "..", ".."))
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv("PNIX_ROOT", pnixRoot)
	t.Setenv("XDG_CONFIG_HOME", xdg)
	t.Setenv("PNIX_CONFIG_FILE", "")
	t.Setenv("PNIX_LANG", "")

	var buf bytes.Buffer
	err = cmdQueryTo([]string{
		"--distro", "void",
		"--scope", "profile",
		"--source", "available",
		"--state", "all",
		"--frontend", "list",
		"--mode", "plain",
		"--format", "table",
		"--width", "120",
	}, &buf)
	if err != nil {
		t.Fatalf("cmdQueryTo() error = %v", err)
	}
	out := buf.String()
	lines := strings.Split(strings.TrimSpace(out), "\n")
	if len(lines) < 2 {
		t.Fatalf("expected header + row, got:\n%s", out)
	}
	header := lines[0]
	for _, want := range []string{"TÊN", "NGUỒN", "TRẠNG THÁI"} {
		if !strings.Contains(header, want) {
			t.Errorf("header %q missing %q", header, want)
		}
	}
	if strings.Contains(header, "VERSION") || strings.Contains(header, "PHIÊN BẢN") {
		t.Errorf("header %q must not contain VERSION/PHIÊN BẢN", header)
	}

	row := lines[1]
	fields := strings.Fields(row)
	if len(fields) < 3 {
		t.Fatalf("unexpected row format: %q", row)
	}
	if fields[0] != "tmux" {
		t.Errorf("col0 (name) = %q, want tmux", fields[0])
	}
	if fields[1] != "cached" {
		t.Errorf("col1 (source) = %q, want cached (never enabled!)", fields[1])
	}
	if fields[2] != "enabled" {
		t.Errorf("col2 (state) = %q, want enabled", fields[2])
	}
}

func TestCmdQueryToPopulatesTokenAndSnapshotFromInstalledFile(t *testing.T) {
	profilesRoot := t.TempDir()
	localRoot := t.TempDir()
	stateRoot := t.TempDir()
	tmuxDir := filepath.Join(profilesRoot, "cached_profiles", "void", "tmux")
	if err := os.MkdirAll(tmuxDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(tmuxDir, "tmux.conf"), []byte("NAME=\"tmux\"\nVERSION=\"1.0_1\"\nDESC=\"Tmux\"\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	instFile := filepath.Join(t.TempDir(), "inst.tsv")
	if err := os.WriteFile(instFile, []byte("tmux\tinstalled\tabc1234567\tvalid\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	pnixRoot, err := filepath.Abs(filepath.Join("..", "..", ".."))
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv("PNIX_ROOT", pnixRoot)
	t.Setenv("PNIX_PROFILES_ROOT", profilesRoot)
	t.Setenv("PNIX_LOCAL_PROFILES_ROOT", localRoot)
	t.Setenv("PNIX_STATE_DIR", stateRoot)
	t.Setenv("PNIX_LANG", "en")

	var buf bytes.Buffer
	err = cmdQueryTo([]string{
		"--distro", "void",
		"--scope", "profile",
		"--source", "available",
		"--state", "all",
		"--frontend", "list",
		"--mode", "plain",
		"--format", "table",
		"--width", "120",
		"--installed-file", instFile,
	}, &buf)
	if err != nil {
		t.Fatalf("cmdQueryTo() error = %v", err)
	}
	lines := strings.Split(strings.TrimSpace(buf.String()), "\n")
	if len(lines) < 2 {
		t.Fatalf("expected header + row, got:\n%s", buf.String())
	}
	fields := strings.Fields(lines[1])
	// Columns for plain all: name source state token snapshot desc
	if len(fields) < 5 {
		t.Fatalf("unexpected row: %q", lines[1])
	}
	if fields[2] != "installed" || fields[3] != "abc1234567" || fields[4] != "valid" {
		t.Errorf("got state=%q token=%q snapshot=%q; want installed abc1234567 valid", fields[2], fields[3], fields[4])
	}
}

func TestCmdQueryExpandTerms(t *testing.T) {
	_, profilesRoot, _ := setupQueryFixture(t)
	mapPath := filepath.Join(profilesRoot, "catalog", "keyword-map.tsv")
	mapContent := "# lang\tterm\ten\tnote\nvi\tvan ban\tdocument,office\t-\nvi\ttrinh duyet\tbrowser\t-\n"
	if err := os.WriteFile(mapPath, []byte(mapContent), 0o644); err != nil {
		t.Fatal(err)
	}
	pnixRoot, err := filepath.Abs(filepath.Join("..", "..", ".."))
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv("PNIX_ROOT", pnixRoot)
	t.Setenv("PNIX_KEYWORD_MAP_FILE", "")

	cases := []struct {
		name string
		args []string
		want string
	}{
		{
			name: "diacritic query expands to deduplicated english terms",
			args: []string{"--distro", "void", "--query", "văn bản", "--expand-terms"},
			want: "document\noffice\n",
		},
		{
			name: "unmatched query prints nothing",
			args: []string{"--distro", "void", "--query", "khongtontai", "--expand-terms"},
			want: "",
		},
		{
			name: "no-map suppresses expansion",
			args: []string{"--distro", "void", "--query", "văn bản", "--no-map", "--expand-terms"},
			want: "",
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			var buf bytes.Buffer
			if err := cmdQueryTo(tc.args, &buf); err != nil {
				t.Fatalf("cmdQueryTo(%v) error = %v", tc.args, err)
			}
			if got := buf.String(); got != tc.want {
				t.Errorf("got %q, want %q", got, tc.want)
			}
		})
	}
}

func TestCmdQueryExplain(t *testing.T) {
	_, profilesRoot, _ := setupQueryFixture(t)
	mapPath := filepath.Join(profilesRoot, "catalog", "keyword-map.tsv")
	mapContent := "vi\tvan ban\tdocument\t-\n"
	if err := os.WriteFile(mapPath, []byte(mapContent), 0o644); err != nil {
		t.Fatal(err)
	}
	pnixRoot, err := filepath.Abs(filepath.Join("..", "..", ".."))
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv("PNIX_ROOT", pnixRoot)
	t.Setenv("PNIX_KEYWORD_MAP_FILE", "")

	t.Run("english matched", func(t *testing.T) {
		t.Setenv("PNIX_LANG", "en")
		var buf bytes.Buffer
		if err := cmdQueryTo([]string{"--distro", "void", "--query", "văn bản", "--explain"}, &buf); err != nil {
			t.Fatalf("cmdQueryTo(--explain) error = %v", err)
		}
		out := buf.String()
		for _, want := range []string{"query: văn bản", "normalized: van ban", "english: document"} {
			if !strings.Contains(out, want) {
				t.Errorf("output %q missing %q", out, want)
			}
		}
	})

	t.Run("vietnamese localized", func(t *testing.T) {
		t.Setenv("PNIX_LANG", "vi")
		var buf bytes.Buffer
		if err := cmdQueryTo([]string{"--distro", "void", "--query", "văn bản", "--explain"}, &buf); err != nil {
			t.Fatalf("cmdQueryTo(--explain vi) error = %v", err)
		}
		out := buf.String()
		for _, want := range []string{"query: văn bản", "chuẩn hoá: van ban", "tiếng Anh: document"} {
			if !strings.Contains(out, want) {
				t.Errorf("output %q missing %q", out, want)
			}
		}
	})

	t.Run("unmatched shows dash", func(t *testing.T) {
		t.Setenv("PNIX_LANG", "en")
		var buf bytes.Buffer
		if err := cmdQueryTo([]string{"--distro", "void", "--query", "khongtontai", "--explain"}, &buf); err != nil {
			t.Fatalf("cmdQueryTo(--explain unmatched) error = %v", err)
		}
		if !strings.Contains(buf.String(), "english: -") {
			t.Errorf("output %q missing %q", buf.String(), "english: -")
		}
	})
}
