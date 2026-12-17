// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package main

import (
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
