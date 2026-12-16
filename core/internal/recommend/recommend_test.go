// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package recommend

import (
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
