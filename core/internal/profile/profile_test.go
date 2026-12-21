// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package profile

import (
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

func TestParseConfSafeAndMultiline(t *testing.T) {
	dir := t.TempDir()
	marker := filepath.Join(dir, "pwned")
	conf := filepath.Join(dir, "demo.conf")
	content := `# Comment line
NAME="demo"
VERSION="1.2.3"
DESC="Demo profile with tiếng Việt"
LONG_DESC="Line one
Line two"
TAGS="vietnamese, office"
REPOS="https://example.org/repo"
PRE_DEP_PROFILES="base-tools"
HOOKS="false"
WARNING="Be careful
$(touch ` + marker + `)"
DEPS="
  # first dep
  git
  curl # inline comment
  ripgrep
"
`
	if err := os.WriteFile(conf, []byte(content), 0o644); err != nil {
		t.Fatalf("write conf: %v", err)
	}

	p, err := ParseConf(conf)
	if err != nil {
		t.Fatalf("ParseConf failed: %v", err)
	}
	if _, err := os.Stat(marker); err == nil {
		t.Fatalf("shell command was executed during ParseConf!")
	}
	if p.Name != "demo" {
		t.Errorf("Name = %q, want demo", p.Name)
	}
	if p.Version != "1.2.3" {
		t.Errorf("Version = %q, want 1.2.3", p.Version)
	}
	if p.Desc != "Demo profile with tiếng Việt" {
		t.Errorf("Desc = %q", p.Desc)
	}
	if p.LongDesc != "Line one\nLine two" {
		t.Errorf("LongDesc = %q", p.LongDesc)
	}
	if p.Tags != "vietnamese, office" {
		t.Errorf("Tags = %q", p.Tags)
	}
	if p.Repos != "https://example.org/repo" {
		t.Errorf("Repos = %q", p.Repos)
	}
	if p.PreDepProfiles != "base-tools" {
		t.Errorf("PreDepProfiles = %q", p.PreDepProfiles)
	}
	if p.Hooks != "false" {
		t.Errorf("Hooks = %q", p.Hooks)
	}
	if len(p.Deps) != 3 || p.Deps[0] != "git" || p.Deps[1] != "curl" || p.Deps[2] != "ripgrep" {
		t.Errorf("Deps = %v, want [git curl ripgrep]", p.Deps)
	}
	if p.Warning == "" {
		t.Errorf("Warning should not be empty")
	}
}

func TestLocalOverlayShadowing(t *testing.T) {
	root := t.TempDir()
	upstream := filepath.Join(root, "upstream")
	local := filepath.Join(root, "local")

	mustWrite := func(path, data string) {
		t.Helper()
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(data), 0o644); err != nil {
			t.Fatal(err)
		}
	}

	mustWrite(filepath.Join(upstream, "cached_profiles", "void", "alpha", "alpha.conf"),
		"NAME=\"alpha\"\nDESC=\"Upstream Alpha\"\n")
	mustWrite(filepath.Join(upstream, "cached_profiles", "void", "beta", "beta.conf"),
		"NAME=\"beta\"\nDESC=\"Upstream Beta\"\n")
	mustWrite(filepath.Join(local, "cached_profiles", "void", "alpha", "alpha.conf"),
		"NAME=\"alpha\"\nDESC=\"Local Alpha\"\n")

	enabledDir := filepath.Join(local, "profiles", "void")
	if err := os.MkdirAll(enabledDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(
		filepath.Join(local, "cached_profiles", "void", "alpha"),
		filepath.Join(enabledDir, "alpha"),
	); err != nil {
		t.Fatal(err)
	}

	entries, err := Discover(DiscoverOptions{
		Distro:       "void",
		ProfilesRoot: upstream,
		LocalRoot:    local,
		SourceFilter: "available",
		IncludeAll:   false,
	})
	if err != nil {
		t.Fatalf("Discover failed: %v", err)
	}
	if len(entries) != 2 {
		t.Fatalf("got %d entries, want 2: %+v", len(entries), entries)
	}

	byName := map[string]Entry{}
	for _, e := range entries {
		byName[e.Name] = e
	}
	if byName["alpha"].Source != "local" || !byName["alpha"].IsEnabled || byName["alpha"].Profile.Desc != "Local Alpha" {
		t.Errorf("alpha = %+v, want Source=local IsEnabled=true + Local Alpha", byName["alpha"])
	}
	if !slices.Equal(byName["alpha"].Sources, []string{"local", "cached"}) {
		t.Errorf("alpha.Sources = %v, want [local cached]", byName["alpha"].Sources)
	}
	if byName["beta"].Source != "cached" || byName["beta"].IsEnabled || byName["beta"].Profile.Desc != "Upstream Beta" {
		t.Errorf("beta = %+v, want Source=cached IsEnabled=false + Upstream Beta", byName["beta"])
	}
	if !slices.Equal(byName["beta"].Sources, []string{"cached"}) {
		t.Errorf("beta.Sources = %v, want [cached]", byName["beta"].Sources)
	}
}

func TestDiscoverNeverEmitsEnabledInSources(t *testing.T) {
	root := t.TempDir()
	upstream := filepath.Join(root, "upstream")
	local := filepath.Join(root, "local")

	mustWrite := func(path, data string) {
		t.Helper()
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(data), 0o644); err != nil {
			t.Fatal(err)
		}
	}

	mustWrite(filepath.Join(upstream, "cached_profiles", "void", "cached-enabled", "cached-enabled.conf"),
		"NAME=\"cached-enabled\"\nDESC=\"Upstream Cached\"\n")
	mustWrite(filepath.Join(local, "cached_profiles", "void", "multi-src", "multi-src.conf"),
		"NAME=\"multi-src\"\nDESC=\"Local Multi\"\n")
	mustWrite(filepath.Join(upstream, "cached_profiles", "void", "multi-src", "multi-src.conf"),
		"NAME=\"multi-src\"\nDESC=\"Upstream Multi\"\n")
	mustWrite(filepath.Join(local, "unused", "void", "multi-src", "multi-src.conf"),
		"NAME=\"multi-src\"\nDESC=\"Unused Multi\"\n")

	enabledDir := filepath.Join(local, "profiles", "void")
	if err := os.MkdirAll(enabledDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(
		filepath.Join(upstream, "cached_profiles", "void", "cached-enabled"),
		filepath.Join(enabledDir, "cached-enabled"),
	); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(
		filepath.Join(local, "cached_profiles", "void", "multi-src"),
		filepath.Join(enabledDir, "multi-src"),
	); err != nil {
		t.Fatal(err)
	}

	entries, err := Discover(DiscoverOptions{
		Distro:       "void",
		ProfilesRoot: upstream,
		LocalRoot:    local,
		SourceFilter: "available",
	})
	if err != nil {
		t.Fatalf("Discover failed: %v", err)
	}
	byName := map[string]Entry{}
	for _, e := range entries {
		byName[e.Name] = e
		if e.Source == "enabled" || slices.Contains(e.Sources, "enabled") {
			t.Fatalf("entry %q must never contain 'enabled' in Source/Sources: %+v", e.Name, e)
		}
	}
	ce := byName["cached-enabled"]
	if !ce.IsEnabled || ce.Source != "cached" || !slices.Equal(ce.Sources, []string{"cached"}) {
		t.Errorf("cached-enabled = %+v, want IsEnabled=true Source=cached Sources=[cached]", ce)
	}
	ms := byName["multi-src"]
	if !ms.IsEnabled || ms.Source != "local" || !slices.Equal(ms.Sources, []string{"local", "cached", "unused"}) {
		t.Errorf("multi-src = %+v, want IsEnabled=true Source=local Sources=[local cached unused]", ms)
	}
}

func TestDiscoverFromProfilesTSVAndLocalOverlay(t *testing.T) {
	root := t.TempDir()
	upstream := filepath.Join(root, "upstream")
	local := filepath.Join(root, "local")

	catDir := filepath.Join(upstream, "catalog", "void")
	if err := os.MkdirAll(catDir, 0o755); err != nil {
		t.Fatal(err)
	}
	tsv := "name\tdesc\tguide\tversion\ttags\tconf_relpath\tlong_desc\n" +
		"alpha\tTSV Alpha\t\t1.0.0\tcli\tcached_profiles/void/alpha/alpha.conf\t\n" +
		"beta\tTSV Beta\tRun beta --help\t2.0.0\tdev,tools\tcached_profiles/void/beta/beta.conf\tBeta long description\n"
	if err := os.WriteFile(filepath.Join(catDir, "void-profiles.tsv"), []byte(tsv), 0o644); err != nil {
		t.Fatal(err)
	}

	// Local overlay shadows alpha; no upstream cached_profiles dir exists on disk!
	localAlpha := filepath.Join(local, "cached_profiles", "void", "alpha")
	if err := os.MkdirAll(localAlpha, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(localAlpha, "alpha.conf"), []byte("NAME=alpha\nDESC=\"Local Override\"\n"), 0o644); err != nil {
		t.Fatal(err)
	}

	entries, err := Discover(DiscoverOptions{
		Distro:       "void",
		ProfilesRoot: upstream,
		LocalRoot:    local,
		SourceFilter: "available",
	})
	if err != nil {
		t.Fatalf("Discover failed: %v", err)
	}
	byName := map[string]Entry{}
	for _, e := range entries {
		byName[e.Name] = e
	}
	if len(entries) != 2 {
		t.Fatalf("got %d entries, want 2: %+v", len(entries), entries)
	}
	if byName["alpha"].Source != "local" || byName["alpha"].Profile.Desc != "Local Override" {
		t.Errorf("alpha = %+v, want local + Local Override", byName["alpha"])
	}
	if byName["beta"].Source != "cached" || byName["beta"].Profile.Desc != "TSV Beta" || byName["beta"].Profile.LongDesc != "Beta long description" {
		t.Errorf("beta = %+v, want cached + TSV Beta + LongDesc", byName["beta"])
	}
}

func TestDiscoverProfilesTSVBadHeaderFailFast(t *testing.T) {
	root := t.TempDir()
	catDir := filepath.Join(root, "catalog", "void")
	if err := os.MkdirAll(catDir, 0o755); err != nil {
		t.Fatal(err)
	}
	oldTSV := "name\tversion\tdesc\tlong_desc\ttags\tdeps_count\tconf_relpath\n" +
		"alpha\t1.0.0\tOld\t-\tcli\t3\tcached_profiles/void/alpha/alpha.conf\n"
	if err := os.WriteFile(filepath.Join(catDir, "void-profiles.tsv"), []byte(oldTSV), 0o644); err != nil {
		t.Fatal(err)
	}
	_, err := Discover(DiscoverOptions{
		Distro:       "void",
		ProfilesRoot: root,
		SourceFilter: "available",
	})
	if err == nil || !strings.Contains(err.Error(), "pnix-update") {
		t.Fatalf("expected fail-fast error with pnix-update, got: %v", err)
	}
}

// mergedTagsFixture builds a TSV-backed upstream plus an optional local overlay
// conf for profile "ngosen" and returns the discovered entry.
func mergedTagsFixture(t *testing.T, tsvTags, localTags string, withLocalTags bool) Entry {
	t.Helper()
	root := t.TempDir()
	upstream := filepath.Join(root, "upstream")
	local := filepath.Join(root, "local")
	catDir := filepath.Join(upstream, "catalog", "void")
	if err := os.MkdirAll(catDir, 0o755); err != nil {
		t.Fatal(err)
	}
	tsv := "name\tdesc\tguide\tversion\ttags\tconf_relpath\tlong_desc\n" +
		"ngosen\tUpstream\t\t1.0\t" + tsvTags + "\tcached_profiles/void/ngosen/ngosen.conf\t\n"
	if err := os.WriteFile(filepath.Join(catDir, "void-profiles.tsv"), []byte(tsv), 0o644); err != nil {
		t.Fatal(err)
	}
	dir := filepath.Join(local, "cached_profiles", "void", "ngosen")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	conf := "NAME=ngosen\nDESC=\"Local\"\n"
	if withLocalTags {
		conf += "TAGS=\"" + localTags + "\"\n"
	}
	if err := os.WriteFile(filepath.Join(dir, "ngosen.conf"), []byte(conf), 0o644); err != nil {
		t.Fatal(err)
	}
	entries, err := Discover(DiscoverOptions{
		Distro:       "void",
		ProfilesRoot: upstream,
		LocalRoot:    local,
		SourceFilter: "available",
	})
	if err != nil {
		t.Fatalf("Discover failed: %v", err)
	}
	if len(entries) != 1 {
		t.Fatalf("got %d entries, want 1: %+v", len(entries), entries)
	}
	if entries[0].Source != "local" || entries[0].Profile.Desc != "Local" {
		t.Fatalf("entry = %+v, want local source to keep winning other fields", entries[0])
	}
	return entries[0]
}

func splitTagsForTest(raw string) []string {
	return strings.FieldsFunc(raw, func(r rune) bool { return r == ',' || r == ' ' || r == '\t' })
}

func TestDiscoverUnionsLocalAndUpstreamTags(t *testing.T) {
	e := mergedTagsFixture(t, "pnix,input,vi,vietnamese,fcitx5,ime,desktop", "pnix", true)
	want := []string{"pnix", "input", "vi", "vietnamese", "fcitx5", "ime", "desktop"}
	if got := splitTagsForTest(e.Profile.Tags); !slices.Equal(got, want) {
		t.Errorf("tags = %v, want %v (local first, upstream appended, no duplicates)", got, want)
	}
}

func TestDiscoverTagsDedupeFoldCaseInsensitive(t *testing.T) {
	e := mergedTagsFixture(t, "pnix,Input,VI", "PNIX input Dev", true)
	want := []string{"PNIX", "input", "Dev", "VI"}
	if got := splitTagsForTest(e.Profile.Tags); !slices.Equal(got, want) {
		t.Errorf("tags = %v, want %v (first casing kept, folded duplicates dropped)", got, want)
	}
}

func TestDiscoverTagsUnionEmptySides(t *testing.T) {
	cases := []struct {
		name      string
		tsv       string
		local     string
		withLocal bool
		want      []string
	}{
		{"local empty value", "input,vi", "", true, []string{"input", "vi"}},
		{"local TAGS missing", "input,vi", "", false, []string{"input", "vi"}},
		{"upstream empty", "", "pnix dev", true, []string{"pnix", "dev"}},
		{"both empty", "", "", true, nil},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			e := mergedTagsFixture(t, tc.tsv, tc.local, tc.withLocal)
			got := splitTagsForTest(e.Profile.Tags)
			if len(got) != len(tc.want) || (len(got) > 0 && !slices.Equal(got, tc.want)) {
				t.Errorf("tags = %q -> %v, want %v", e.Profile.Tags, got, tc.want)
			}
			if strings.HasPrefix(e.Profile.Tags, " ") || strings.HasSuffix(e.Profile.Tags, " ") ||
				strings.HasPrefix(e.Profile.Tags, ",") || strings.HasSuffix(e.Profile.Tags, ",") {
				t.Errorf("tags %q has stray separator", e.Profile.Tags)
			}
		})
	}
}

