// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package search

import (
	"testing"

	"pnix-core/internal/catalog"
	"pnix-core/internal/profile"
)

func TestUnifiedSearchRanking(t *testing.T) {
	entries := []profile.Entry{
		{
			Source: "enabled",
			Name:   "office-desc",
			Profile: profile.Profile{
				Name: "office-desc",
				Desc: "Tools for unikey typing",
			},
		},
		{
			Source: "enabled",
			Name:   "fcitx5-lotus",
			Profile: profile.Profile{
				Name: "fcitx5-lotus",
				Desc: "Vietnamese input",
				Tags: "unikey, vietnamese",
			},
		},
		{
			Source: "enabled",
			Name:   "unikey-tools",
			Profile: profile.Profile{
				Name: "unikey-tools",
				Desc: "Prefix match",
			},
		},
		{
			Source: "enabled",
			Name:   "unikey",
			Profile: profile.Profile{
				Name: "unikey",
				Desc: "Exact name match",
			},
		},
	}

	km := &catalog.KeywordMap{
		Rules: []catalog.KeywordRule{
			{Phrase: "go tieng viet", Expand: "unikey", Terms: []string{"unikey"}},
		},
	}

	res := Run(Options{
		Query:      "unikey",
		Scope:      "profiles",
		Profiles:   entries,
		KeywordMap: km,
	})
	if len(res) != 4 {
		t.Fatalf("got %d results, want 4", len(res))
	}
	// Exact name > prefix name > tag match > desc match
	wantOrder := []string{"unikey", "unikey-tools", "fcitx5-lotus", "office-desc"}
	for i, want := range wantOrder {
		if res[i].Name != want {
			t.Errorf("rank[%d] = %q, want %q (all=%+v)", i, res[i].Name, want, res)
		}
	}

	// Vietnamese query expanded via keyword-map should also match.
	viRes := Run(Options{
		Query:      "gõ tiếng việt",
		Scope:      "profiles",
		Profiles:   entries,
		KeywordMap: km,
	})
	if len(viRes) == 0 {
		t.Fatalf("expected Vietnamese query to match via keyword-map expansion")
	}
}

func TestVietnameseDiacriticPriority(t *testing.T) {
	entries := []profile.Entry{
		{
			Source: "enabled",
			Name:   "ascii-typing",
			Profile: profile.Profile{
				Name: "ascii-typing",
				Desc: "bo go tieng viet",
			},
		},
		{
			Source: "enabled",
			Name:   "diacritic-typing",
			Profile: profile.Profile{
				Name: "diacritic-typing",
				Desc: "bộ gõ tiếng việt",
			},
		},
	}

	res := Run(Options{
		Query:    "bộ gõ",
		Scope:    "profiles",
		Profiles: entries,
	})
	if len(res) != 2 {
		t.Fatalf("got %d results, want 2", len(res))
	}
	if res[0].Name != "diacritic-typing" {
		t.Errorf("exact diacritic match should rank first: got %q first (scores: %+v)", res[0].Name, res)
	}

	// Accent-folded query still matches diacritic entry.
	folded := Run(Options{
		Query:    "bo go",
		Scope:    "profiles",
		Profiles: entries,
	})
	if len(folded) != 2 {
		t.Fatalf("accent-folded query got %d results, want 2", len(folded))
	}
}

func TestSpaceSeparatedANDOrderIndependent(t *testing.T) {
	entries := []profile.Entry{
		{
			Source: "enabled",
			Name:   "hyprland-shell",
			Profile: profile.Profile{
				Name: "hyprland-shell",
				Desc: "Wayland compositor shell",
				Tags: "wayland, shell",
			},
		},
		{
			Source: "enabled",
			Name:   "wayland-only",
			Profile: profile.Profile{
				Name: "wayland-only",
				Desc: "Wayland display server",
				Tags: "wayland",
			},
		},
	}

	r1 := Run(Options{Query: "wayland shell", Scope: "profiles", Profiles: entries})
	r2 := Run(Options{Query: "shell wayland", Scope: "profiles", Profiles: entries})
	if len(r1) != 1 || r1[0].Name != "hyprland-shell" {
		t.Fatalf("query 'wayland shell' got %+v, want only hyprland-shell", r1)
	}
	if len(r2) != 1 || r2[0].Name != "hyprland-shell" {
		t.Fatalf("query 'shell wayland' got %+v, want only hyprland-shell", r2)
	}
}

func TestSubsequenceFuzzyShortColumnsOnly(t *testing.T) {
	entries := []profile.Entry{
		{
			Source: "enabled",
			Name:   "fcitx5-lotus",
			Profile: profile.Profile{
				Name: "fcitx5-lotus",
				Desc: "Vietnamese input",
				Tags: "ime",
			},
		},
		{
			Source: "enabled",
			Name:   "noise-pkg",
			Profile: profile.Profile{
				Name:     "noise-pkg",
				Desc:     "unrelated tool",
				LongDesc: "fast compiler with 5 stages",
			},
		},
	}

	res := Run(Options{Query: "fc5", Scope: "profiles", Profiles: entries})
	if len(res) != 1 {
		t.Fatalf("subsequence fuzzy 'fc5' got %d results (%+v), want 1 (fcitx5-lotus only)", len(res), res)
	}
	if res[0].Name != "fcitx5-lotus" {
		t.Errorf("got %q, want fcitx5-lotus", res[0].Name)
	}
}

func TestProfilesAlwaysRankAboveCatalogAndCommunity(t *testing.T) {
	entries := []profile.Entry{
		{
			Source: "enabled",
			Name:   "my-browser-setup",
			Profile: profile.Profile{
				Name: "my-browser-setup",
				Desc: "Includes firefox browser",
			},
		},
	}
	cat := &catalog.Catalog{
		Packages: []catalog.PkgRow{
			{Package: "firefox", Desc: "Mozilla Firefox", RepoID: "void", Tags: []string{"browser"}},
		},
		Community: []catalog.PkgRow{
			{Package: "firefox", RepoID: "extra", Desc: "Community Firefox", Tags: []string{"browser"}},
		},
	}

	res := Run(Options{
		Query:    "firefox",
		Scope:    "all",
		Profiles: entries,
		Catalog:  cat,
	})
	if len(res) != 3 {
		t.Fatalf("got %d results, want 3", len(res))
	}
	// Even though catalog/community has exact name "firefox" and profile only matches in desc,
	// pnix profiles must always rank above raw catalog/community packages.
	if res[0].Source != "profile" || res[0].Name != "my-browser-setup" {
		t.Errorf("profile must rank above catalog/community: got %+v", res)
	}
}
