// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package recommend

import (
	"os"
	"path/filepath"
	"testing"

	"pnix-core/internal/catalog"
	"pnix-core/internal/profile"
)

func TestRecommendExplicitBeforeFallbackAndNoFallback(t *testing.T) {
	profiles := []profile.Entry{
		{
			Source: "cached",
			Name:   "office",
			Profile: profile.Profile{
				Name: "office",
				Desc: "Office suite",
				Tags: "office, doc",
			},
		},
		{
			Source: "cached",
			Name:   "fcitx5-lotus",
			Profile: profile.Profile{
				Name: "fcitx5-lotus",
				Desc: "Vietnamese input",
				Tags: "input",
			},
		},
		{
			Source: "cached",
			Name:   "notes",
			Profile: profile.Profile{
				Name: "notes",
				Desc: "Document notes",
				Tags: "doc",
			},
		},
		{
			Source: "cached",
			Name:   "isolated",
			Profile: profile.Profile{
				Name: "isolated",
				Desc: "Document reader",
				Tags: "doc",
			},
		},
	}

	rules := []Rule{
		{SourceKind: "tag", Source: "office", TargetKind: "profile", Target: "fcitx5-lotus", Weight: 90, ReasonKey: "input"},
	}

	// Explicit rule wins over fallback for "office".
	got, err := ForProfile(Options{
		Target:   "office",
		Limit:    5,
		Kind:     "all",
		Profiles: profiles,
		Catalog:  &catalog.Catalog{},
		Rules:    rules,
	})
	if err != nil {
		t.Fatalf("ForProfile(office) failed: %v", err)
	}
	if len(got) != 1 || got[0].Target != "fcitx5-lotus" || got[0].Origin != "explicit" {
		t.Fatalf("got %+v, want explicit fcitx5-lotus", got)
	}

	// "isolated" has no explicit rule -> fallback matches "notes" via tag "doc".
	fb, err := ForProfile(Options{
		Target:   "isolated",
		Limit:    5,
		Kind:     "all",
		Profiles: profiles,
		Catalog:  &catalog.Catalog{},
		Rules:    rules,
	})
	if err != nil {
		t.Fatalf("ForProfile(isolated) failed: %v", err)
	}
	if len(fb) == 0 || fb[0].Origin != "fallback" {
		t.Fatalf("expected fallback results, got %+v", fb)
	}

	// With NoFallback=true, "isolated" returns empty.
	noFb, err := ForProfile(Options{
		Target:     "isolated",
		Limit:      5,
		Kind:       "all",
		NoFallback: true,
		Profiles:   profiles,
		Catalog:    &catalog.Catalog{},
		Rules:      rules,
	})
	if err != nil {
		t.Fatalf("ForProfile(isolated, NoFallback) failed: %v", err)
	}
	if len(noFb) != 0 {
		t.Fatalf("expected 0 results with NoFallback, got %+v", noFb)
	}
}

func TestRecommendTargetKindTagExpandFilterAndDedupe(t *testing.T) {
	profiles := []profile.Entry{
		{
			Source: "cached",
			Name:   "office-main",
			Profile: profile.Profile{
				Name: "office-main",
				Desc: "Main office profile",
				Tags: "office, fonts",
			},
		},
		{
			Source: "cached",
			Name:   "vietnamese-fonts",
			Profile: profile.Profile{
				Name: "vietnamese-fonts",
				Desc: "Vietnamese fonts",
				Tags: "fonts, vi",
			},
		},
		{
			Source: "cached",
			Name:   "nerd-fonts",
			Profile: profile.Profile{
				Name: "nerd-fonts",
				Desc: "Nerd fonts",
				Tags: "fonts, dev",
			},
		},
		{
			Source: "cached",
			Name:   "installed-fonts",
			Profile: profile.Profile{
				Name: "installed-fonts",
				Desc: "Already installed fonts",
				Tags: "fonts",
			},
		},
	}

	rules := []Rule{
		// Low-weight tag expansion rule targeting tag "fonts" (matches office-main [source], vietnamese-fonts, nerd-fonts, installed-fonts).
		{SourceKind: "tag", Source: "office", TargetKind: "tag", Target: "fonts", Weight: 60, ReasonKey: "fonts"},
		// Higher-weight explicit profile rule targeting vietnamese-fonts -> must win over weight 60.
		{SourceKind: "profile", Source: "office-main", TargetKind: "profile", Target: "vietnamese-fonts", Weight: 90, ReasonKey: "vi_fonts"},
		// Lower-weight rule targeting nerd-fonts -> weight 60 from tag rule must win over 40.
		{SourceKind: "profile", Source: "office-main", TargetKind: "profile", Target: "nerd-fonts", Weight: 40, ReasonKey: "generic"},
	}

	got, err := ForProfile(Options{
		Target:       "office-main",
		Limit:        10,
		Kind:         "all",
		Token:        "tok",
		InstalledSet: map[string]bool{"pnix-tok-installed-fonts": true},
		Profiles:     profiles,
		Catalog:      &catalog.Catalog{},
		Rules:        rules,
	})
	if err != nil {
		t.Fatalf("ForProfile failed: %v", err)
	}
	// Expected: vietnamese-fonts (90, vi_fonts), nerd-fonts (60, fonts).
	// Excluded: office-main (source), installed-fonts (is_installed).
	if len(got) != 2 {
		t.Fatalf("got %d items (%+v), want 2", len(got), got)
	}
	if got[0].TargetKind != "profile" || got[0].Target != "vietnamese-fonts" || got[0].Score != 90 || got[0].ReasonKey != "vi_fonts" {
		t.Errorf("got[0] = %+v, want vietnamese-fonts score=90 reason=vi_fonts", got[0])
	}
	if got[1].TargetKind != "profile" || got[1].Target != "nerd-fonts" || got[1].Score != 60 || got[1].ReasonKey != "fonts" {
		t.Errorf("got[1] = %+v, want nerd-fonts score=60 reason=fonts", got[1])
	}

	// Kind="package" must exclude profiles expanded from target_kind=tag.
	pkgOnly, err := ForProfile(Options{
		Target:     "office-main",
		Limit:      10,
		Kind:       "package",
		NoFallback: true,
		Profiles:   profiles,
		Catalog:    &catalog.Catalog{},
		Rules:      rules,
	})
	if err != nil {
		t.Fatalf("ForProfile(package) failed: %v", err)
	}
	if len(pkgOnly) != 0 {
		t.Errorf("Kind=package should return 0 items for tag->profile expansion, got %+v", pkgOnly)
	}
}

func TestLoadRulesAcceptsTagAndRejectsInvalidTargetKind(t *testing.T) {
	dir := t.TempDir()
	good := filepath.Join(dir, "good.tsv")
	content := "source_kind\tsource\ttarget_kind\ttarget\tweight\treason_key\n" +
		"tag\toffice\ttag\tfonts\t80\tfonts\n"
	if err := os.WriteFile(good, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
	rules, err := LoadRules(good)
	if err != nil {
		t.Fatalf("LoadRules(good) error = %v", err)
	}
	if len(rules) != 1 || rules[0].TargetKind != "tag" || rules[0].Target != "fonts" {
		t.Fatalf("unexpected rules: %+v", rules)
	}

	bad := filepath.Join(dir, "bad.tsv")
	badContent := "source_kind\tsource\ttarget_kind\ttarget\tweight\treason_key\n" +
		"tag\toffice\tinvalid\tfonts\t80\tfonts\n"
	if err := os.WriteFile(bad, []byte(badContent), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := LoadRules(bad); err == nil {
		t.Fatalf("LoadRules(bad) expected error for invalid target_kind")
	}
}
