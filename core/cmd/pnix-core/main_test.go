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
	catDir := filepath.Join(profilesRoot, "catalog", "void")
	if err := os.MkdirAll(catDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(localRoot, "profiles", "void"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(localRoot, "cached_profiles", "void"), 0o755); err != nil {
		t.Fatal(err)
	}

	profilesTSV := "name\tdesc\tguide\tversion\ttags\tconf_relpath\tlong_desc\n" +
		"tmux\tTerminal multiplexer\t\t1.0.0\tterminal\tcached_profiles/void/tmux/tmux.conf\t\n"
	officialTSV := "name\trepo_id\tdesc\tnote\ttags\trepo_url\tlong_desc\n" +
		"zathura\tvoid\tPDF viewer\t\tpdf\t\t\n"
	commTSV := "name\trepo_id\tdesc\tnote\ttags\trepo_url\tlong_desc\n" +
		"librewolf\tlibrewolf\tPrivacy browser\t\tbrowser\thttps://example.org/lw\t\n"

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
	if err := os.WriteFile(instFile, []byte("name\tstate\ttoken\towner_uid\ntmux\tinstalled\tabc1234567\t1000\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	snapDir := filepath.Join(stateRoot, "void", "installed", "tmux")
	if err := os.MkdirAll(snapDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(snapDir, "meta"), []byte("TOKEN=abc1234567\nSNAPSHOT_HASH=deadbeef\n"), 0o644); err != nil {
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
	mapContent := "phrase\texpand\nvan ban\tdocument,office\ntrinh duyet\tbrowser\n"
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
	mapContent := "phrase\texpand\nvan ban\tdocument\n"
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

func setupSixCaseFixture(t *testing.T) (string, string, string) {
	t.Helper()
	profilesRoot := t.TempDir()
	localRoot := t.TempDir()
	stateRoot := t.TempDir()

	// Create local profile "fcitx5-lotus" (enabled) and cached profile "tmux" (not enabled).
	localFcitx := filepath.Join(localRoot, "cached_profiles", "void", "fcitx5-lotus")
	if err := os.MkdirAll(localFcitx, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(localFcitx, "fcitx5-lotus.conf"), []byte("NAME=\"fcitx5-lotus\"\nDESC=\"Vietnamese IME\"\nDEPS=\"fcitx5\"\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(localRoot, "profiles", "void"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(localFcitx, filepath.Join(localRoot, "profiles", "void", "fcitx5-lotus")); err != nil {
		t.Fatal(err)
	}

	cachedTmux := filepath.Join(profilesRoot, "cached_profiles", "void", "tmux")
	if err := os.MkdirAll(cachedTmux, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(cachedTmux, "tmux.conf"), []byte("NAME=\"tmux\"\nDESC=\"Terminal multiplexer\"\n"), 0o644); err != nil {
		t.Fatal(err)
	}

	// Snapshots in PNIX_STATE_DIR:
	// - fcitx5-lotus has valid snapshot for token a1b2c3d4e5 (matches Case A, NOT Case B 9988776655, and MUST NOT leak to Case D!)
	// - orphan-app has valid snapshot for token a1b2c3d4e5
	// - legacy-tool has valid snapshot for token 1122334455
	for _, snap := range []struct {
		name string
		tok  string
	}{
		{"fcitx5-lotus", "a1b2c3d4e5"},
		{"orphan-app", "a1b2c3d4e5"},
		{"legacy-tool", "1122334455"},
	} {
		dir := filepath.Join(stateRoot, "void", "installed", snap.name)
		if err := os.MkdirAll(dir, 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(dir, "meta"), []byte("TOKEN="+snap.tok+"\nSNAPSHOT_HASH=cafebabe\n"), 0o644); err != nil {
			t.Fatal(err)
		}
	}

	instFile := filepath.Join(t.TempDir(), "inst.tsv")
	instContent := strings.Join([]string{
		"name\tstate\ttoken\towner_uid",
		"fcitx5-lotus\tinstalled\ta1b2c3d4e5\t1000",            // Case A (with .conf)
		"orphan-app\tinstalled\ta1b2c3d4e5\t-",                 // Case F (no .conf -> orphan)
		"fcitx5-lotus\told-token\t9988776655\t1000",            // Case B (with .conf -> separate row, inherits source/desc)
		"legacy-tool\tlegacy-token\t1122334455\t-",             // Case E (no .conf -> orphan separate row)
		"dev-tools\tother-user:bob(1001)\tdeadbeef01\t1001",    // Case C (other user)
		"fcitx5-lotus\tother-user:bob(1001)\ta1b2c3d4e5\t1001", // Case D (other user, SAME name & SAME token as Case A!)
	}, "\n") + "\n"
	if err := os.WriteFile(instFile, []byte(instContent), 0o644); err != nil {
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
	return instFile, profilesRoot, localRoot
}

func TestCmdQuerySixCaseInstalledMatrix(t *testing.T) {
	instFile, _, _ := setupSixCaseFixture(t)

	var buf bytes.Buffer
	err := cmdQueryTo([]string{
		"--distro", "void",
		"--scope", "profile",
		"--source", "all",
		"--state", "all",
		"--columns", "name,source,state,token,snapshot,is_installed,desc",
		"--format", "fzf",
		"--width", "200",
		"--installed-file", instFile,
	}, &buf)
	if err != nil {
		t.Fatalf("cmdQueryTo() error = %v", err)
	}

	rowsByPayload := make(map[string]string)
	for _, line := range strings.Split(strings.TrimSuffix(buf.String(), "\n"), "\n")[1:] {
		parts := strings.SplitN(line, "\t", 2)
		if len(parts) != 2 {
			t.Fatalf("malformed fzf line: %q", line)
		}
		rowsByPayload[parts[0]] = parts[1]
	}

	wantRows := []struct {
		payload string
		checks  []string
	}{
		{
			payload: "profile:fcitx5-lotus:a1b2c3d4e5",
			checks:  []string{"local", "installed", "a1b2c3d4e5", "valid", "yes", "Vietnamese IME"},
		},
		{
			payload: "profile:orphan-app:a1b2c3d4e5",
			checks:  []string{"orphan", "no-meta", "a1b2c3d4e5", "valid", "yes"},
		},
		{
			payload: "profile:fcitx5-lotus:9988776655",
			checks:  []string{"local", "old-token", "9988776655", "missing", "yes", "Vietnamese IME"},
		},
		{
			payload: "profile:legacy-tool:1122334455",
			checks:  []string{"orphan", "legacy-token", "1122334455", "valid", "yes"},
		},
		{
			payload: "other:dev-tools:deadbeef01:1001",
			checks:  []string{"other-user:", "deadbeef01", "no"},
		},
		{
			payload: "other:fcitx5-lotus:a1b2c3d4e5:1001",
			checks:  []string{"other-user:", "a1b2c3d4e5", "no"},
		},
		{
			payload: "profile:tmux",
			checks:  []string{"cached", "Terminal multiplexer"},
		},
	}

	for _, tc := range wantRows {
		row, ok := rowsByPayload[tc.payload]
		if !ok {
			t.Errorf("missing payload %q; got payloads: %v", tc.payload, rowsByPayload)
			continue
		}
		for _, want := range tc.checks {
			if !strings.Contains(row, want) {
				t.Errorf("payload %q row %q missing %q", tc.payload, row, want)
			}
		}
	}

	// Case D MUST NOT leak local source, snapshot "valid", or .conf description.
	caseDRow := rowsByPayload["other:fcitx5-lotus:a1b2c3d4e5:1001"]
	for _, forbid := range []string{"local", "valid", "Vietnamese IME"} {
		if strings.Contains(caseDRow, forbid) {
			t.Errorf("Case D row %q must not contain %q", caseDRow, forbid)
		}
	}

	// Non-TTY plain table must display full other-user:bob(1001) without truncation.
	var plainBuf bytes.Buffer
	if err := cmdQueryTo([]string{
		"--distro", "void",
		"--scope", "profile",
		"--source", "all",
		"--state", "all",
		"--frontend", "list",
		"--mode", "plain",
		"--format", "table",
		"--width", "160",
		"--installed-file", instFile,
	}, &plainBuf); err != nil {
		t.Fatalf("cmdQueryTo(plain) error = %v", err)
	}
	if !strings.Contains(plainBuf.String(), "other-user:bob(1001)") {
		t.Errorf("plain table truncated other-user state:\n%s", plainBuf.String())
	}
}

func TestCmdQuerySixCaseFilters(t *testing.T) {
	instFile, _, _ := setupSixCaseFixture(t)

	cases := []struct {
		name      string
		args      []string
		wantIDs   []string
		forbidIDs []string
	}{
		{
			name: "state installed includes A/F and B/E, excludes C/D and uninstalled",
			args: []string{"--distro", "void", "--scope", "profile", "--source", "all", "--state", "installed", "--format", "fzf", "--installed-file", instFile},
			wantIDs: []string{
				"profile:fcitx5-lotus:a1b2c3d4e5",
				"profile:orphan-app:a1b2c3d4e5",
				"profile:fcitx5-lotus:9988776655",
				"profile:legacy-tool:1122334455",
			},
			forbidIDs: []string{
				"other:dev-tools:deadbeef01:1001",
				"other:fcitx5-lotus:a1b2c3d4e5:1001",
				"profile:tmux",
			},
		},
		{
			name: "source available excludes orphan, B/E, and C/D",
			args: []string{"--distro", "void", "--scope", "profile", "--source", "available", "--state", "all", "--format", "fzf", "--installed-file", instFile},
			wantIDs: []string{
				"profile:fcitx5-lotus:a1b2c3d4e5",
				"profile:tmux",
			},
			forbidIDs: []string{
				"profile:orphan-app:a1b2c3d4e5",
				"profile:fcitx5-lotus:9988776655",
				"profile:legacy-tool:1122334455",
				"other:dev-tools:deadbeef01:1001",
				"other:fcitx5-lotus:a1b2c3d4e5:1001",
			},
		},
		{
			name: "state enabled excludes orphan, B/E, C/D, and non-enabled",
			args: []string{"--distro", "void", "--scope", "profile", "--source", "available", "--state", "enabled", "--format", "fzf", "--installed-file", instFile},
			wantIDs: []string{
				"profile:fcitx5-lotus:a1b2c3d4e5",
			},
			forbidIDs: []string{
				"profile:tmux",
				"profile:orphan-app:a1b2c3d4e5",
				"profile:fcitx5-lotus:9988776655",
				"other:fcitx5-lotus:a1b2c3d4e5:1001",
			},
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			var buf bytes.Buffer
			if err := cmdQueryTo(tc.args, &buf); err != nil {
				t.Fatalf("cmdQueryTo(%v) error = %v", tc.args, err)
			}
			got := make(map[string]bool)
			for _, line := range strings.Split(strings.TrimSuffix(buf.String(), "\n"), "\n")[1:] {
				if idx := strings.IndexByte(line, '\t'); idx > 0 {
					got[line[:idx]] = true
				}
			}
			for _, id := range tc.wantIDs {
				if !got[id] {
					t.Errorf("missing expected payload %q; got %v", id, got)
				}
			}
			for _, id := range tc.forbidIDs {
				if got[id] {
					t.Errorf("unexpected forbidden payload %q; got %v", id, got)
				}
			}
		})
	}
}

func TestCmdPreviewThreePayloadForms(t *testing.T) {
	instFile, _, _ := setupSixCaseFixture(t)

	cases := []struct {
		name      string
		id        string
		wantSub   []string
		forbidSub []string
	}{
		{
			name:    "uninstalled profile:<name>",
			id:      "profile:tmux",
			wantSub: []string{"tmux", "Terminal multiplexer"},
		},
		{
			name:    "installed Case A profile:<name>:<token>",
			id:      "profile:fcitx5-lotus:a1b2c3d4e5",
			wantSub: []string{"fcitx5-lotus", "a1b2c3d4e5", "valid", "fcitx5"},
		},
		{
			name:    "old-token Case B profile:<name>:<token> uses token-specific snapshot",
			id:      "profile:fcitx5-lotus:9988776655",
			wantSub: []string{"fcitx5-lotus", "9988776655", "missing", "old-token", "Vietnamese IME"},
		},
		{
			name:    "orphan Case F profile:<name>:<token> exits 0 without conf",
			id:      "profile:orphan-app:a1b2c3d4e5",
			wantSub: []string{"orphan-app", "orphan", "a1b2c3d4e5", "valid"},
		},
		{
			name:      "other-user Case D other:<name>:<token>:<uid> is read-only and never leaks conf or snapshot",
			id:        "other:fcitx5-lotus:a1b2c3d4e5:1001",
			wantSub:   []string{"fcitx5-lotus", "other-user:bob(1001)", "a1b2c3d4e5"},
			forbidSub: []string{"Vietnamese IME", "valid", "fcitx5-lotus.conf"},
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			var buf bytes.Buffer
			err := cmdPreviewTo([]string{
				"--distro", "void",
				"--id", tc.id,
				"--installed-file", instFile,
			}, &buf)
			if err != nil {
				t.Fatalf("cmdPreviewTo(%q) error = %v", tc.id, err)
			}
			out := buf.String()
			for _, w := range tc.wantSub {
				if !strings.Contains(out, w) {
					t.Errorf("preview(%q) output missing %q:\n%s", tc.id, w, out)
				}
			}
			for _, f := range tc.forbidSub {
				if strings.Contains(out, f) {
					t.Errorf("preview(%q) output must not contain %q:\n%s", tc.id, f, out)
				}
			}
		})
	}
}

func TestLegacySubcommandsRejected(t *testing.T) {
	for _, legacy := range []string{"list", "search", "pick"} {
		code, err := dispatch(legacy, nil)
		if code != 2 || err == nil {
			t.Errorf("dispatch(%q) = (code=%d, err=%v), want (2, unknown subcommand error)", legacy, code, err)
		}
	}
}

func TestCmdQueryExplainOutputsTermGroups(t *testing.T) {
	_, profilesRoot, _ := setupQueryFixture(t)
	mapTSV := "phrase\texpand\n" +
		"go tieng viet\t#input,ime,fcitx5,ibus + #vi,vietnamese\n"
	if err := os.WriteFile(filepath.Join(profilesRoot, "catalog", "keyword-map.tsv"), []byte(mapTSV), 0o644); err != nil {
		t.Fatal(err)
	}
	pnixRoot, err := filepath.Abs(filepath.Join("..", "..", ".."))
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv("PNIX_ROOT", pnixRoot)
	t.Setenv("PNIX_LANG", "en")
	t.Setenv("PNIX_KEYWORD_MAP_FILE", "")

	var buf bytes.Buffer
	if err := cmdQueryTo([]string{"--distro", "void", "--query", "Gõ tiếng Việt fc5", "--explain"}, &buf); err != nil {
		t.Fatalf("cmdQueryTo(--explain) error = %v", err)
	}
	out := buf.String()
	for _, want := range []string{
		"normalized: go tieng viet fc5",
		"groups: [expanded: #input,ime,fcitx5,ibus] + [expanded: #vi,vietnamese] + [raw: fc5]",
	} {
		if !strings.Contains(out, want) {
			t.Errorf("explain output missing %q:\n%s", want, out)
		}
	}

	// --no-map disables expansion.
	buf.Reset()
	if err := cmdQueryTo([]string{"--distro", "void", "--query", "gõ #vi", "--explain", "--no-map"}, &buf); err != nil {
		t.Fatalf("cmdQueryTo(--explain --no-map) error = %v", err)
	}
	noMapOut := buf.String()
	if !strings.Contains(noMapOut, "groups: [raw: go] + [raw: #vi]") {
		t.Errorf("explain --no-map output unexpected:\n%s", noMapOut)
	}
}

func TestCmdPreviewByIDDescOverlay(t *testing.T) {
	_, profilesRoot, _ := setupQueryFixture(t)
	langDir := filepath.Join(profilesRoot, "catalog", "void", "lang", "vi")
	if err := os.MkdirAll(langDir, 0o755); err != nil {
		t.Fatal(err)
	}
	ovTSV := "scope\trepo_id\tname\tdesc_overlay\tnote_overlay\n" +
		"void\t\tzathura\tTrình đọc PDF nhẹ\t\n"
	if err := os.WriteFile(filepath.Join(langDir, "void-overlay.tsv"), []byte(ovTSV), 0o644); err != nil {
		t.Fatal(err)
	}
	pnixRoot, err := filepath.Abs(filepath.Join("..", "..", ".."))
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv("PNIX_ROOT", pnixRoot)
	t.Setenv("PNIX_LANG", "vi")

	var viBuf bytes.Buffer
	if err := cmdPreviewTo([]string{"--distro", "void", "--id", "void:zathura"}, &viBuf); err != nil {
		t.Fatalf("cmdPreviewTo(vi) error = %v", err)
	}
	viOut := viBuf.String()
	idxOv := strings.Index(viOut, "MÔ TẢ (VI): Trình đọc PDF nhẹ")
	idxDesc := strings.Index(viOut, "MÔ TẢ: PDF viewer")
	if idxOv < 0 || idxDesc < 0 || idxOv >= idxDesc {
		t.Errorf("expected desc_overlay before desc in VI preview:\n%s", viOut)
	}

	// PNIX_LANG=en: missing overlay file -> no error, desc_overlay hidden, desc shown.
	t.Setenv("PNIX_LANG", "en")
	var enBuf bytes.Buffer
	if err := cmdPreviewTo([]string{"--distro", "void", "--id", "void:zathura"}, &enBuf); err != nil {
		t.Fatalf("cmdPreviewTo(en) error = %v", err)
	}
	enOut := enBuf.String()
	if strings.Contains(enOut, "LOCALIZED DESC") {
		t.Errorf("empty desc_overlay should be hidden in EN preview:\n%s", enOut)
	}
	if !strings.Contains(enOut, "DESC: PDF viewer") {
		t.Errorf("DESC missing from EN preview:\n%s", enOut)
	}
}

func TestCmdQueryExplainScore(t *testing.T) {
	_, _, _ = setupQueryFixture(t)
	pnixRoot, err := filepath.Abs(filepath.Join("..", "..", ".."))
	if err != nil {
		t.Fatal(err)
	}
	t.Setenv("PNIX_ROOT", pnixRoot)
	t.Setenv("PNIX_LANG", "en")

	var buf bytes.Buffer
	if err := cmdQueryTo([]string{"--distro", "void", "--query", "zathura", "--explain-score"}, &buf); err != nil {
		t.Fatalf("cmdQueryTo(--explain-score) error = %v", err)
	}
	out := buf.String()
	for _, want := range []string{"void:zathura", "total=", "base=", "name="} {
		if !strings.Contains(out, want) {
			t.Errorf("--explain-score output missing %q:\n%s", want, out)
		}
	}
}

func TestNoMetaStateAcrossSixCasesAndPreview(t *testing.T) {
	instFile, _, _ := setupSixCaseFixture(t)

	// Query all installed rows with states & state columns.
	var buf bytes.Buffer
	err := cmdQueryTo([]string{
		"--distro", "void",
		"--scope", "profile",
		"--source", "all",
		"--state", "installed",
		"--columns", "name,state,is_installed,states",
		"--format", "fzf",
		"--width", "200",
		"--installed-file", instFile,
	}, &buf)
	if err != nil {
		t.Fatalf("cmdQueryTo(--state installed) error = %v", err)
	}

	rowsByPayload := make(map[string]string)
	for _, line := range strings.Split(strings.TrimSuffix(buf.String(), "\n"), "\n")[1:] {
		parts := strings.SplitN(line, "\t", 2)
		if len(parts) != 2 {
			t.Fatalf("malformed fzf line: %q", line)
		}
		rowsByPayload[parts[0]] = parts[1]
	}

	// --state installed must include A, F, B, E (never drop Case F).
	queryCases := []struct {
		name      string
		payload   string
		wantSub   []string
		forbidSub []string
	}{
		{
			name:      "Case A has installed only (no no-meta)",
			payload:   "profile:fcitx5-lotus:a1b2c3d4e5",
			wantSub:   []string{"installed", "yes"},
			forbidSub: []string{"no-meta"},
		},
		{
			name:    "Case F shows state=no-meta and states contains no-meta,installed",
			payload: "profile:orphan-app:a1b2c3d4e5",
			wantSub: []string{"no-meta", "no-meta,installed", "yes"},
		},
		{
			name:    "Case E shows state=legacy-token and states contains legacy-token,no-meta,installed",
			payload: "profile:legacy-tool:1122334455",
			wantSub: []string{"legacy-token", "legacy-token,no-meta,installed", "yes"},
		},
		{
			name:      "Case B shows state=old-token and states contains old-token,installed without no-meta",
			payload:   "profile:fcitx5-lotus:9988776655",
			wantSub:   []string{"old-token", "old-token,installed", "yes"},
			forbidSub: []string{"no-meta"},
		},
	}

	for _, tc := range queryCases {
		t.Run(tc.name, func(t *testing.T) {
			row, ok := rowsByPayload[tc.payload]
			if !ok {
				t.Fatalf("missing payload %q; got %v", tc.payload, rowsByPayload)
			}
			for _, w := range tc.wantSub {
				if !strings.Contains(row, w) {
					t.Errorf("row %q missing %q", row, w)
				}
			}
			for _, f := range tc.forbidSub {
				if strings.Contains(row, f) {
					t.Errorf("row %q must not contain %q", row, f)
				}
			}
		})
	}

	// Verify preview --id for Case F, Case E, Case B, Case A, Case D.
	previewCases := []struct {
		name      string
		id        string
		wantSub   []string
		forbidSub []string
	}{
		{
			name:    "preview Case F shows STATES: no-meta, installed",
			id:      "profile:orphan-app:a1b2c3d4e5",
			wantSub: []string{"no-meta, installed"},
		},
		{
			name:    "preview Case E shows STATES: legacy-token, no-meta, installed",
			id:      "profile:legacy-tool:1122334455",
			wantSub: []string{"legacy-token, no-meta, installed"},
		},
		{
			name:      "preview Case B shows STATES: old-token, installed without no-meta",
			id:        "profile:fcitx5-lotus:9988776655",
			wantSub:   []string{"old-token, installed"},
			forbidSub: []string{"no-meta"},
		},
		{
			name:      "preview Case A has no no-meta",
			id:        "profile:fcitx5-lotus:a1b2c3d4e5",
			wantSub:   []string{"installed, enabled"},
			forbidSub: []string{"no-meta"},
		},
		{
			name:      "preview Case D other-user has no no-meta or installed",
			id:        "other:fcitx5-lotus:a1b2c3d4e5:1001",
			wantSub:   []string{"other-user:bob(1001)"},
			forbidSub: []string{"no-meta", "installed"},
		},
	}

	for _, tc := range previewCases {
		t.Run(tc.name, func(t *testing.T) {
			var pbuf bytes.Buffer
			if err := cmdPreviewTo([]string{
				"--distro", "void",
				"--id", tc.id,
				"--installed-file", instFile,
			}, &pbuf); err != nil {
				t.Fatalf("cmdPreviewTo(%q) error = %v", tc.id, err)
			}
			out := pbuf.String()
			for _, w := range tc.wantSub {
				if !strings.Contains(out, w) {
					t.Errorf("preview(%q) missing %q:\n%s", tc.id, w, out)
				}
			}
			for _, f := range tc.forbidSub {
				if strings.Contains(out, f) {
					t.Errorf("preview(%q) must not contain %q:\n%s", tc.id, f, out)
				}
			}
		})
	}
}

func TestCmdQueryExactMetadataSearchAndExplainScore(t *testing.T) {
	instFile, _, _ := setupSixCaseFixture(t)

	for _, q := range []string{"no-meta", "NO-META"} {
		t.Run("query "+q+" matches Case F and Case E only", func(t *testing.T) {
			var buf bytes.Buffer
			if err := cmdQueryTo([]string{
				"--distro", "void",
				"--scope", "profile",
				"--source", "all",
				"--state", "all",
				"--format", "fzf",
				"--installed-file", instFile,
				"--query", q,
			}, &buf); err != nil {
				t.Fatalf("cmdQueryTo(%q) error = %v", q, err)
			}
			out := buf.String()
			for _, want := range []string{"profile:orphan-app:a1b2c3d4e5", "profile:legacy-tool:1122334455"} {
				if !strings.Contains(out, want) {
					t.Errorf("query %q missing %q:\n%s", q, want, out)
				}
			}
			for _, forbid := range []string{"profile:fcitx5-lotus:a1b2c3d4e5", "profile:tmux"} {
				if strings.Contains(out, forbid) {
					t.Errorf("query %q must not match %q:\n%s", q, forbid, out)
				}
			}
		})
	}

	// Partial / substring terms "meta" or "no" must NOT match no-meta metadata.
	for _, q := range []string{"meta", "no"} {
		t.Run("partial query "+q+" must not match no-meta", func(t *testing.T) {
			var buf bytes.Buffer
			if err := cmdQueryTo([]string{
				"--distro", "void",
				"--scope", "profile",
				"--source", "all",
				"--state", "installed",
				"--format", "fzf",
				"--installed-file", instFile,
				"--query", q,
			}, &buf); err != nil {
				t.Fatalf("cmdQueryTo(%q) error = %v", q, err)
			}
			out := buf.String()
			if strings.Contains(out, "orphan-app") || strings.Contains(out, "legacy-tool") {
				t.Errorf("partial query %q must not match no-meta entries:\n%s", q, out)
			}
		})
	}

	// --explain-score shows meta=<weight> when matching metadata.
	var scoreBuf bytes.Buffer
	if err := cmdQueryTo([]string{
		"--distro", "void",
		"--scope", "profile",
		"--source", "all",
		"--state", "installed",
		"--installed-file", instFile,
		"--query", "no-meta",
		"--explain-score",
	}, &scoreBuf); err != nil {
		t.Fatalf("cmdQueryTo(--explain-score) error = %v", err)
	}
	if !strings.Contains(scoreBuf.String(), "meta=") {
		t.Errorf("--explain-score output missing meta= breakdown:\n%s", scoreBuf.String())
	}
}
