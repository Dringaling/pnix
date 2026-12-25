// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package search

import (
	"reflect"
	"testing"

	"pnix-core/internal/catalog"
	"pnix-core/internal/profile"
)

func TestComputeAutoTagsDedupFreqAndCap(t *testing.T) {
	cat := &catalog.Catalog{
		Packages: []catalog.PkgRow{
			{Package: "p1", Tags: []string{"office", "doc", "pdf", "gui", "t1", "t2"}},
			{Package: "p2", Tags: []string{"doc", "gui", "t3", "t4", "t5"}},
			{Package: "p3", Tags: []string{"doc", "t6", "t7", "t8", "t9", "t10"}},
		},
	}
	idx := buildPkgTagIndex(cat)
	manual := []string{"office", "pdf"}
	got := ComputeAutoTags(manual, []string{"p1", "p2", "p3"}, idx, 12)

	// Total cap is 12 -> manual has 2, so auto_tags max is 10.
	if len(got) != 10 {
		t.Fatalf("expected 10 auto tags, got %d: %v", len(got), got)
	}
	// Highest freq first: doc (3), gui (2), then alphabetical freq=1 tags.
	if got[0] != "doc" || got[1] != "gui" {
		t.Fatalf("expected doc, gui first, got %v", got[:2])
	}
	for _, tg := range got {
		if tg == "office" || tg == "pdf" {
			t.Fatalf("manual tag %q must not be duplicated in auto_tags: %v", tg, got)
		}
	}
}

func TestManualTagsRankAboveAutoTags(t *testing.T) {
	cat := &catalog.Catalog{
		Packages: []catalog.PkgRow{
			{Package: "gimp", Tags: []string{"image", "gui"}},
		},
	}
	profiles := []profile.Entry{
		{
			Name:    "auto-only",
			Source:  "cached",
			Sources: []string{"cached"},
			Profile: profile.Profile{
				Name: "auto-only",
				Tags: "media",
				Deps: []string{"gimp"},
			},
		},
		{
			Name:    "manual-match",
			Source:  "cached",
			Sources: []string{"cached"},
			Profile: profile.Profile{
				Name: "manual-match",
				Tags: "image",
				Deps: []string{"gimp"},
			},
		},
	}

	res := Run(Options{
		Query:    "image",
		Scope:    "profile",
		Profiles: profiles,
		Catalog:  cat,
	})
	if len(res) != 2 {
		t.Fatalf("expected 2 results, got %d", len(res))
	}
	if res[0].Name != "manual-match" {
		t.Fatalf("expected manual-match first, got %s (scores: %d vs %d)", res[0].Name, res[0].Score, res[1].Score)
	}
	if !reflect.DeepEqual(res[1].AutoTags, []string{"gui", "image"}) && !reflect.DeepEqual(res[1].AutoTags, []string{"image", "gui"}) {
		t.Fatalf("unexpected auto_tags on auto-only: %v", res[1].AutoTags)
	}
}

func TestPackageHashTagMatchesExactWeight(t *testing.T) {
	cat := &catalog.Catalog{
		Packages: []catalog.PkgRow{
			{Package: "zathura", Desc: "PDF viewer", Tags: []string{"pdf", "viewer"}},
		},
	}
	res := Run(Options{
		Query:   "#pdf",
		Distro:  "void",
		Scope:   "void",
		Catalog: cat,
	})
	if len(res) != 1 {
		t.Fatalf("expected 1 package result, got %d", len(res))
	}
	if res[0].Breakdown.Groups[0].Tags != DefaultWeights().HashTagExact {
		t.Fatalf("expected package #tag score %d, got %d", DefaultWeights().HashTagExact, res[0].Breakdown.Groups[0].Tags)
	}
}
