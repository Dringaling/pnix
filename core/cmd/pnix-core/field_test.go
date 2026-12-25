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

func setupFieldFixture(t *testing.T) (string, string) {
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
		"tmux\tTerminal multiplexer\t\t1.0.0\tterm,cli\tcached_profiles/void/tmux/tmux.conf\t\n"
	officialTSV := "name\trepo_id\tdesc\tnote\ttags\trepo_url\tlong_desc\n" +
		"zathura\tvoid\tPDF viewer\t\tpdf,viewer\t\t\n"
	commTSV := "name\trepo_id\tdesc\tnote\ttags\trepo_url\tlong_desc\n" +
		"bitwarden\td77void\tPassword manager\t\tpassword\thttps://fallback.invalid/d77\t\n" +
		"bitwarden\todyssey\tPassword manager\t\tpassword\thttps://fallback.invalid/odyssey\t\n" +
		"customapp\tunlisted\tUnlisted repo pkg\t\tgui\thttps://direct.example.org/unlisted\t\n"
	reposTSV := "repo_id\trepo_url\tcrc_profile\tarch\tnotes\n" +
		"d77void\thttps://repo.d77void.example/x86_64\t\tx86_64\t\n" +
		"odyssey\thttps://repo.odyssey.example/x86_64\t\tx86_64\t\n"

	for name, content := range map[string]string{
		"void-profiles.tsv":        profilesTSV,
		"void-official.tsv":        officialTSV,
		"void-community.tsv":       commTSV,
		"void-community-repos.tsv": reposTSV,
	} {
		if err := os.WriteFile(filepath.Join(catDir, name), []byte(content), 0o644); err != nil {
			t.Fatal(err)
		}
	}

	t.Setenv("PNIX_PROFILES_ROOT", profilesRoot)
	t.Setenv("PNIX_LOCAL_PROFILES_ROOT", localRoot)
	t.Setenv("PNIX_DISTRO", "void")
	return profilesRoot, localRoot
}

func TestCmdFieldSingleIDs(t *testing.T) {
	profilesRoot, _ := setupFieldFixture(t)

	cases := []struct {
		name  string
		id    string
		field string
		want  string
	}{
		{"community d77void repo_url", "community:bitwarden:d77void", "repo_url", "https://repo.d77void.example/x86_64"},
		{"community odyssey repo_url", "community:bitwarden:odyssey", "repo_url", "https://repo.odyssey.example/x86_64"},
		{"community repo_id", "community:bitwarden:d77void", "repo_id", "d77void"},
		{"community name", "community:bitwarden:d77void", "name", "bitwarden"},
		{"community fallback repo_url", "community:customapp:unlisted", "repo_url", "https://direct.example.org/unlisted"},
		{"profile desc", "profile:tmux", "desc", "Terminal multiplexer"},
		{"profile tags", "profile:tmux", "tags", "term,cli"},
		{"profile conf_path", "profile:tmux", "conf_path", filepath.Join(profilesRoot, "cached_profiles/void/tmux/tmux.conf")},
		{"official name", "void:zathura", "name", "zathura"},
		{"official desc", "void:zathura", "desc", "PDF viewer"},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			var out bytes.Buffer
			code, err := cmdFieldTo([]string{"--distro", "void", "--id", tc.id, tc.field}, strings.NewReader(""), &out)
			if err != nil || code != 0 {
				t.Fatalf("cmdFieldTo failed: code=%d err=%v", code, err)
			}
			got := strings.TrimRight(out.String(), "\n")
			if got != tc.want {
				t.Fatalf("got %q, want %q", got, tc.want)
			}
		})
	}
}

func TestCmdFieldMultiIDAndStdin(t *testing.T) {
	setupFieldFixture(t)

	var out bytes.Buffer
	code, err := cmdFieldTo([]string{
		"--distro", "void",
		"--id", "community:bitwarden:d77void",
		"--id", "community:bitwarden:odyssey",
		"repo_url",
	}, strings.NewReader(""), &out)
	if err != nil || code != 0 {
		t.Fatalf("multi --id failed: code=%d err=%v", code, err)
	}
	want := "https://repo.d77void.example/x86_64\nhttps://repo.odyssey.example/x86_64\n"
	if out.String() != want {
		t.Fatalf("got %q, want %q", out.String(), want)
	}

	out.Reset()
	stdin := strings.NewReader("void:zathura\nprofile:tmux\n")
	code, err = cmdFieldTo([]string{"--distro", "void", "desc"}, stdin, &out)
	if err != nil || code != 0 {
		t.Fatalf("stdin failed: code=%d err=%v", code, err)
	}
	want = "PDF viewer\nTerminal multiplexer\n"
	if out.String() != want {
		t.Fatalf("got %q, want %q", out.String(), want)
	}
}