func TestLoadProfilesOverrideAndOverlay(t *testing.T) {
	root := t.TempDir()
	catDir := filepath.Join(root, "catalog", "void")
	langDir := filepath.Join(catDir, "lang", "vi")
	if err := os.MkdirAll(langDir, 0o755); err != nil {
		t.Fatal(err)
	}
	ovPath := filepath.Join(catDir, "void-profiles-override.tsv")
	ovContent := "name\tdesc_override\tguide_override\tlong_desc_override\n" +
		"tmux\tNew EN desc\tNew EN guide\tNew EN long desc\n"
	if err := os.WriteFile(ovPath, []byte(ovContent), 0o644); err != nil {
		t.Fatal(err)
	}
	olPath := filepath.Join(langDir, "void-profiles-overlay.tsv")
	olContent := "name\tdesc_overlay\tguide_overlay\tlong_desc_overlay\n" +
		"tmux\tMô tả VI\tHướng dẫn VI\tMô tả dài VI\n"
	if err := os.WriteFile(olPath, []byte(olContent), 0o644); err != nil {
		t.Fatal(err)
	}

	ovr, err := LoadProfilesOverride(root, "void")
	if err != nil {
		t.Fatalf("LoadProfilesOverride error = %v", err)
	}
	if ovr["tmux"].DescOverride != "New EN desc" || ovr["tmux"].GuideOverride != "New EN guide" {
		t.Errorf("override = %+v", ovr["tmux"])
	}
	ovl, err := LoadProfilesOverlay(root, "vi", "void")
	if err != nil {
		t.Fatalf("LoadProfilesOverlay error = %v", err)
	}
	if ovl["tmux"].DescOverlay != "Mô tả VI" || ovl["tmux"].LongDescOverlay != "Mô tả dài VI" {
		t.Errorf("overlay = %+v", ovl["tmux"])
	}
}
