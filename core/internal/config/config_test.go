// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package config

import (
	"os"
	"path/filepath"
	"slices"
	"testing"
)

func TestLoadDefaultsFromPnixConfig(t *testing.T) {
	dir := t.TempDir()
	defaultCfg := filepath.Join(dir, ".pnix.config")
	content := `# default config
PNIX_SOURCE_PRIORITY=local cached template unused
PNIX_STATE_PRIORITY=legacy-token old-token installed enabled
`
	if err := os.WriteFile(defaultCfg, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}

	cfg, err := Load(LoadOptions{
		DefaultFile: defaultCfg,
		LookupEnv:   func(string) (string, bool) { return "", false },
	})
	if err != nil {
		t.Fatalf("Load() error = %v", err)
	}

	wantSrc := []string{"local", "cached", "template", "unused"}
	if !slices.Equal(cfg.SourcePriority, wantSrc) {
		t.Errorf("SourcePriority = %v, want %v", cfg.SourcePriority, wantSrc)
	}
	wantState := []string{"legacy-token", "old-token", "installed", "enabled"}
	if !slices.Equal(cfg.StatePriority, wantState) {
		t.Errorf("StatePriority = %v, want %v", cfg.StatePriority, wantState)
	}

	if got := cfg.TopSource([]string{"cached", "local"}); got != "local" {
		t.Errorf("TopSource([cached local]) = %q, want %q", got, "local")
	}
	if got := cfg.TopState([]string{"enabled", "installed"}); got != "installed" {
		t.Errorf("TopState([enabled installed]) = %q, want %q", got, "installed")
	}
}

func TestLoadOverrideFromConfigFile(t *testing.T) {
	dir := t.TempDir()
	defaultCfg := filepath.Join(dir, ".pnix.config")
	overrideCfg := filepath.Join(dir, "custom.config")

	if err := os.WriteFile(defaultCfg, []byte("PNIX_SOURCE_PRIORITY=local cached template unused\nPNIX_STATE_PRIORITY=legacy-token old-token installed enabled\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(overrideCfg, []byte("PNIX_SOURCE_PRIORITY=\"cached local\"\nPNIX_STATE_PRIORITY=\"enabled installed\"\n"), 0o644); err != nil {
		t.Fatal(err)
	}

	cfg, err := Load(LoadOptions{
		DefaultFile:  defaultCfg,
		OverrideFile: overrideCfg,
		LookupEnv:    func(string) (string, bool) { return "", false },
	})
	if err != nil {
		t.Fatalf("Load() error = %v", err)
	}

	if got := cfg.TopSource([]string{"local", "cached"}); got != "cached" {
		t.Errorf("TopSource with override = %q, want %q", got, "cached")
	}
	if got := cfg.TopState([]string{"installed", "enabled"}); got != "enabled" {
		t.Errorf("TopState with override = %q, want %q", got, "enabled")
	}
}

func TestDefaultStatePriorityIncludesNoMeta(t *testing.T) {
	cfg := Default()
	want := []string{"legacy-token", "old-token", "no-meta", "installed", "unregistered", "enabled"}
	if !slices.Equal(cfg.StatePriority, want) {
		t.Errorf("Default().StatePriority = %v, want %v", cfg.StatePriority, want)
	}

	cases := []struct {
		name   string
		states []string
		want   string
	}{
		{"case F no-meta beats installed", []string{"installed", "no-meta", "enabled"}, "no-meta"},
		{"case E legacy-token beats no-meta", []string{"no-meta", "installed", "legacy-token"}, "legacy-token"},
		{"case B old-token beats no-meta and installed", []string{"installed", "old-token"}, "old-token"},
		{"case A installed beats enabled", []string{"enabled", "installed"}, "installed"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := cfg.TopState(tc.states); got != tc.want {
				t.Errorf("TopState(%v) = %q, want %q", tc.states, got, tc.want)
			}
		})
	}
}

func TestLoadAcceptsCommaSeparatedPriority(t *testing.T) {
	cfg, err := Load(LoadOptions{
		LookupEnv: func(k string) (string, bool) {
			if k == "PNIX_STATE_PRIORITY" {
				return "legacy-token,old-token,no-meta,installed,enabled", true
			}
			return "", false
		},
	})
	if err != nil {
		t.Fatalf("Load() error = %v", err)
	}
	want := []string{"legacy-token", "old-token", "no-meta", "installed", "enabled"}
	if !slices.Equal(cfg.StatePriority, want) {
		t.Errorf("StatePriority = %v, want %v", cfg.StatePriority, want)
	}
}