func TestCmdFieldErrors(t *testing.T) {
	setupFieldFixture(t)

	var out bytes.Buffer
	code, err := cmdFieldTo([]string{"--distro", "void", "--id", "community:missing:norepo", "repo_url"}, strings.NewReader(""), &out)
	if err == nil || code != 1 {
		t.Fatalf("expected missing payload error code=1, got code=%d err=%v", code, err)
	}

	code, err = cmdFieldTo([]string{"--distro", "void", "--id", "void:zathura", "no_such_field"}, strings.NewReader(""), &out)
	if err == nil || code != 1 {
		t.Fatalf("expected invalid field error code=1, got code=%d err=%v", code, err)
	}

	code, err = cmdFieldTo([]string{"--distro", "void", "--id", "void:zathura"}, strings.NewReader(""), &out)
	if err == nil || code != 2 {
		t.Fatalf("expected usage error code=2, got code=%d err=%v", code, err)
	}
}

func TestCmdFieldHardeningAtomicNewlineAndEmpty(t *testing.T) {
	profilesRoot, _ := setupFieldFixture(t)

	// 1. Atomic stdout on partial batch failure: middle ID missing -> exit 1, stdout MUST be empty.
	var out bytes.Buffer
	code, err := cmdFieldTo([]string{
		"--distro", "void",
		"--id", "community:bitwarden:d77void",
		"--id", "community:missing:norepo",
		"--id", "community:bitwarden:odyssey",
		"repo_url",
	}, strings.NewReader(""), &out)
	if err == nil || code != 1 {
		t.Fatalf("expected error code=1, got code=%d err=%v", code, err)
	}
	if out.Len() != 0 {
		t.Fatalf("expected atomic empty stdout on partial failure, got %q", out.String())
	}
	if !strings.Contains(err.Error(), "community:missing:norepo") {
		t.Fatalf("expected error to name missing ID, got %v", err)
	}

	// 2. Newline sanitization: field containing \n / \r\n must output strictly 1 line per payload.
	localRoot := os.Getenv("PNIX_LOCAL_PROFILES_ROOT")
	mlDir := filepath.Join(localRoot, "cached_profiles", "void", "multiline")
	if err := os.MkdirAll(mlDir, 0o755); err != nil {
		t.Fatal(err)
	}
	mlConf := "NAME=\"multiline\"\nVERSION=\"1.0\"\nDESC=\"line one\r\nline two\nline three\"\nDEPS=\"\"\nTAGS=\"cli\"\n"
	if err := os.WriteFile(filepath.Join(mlDir, "multiline.conf"), []byte(mlConf), 0o644); err != nil {
		t.Fatal(err)
	}
	_ = profilesRoot
	out.Reset()
	code, err = cmdFieldTo([]string{"--distro", "void", "--id", "profile:multiline", "desc"}, strings.NewReader(""), &out)
	if err != nil || code != 0 {
		t.Fatalf("multiline desc failed: code=%d err=%v", code, err)
	}
	gotLines := strings.Split(strings.TrimSuffix(out.String(), "\n"), "\n")
	if len(gotLines) != 1 || gotLines[0] != "line one line two line three" {
		t.Fatalf("expected single sanitized line, got %q", out.String())
	}

	// 3. Empty field contrast: default preserves empty line; --skip-empty omits it.
	out.Reset()
	code, err = cmdFieldTo([]string{
		"--distro", "void",
		"--id", "void:zathura",
		"--id", "community:bitwarden:d77void",
		"repo_url",
	}, strings.NewReader(""), &out)
	if err != nil || code != 0 {
		t.Fatalf("default empty failed: code=%d err=%v", code, err)
	}
	wantDefault := "\nhttps://repo.d77void.example/x86_64\n"
	if out.String() != wantDefault {
		t.Fatalf("default empty output: got %q, want %q", out.String(), wantDefault)
	}

	out.Reset()
	code, err = cmdFieldTo([]string{
		"--distro", "void",
		"--skip-empty",
		"--id", "void:zathura",
		"--id", "community:bitwarden:d77void",
		"repo_url",
	}, strings.NewReader(""), &out)
	if err != nil || code != 0 {
		t.Fatalf("--skip-empty failed: code=%d err=%v", code, err)
	}
	wantSkipped := "https://repo.d77void.example/x86_64\n"
	if out.String() != wantSkipped {
		t.Fatalf("--skip-empty output: got %q, want %q", out.String(), wantSkipped)
	}
}
