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
			{Lang: "vi", Term: "go tieng viet", EnKeywords: []string{"unikey"}},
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
