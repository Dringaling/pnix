// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package search

import (
	"os"
	"path/filepath"
	"strings"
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
			{Phrase: "go tieng viet", Expand: "unikey"},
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

func TestAdditiveRankingExactPackageBeatsWeakProfileAndMultiGroupProfileWins(t *testing.T) {
	// Case A: Exact official package (20 + 120 + 20 + 10 = 170) beats weak profile matching only in desc (100 + 20 + 10 = 130).
	profiles := []profile.Entry{
		{
			Source: "cached",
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
		Distro:   "void",
		Scope:    "all",
		Profiles: profiles,
		Catalog:  cat,
	})
	if len(res) != 3 {
		t.Fatalf("got %d results, want 3", len(res))
	}
	if res[0].Source != "catalog" || res[0].Name != "firefox" {
		t.Errorf("exact official package should beat weak profile: got rank #1 = %+v (all=%+v)", res[0], res)
	}

	// Case B: Profile matching multiple groups beats official package matching fewer fields.
	multiProfiles := []profile.Entry{
		{
			Source: "cached",
			Name:   "office-vi",
			Profile: profile.Profile{
				Name: "office-vi",
				Desc: "Vietnamese office suite",
				Tags: "office, vi",
			},
		},
	}
	multiCat := &catalog.Catalog{
		Packages: []catalog.PkgRow{
			{Package: "office", Desc: "Office package for vi users", RepoID: "void", Tags: []string{"office"}},
		},
	}
	multiRes := Run(Options{
		Query:    "office vi",
		Distro:   "void",
		Scope:    "all",
		Profiles: multiProfiles,
		Catalog:  multiCat,
	})
	if len(multiRes) != 2 {
		t.Fatalf("got %d results, want 2", len(multiRes))
	}
	if multiRes[0].Source != "profile" || multiRes[0].Name != "office-vi" {
		t.Errorf("multi-group profile should beat package: got rank #1 = %+v (all=%+v)", multiRes[0], multiRes)
	}
}

func TestAdditiveRankingNoORInflation(t *testing.T) {
	// Multiple OR candidates matching the same field in 1 TermGroup must only score ONCE (highest level).
	w := DefaultWeights()
	km := &catalog.KeywordMap{
		Rules: []catalog.KeywordRule{
			// 3 OR candidates all match name ("office-suite") and tags ("office", "doc", "suite").
			{Phrase: "multi", Expand: "office-suite,office,suite,#office,#doc"},
			// 1 OR candidate matching exact name + exact tag.
			{Phrase: "single", Expand: "office-suite,#office"},
		},
	}
	cat := &catalog.Catalog{
		Packages: []catalog.PkgRow{
			{Package: "office-suite", Desc: "Productivity", RepoID: "void", Tags: []string{"office", "doc"}},
		},
	}

	resMulti := Run(Options{Query: "multi", Distro: "void", Scope: "void", Catalog: cat, KeywordMap: km, Weights: &w})
	resSingle := Run(Options{Query: "single", Distro: "void", Scope: "void", Catalog: cat, KeywordMap: km, Weights: &w})
	if len(resMulti) != 1 || len(resSingle) != 1 {
		t.Fatalf("expected 1 result each, got %d and %d", len(resMulti), len(resSingle))
	}
	if resMulti[0].Score != resSingle[0].Score {
		t.Errorf("OR inflation detected: multi=%d (%+v) != single=%d (%+v)", resMulti[0].Score, resMulti[0].Breakdown, resSingle[0].Score, resSingle[0].Breakdown)
	}
}

func TestAdditiveRankingRawBonusAndLocalBonus(t *testing.T) {
	w := Weights{
		BaseProfile:      100,
		BaseProfileLocal: 5,
		BaseOfficial:     20,
		BaseCommunity:    0,
		NameExact:        120,
		NamePrefix:       70,
		NameContains:     45,
		NameFuzzy:        25,
		TagsExact:        60,
		TagsContains:     20,
		DescBase:         30,
		DescTokenRatio:   0.50,
		DescPhraseRatio:  1.00,
		DescMax:          65,
		DescK:            30,
		NoteBase:         12,
		NoteTokenRatio:   0.25,
		NotePhraseRatio:  0.50,
		NoteMax:          25,
		NoteK:            20,
		ScopeRepo:        15,
		LongDesc:         10,
		RawTermBonus:     10,
	}

	// Local profile beats cached profile with identical match.
	entries := []profile.Entry{
		{Source: "cached", Name: "alpha-cached", Profile: profile.Profile{Name: "alpha-cached", Desc: "tool"}},
		{Source: "local", Name: "alpha-local", Profile: profile.Profile{Name: "alpha-local", Desc: "tool"}},
	}
	res := Run(Options{Query: "tool", Scope: "profile", Profiles: entries, Weights: &w})
	if len(res) != 2 || res[0].Name != "alpha-local" {
		t.Fatalf("local profile should rank above cached: got %+v", res)
	}
	if res[0].Score-res[1].Score != w.BaseProfileLocal {
		t.Errorf("local bonus diff = %d, want %d", res[0].Score-res[1].Score, w.BaseProfileLocal)
	}

	// Raw term gets +RawTermBonus compared to expanded term matching identically.
	km := &catalog.KeywordMap{
		Rules: []catalog.KeywordRule{
			{Phrase: "exp", Expand: "tool"},
		},
	}
	rawRes := Run(Options{Query: "tool", Scope: "profile", Profiles: entries[:1], KeywordMap: km, Weights: &w})
	expRes := Run(Options{Query: "exp", Scope: "profile", Profiles: entries[:1], KeywordMap: km, Weights: &w})
	if len(rawRes) != 1 || len(expRes) != 1 {
		t.Fatalf("expected 1 result each, got %d and %d", len(rawRes), len(expRes))
	}
	if rawRes[0].Score-expRes[0].Score != w.RawTermBonus {
		t.Errorf("raw bonus diff = %d, want %d", rawRes[0].Score-expRes[0].Score, w.RawTermBonus)
	}
}

func TestEmptyQuerySortAndTieBreak(t *testing.T) {
	// 1. Empty query: sort BaseScore desc (local profile > cached profile > official > community) -> name asc.
	profiles := []profile.Entry{
		{Source: "cached", Name: "zeta", Profile: profile.Profile{Name: "zeta", Desc: "Z"}},
		{Source: "cached", Name: "alpha", Profile: profile.Profile{Name: "alpha", Desc: "A"}},
		{Source: "local", Name: "local-z", Profile: profile.Profile{Name: "local-z", Desc: "L"}},
	}
	cat := &catalog.Catalog{
		Packages: []catalog.PkgRow{
			{Package: "off-b", Desc: "Official B", RepoID: "void"},
			{Package: "off-a", Desc: "Official A", RepoID: "void"},
		},
		Community: []catalog.PkgRow{
			{Package: "comm-b", Desc: "Comm B", RepoID: "repo1"},
			{Package: "comm-a", Desc: "Comm A", RepoID: "repo1"},
		},
	}

	emptyRes := Run(Options{Query: "", Distro: "void", Scope: "all", Profiles: profiles, Catalog: cat})
	wantEmpty := []string{"local-z", "alpha", "zeta", "off-a", "off-b", "comm-a", "comm-b"}
	if len(emptyRes) != len(wantEmpty) {
		t.Fatalf("empty query len = %d, want %d", len(emptyRes), len(wantEmpty))
	}
	for i, want := range wantEmpty {
		if emptyRes[i].Name != want {
			t.Errorf("emptyRes[%d] = %q (base=%d), want %q", i, emptyRes[i].Name, emptyRes[i].BaseScore, want)
		}
	}

	// 2. Tie-break on equal TotalScore: BaseScore desc -> len(name) asc -> name asc -> id asc.
	// Use custom Weights so official (base=20) + desc(20) = 40 ties community (base=0) + desc(40) if needed,
	// or test each tie-breaker explicitly.
	w := DefaultWeights()
	w.BaseOfficial = 0 // equal base so tie-breakers (len(name) -> name -> id) govern cleanly
	tieCat := &catalog.Catalog{
		Packages: []catalog.PkgRow{
			{Package: "long-official-name", Desc: "needle", RepoID: "void"},
		},
		Community: []catalog.PkgRow{
			{Package: "ab", Desc: "other", RepoID: "zrepo"},
			{Package: "ab", Desc: "other", RepoID: "arepo"},
			{Package: "cd", Desc: "other", RepoID: "arepo"},
			{Package: "xyz", Desc: "other", RepoID: "arepo"},
		},
	}
	ov := catalog.NewDescOverlay()
	ov.Set("community", "", "ab", catalog.OverlayEntry{DescOverlay: "needle"})
	ov.Set("community", "", "cd", catalog.OverlayEntry{DescOverlay: "needle"})
	ov.Set("community", "", "xyz", catalog.OverlayEntry{DescOverlay: "needle"})
	tieRes := Run(Options{Query: "needle", Distro: "void", Scope: "all", Catalog: tieCat, DescOverlay: ov, Weights: &w})
	if len(tieRes) != 5 {
		t.Fatalf("tieRes len = %d, want 5: %+v", len(tieRes), tieRes)
	}
	// All 5 have identical TotalScore and BaseScore (0).
	// Order: len=2 "ab" id "community:ab:arepo" > len=2 "ab" id "community:ab:zrepo" > len=2 "cd" > len=3 "xyz" > len=18 "long-official-name".
	wantIDs := []string{
		"community:ab:arepo",
		"community:ab:zrepo",
		"community:cd:arepo",
		"community:xyz:arepo",
		"void:long-official-name",
	}
	for i, wantID := range wantIDs {
		if tieRes[i].ID != wantID {
			t.Errorf("tieRes[%d].ID = %q (score=%d, base=%d), want %q", i, tieRes[i].ID, tieRes[i].Score, tieRes[i].BaseScore, wantID)
		}
	}
}

func TestExplainScoreBreakdownMatchesTotal(t *testing.T) {
	cat, km, ov := fixture046()
	res := Run(Options{
		Query:       "word",
		Distro:      "void",
		Scope:       "void",
		Catalog:     cat,
		KeywordMap:  km,
		DescOverlay: ov,
	})
	if len(res) != 3 {
		t.Fatalf("got %d results, want 3", len(res))
	}
	for _, r := range res {
		sum := r.Breakdown.BaseScore + r.Breakdown.DescScore + r.Breakdown.NoteScore
		for _, g := range r.Breakdown.Groups {
			gSum := g.Name + g.Tags + g.ScopeRepo + g.LongDesc + g.MetaExact + g.RawBonus
			if gSum != g.Total {
				t.Errorf("%s group %q field sum %d != g.Total %d", r.ID, g.Raw, gSum, g.Total)
			}
			sum += g.Total
		}
		if sum != r.Score || r.Breakdown.Total != r.Score {
			t.Errorf("%s breakdown sum %d (Breakdown.Total=%d) != r.Score %d", r.ID, sum, r.Breakdown.Total, r.Score)
		}
		line := FormatScoreBreakdown(r)
		if line == "" {
			t.Errorf("FormatScoreBreakdown(%s) returned empty string", r.ID)
		}
	}
}

func TestDefaultWeightsComplete(t *testing.T) {
	w := DefaultWeights()
	if w.BaseProfile != 120 || w.BaseProfileLocal != 5 || w.BaseOfficial != 20 || w.BaseCommunity != 0 {
		t.Errorf("unexpected base weights: %+v", w)
	}
	if w.NameExact != 120 || w.NamePrefix != 70 || w.NameContains != 45 || w.NameFuzzy != 25 {
		t.Errorf("unexpected name weights: %+v", w)
	}
	if w.HashTagExact != 100 || w.TagsExact != 60 || w.AutoTagsExact != 35 || w.TagsContains != 20 {
		t.Errorf("unexpected tag weights: %+v", w)
	}
	if w.DescBase != 30 || w.DescMax != 65 || w.DescK != 30 || w.NoteBase != 12 || w.NoteMax != 25 || w.NoteK != 20 || w.ScopeRepo != 15 || w.LongDesc != 10 || w.RawTermBonus != 10 {
		t.Errorf("unexpected field/raw weights: %+v", w)
	}
}

func fixture046() (*catalog.Catalog, *catalog.KeywordMap, catalog.DescOverlay) {
	cat := &catalog.Catalog{
		Packages: []catalog.PkgRow{
			{
				Package:  "libreoffice",
				Desc:     "Productivity suite compatible with Microsoft Office",
				RepoID:   "void",
				Tags:     []string{"office", "doc"},
				RepoURL:  "-",
				LongDesc: "Full-featured open-source office suite including Writer, Calc, Impress, and Draw.",
			},
			{
				Package:  "onlyoffice-bin",
				Desc:     "Modern office suite for text documents, spreadsheets, and presentations",
				RepoID:   "void",
				Tags:     []string{"office", "doc"},
				RepoURL:  "-",
				LongDesc: "Desktop editors with high compatibility for DOCX, XLSX, and PPTX formats.",
			},
			{
				Package:  "wps-office",
				Desc:     "WPS Office suite for documents, spreadsheets, and presentations",
				RepoID:   "void",
				Tags:     []string{"office", "doc"},
				RepoURL:  "-",
				LongDesc: "Lightweight office productivity suite with a familiar ribbon interface.",
			},
			{
				Package:  "fcitx5-unikey",
				Desc:     "Unikey Vietnamese input method engine for Fcitx5",
				RepoID:   "void",
				Tags:     []string{"input", "vi"},
				RepoURL:  "-",
				LongDesc: "Provides Telex, VNI, and VIQR Vietnamese typing methods under Fcitx5.",
			},
		},
	}
	km := &catalog.KeywordMap{
		Rules: []catalog.KeywordRule{
			{Phrase: "go tieng viet", Expand: "#input,ime,fcitx5,ibus + #vi,vietnamese"},
			{Phrase: "unikey", Expand: "fcitx5-unikey,fcitx5-lotus,fcitx5-ngosen,#input + #vi,vietnamese"},
			{Phrase: "ime", Expand: "#input,ime,fcitx5,ibus"},
			{Phrase: "soan thao", Expand: "#office,#doc,libreoffice,onlyoffice,wps,writer"},
			{Phrase: "van phong", Expand: "#office,#doc,libreoffice,onlyoffice,wps"},
			{Phrase: "word", Expand: "#office,#doc,word,writer,libreoffice,onlyoffice,wps"},
			{Phrase: "excel", Expand: "#office,#doc,excel,calc,libreoffice,onlyoffice,wps"},
			{Phrase: "wps office", Expand: "wps-office,wps,#office"},
		},
	}
	ov := catalog.NewDescOverlay()
	ov.Set("void", "", "libreoffice", catalog.OverlayEntry{DescOverlay: "Bộ văn phòng đầy đủ, tương thích Word/Excel"})
	ov.Set("void", "", "onlyoffice-bin", catalog.OverlayEntry{DescOverlay: "Bộ văn phòng giao diện hiện đại"})
	ov.Set("void", "", "wps-office", catalog.OverlayEntry{DescOverlay: "Bộ văn phòng WPS"})
	ov.Set("void", "", "fcitx5-unikey", catalog.OverlayEntry{DescOverlay: "Bộ gõ Unikey cho Fcitx5"})
	return cat, km, ov
}

func TestParseQueryANDofORAndLongestPhrase(t *testing.T) {
	_, km, _ := fixture046()

	groups := ParseQuery("Gõ Tiếng Việt", km)
	if len(groups) != 2 {
		t.Fatalf("ParseQuery(Gõ Tiếng Việt) len = %d, want 2: %+v", len(groups), groups)
	}
	if !groups[0].IsExpanded || !groups[1].IsExpanded {
		t.Errorf("expected both groups IsExpanded=true: %+v", groups)
	}
	if len(groups[0].Terms) != 4 || !groups[0].Terms[0].TagOnly || groups[0].Terms[0].Value != "input" {
		t.Errorf("group[0] = %+v, want #input,ime,fcitx5,ibus", groups[0])
	}
	if len(groups[1].Terms) != 2 || !groups[1].Terms[0].TagOnly || groups[1].Terms[0].Value != "vi" {
		t.Errorf("group[1] = %+v, want #vi,vietnamese", groups[1])
	}

	// Longest phrase (2 words "wps office" wins over single words).
	wpsGroups := ParseQuery("wps office", km)
	if len(wpsGroups) != 1 || !wpsGroups[0].IsExpanded || len(wpsGroups[0].Terms) != 3 {
		t.Fatalf("ParseQuery(wps office) = %+v, want 1 expanded group of 3 terms", wpsGroups)
	}
	if !wpsGroups[0].Terms[2].TagOnly || wpsGroups[0].Terms[2].Value != "office" {
		t.Errorf("wpsGroups[0].Terms[2] = %+v, want TagOnly office", wpsGroups[0].Terms[2])
	}

	// Unmapped token -> IsExpanded=false.
	rawGroups := ParseQuery("fc5", km)
	if len(rawGroups) != 1 || rawGroups[0].IsExpanded || len(rawGroups[0].Terms) != 1 || rawGroups[0].Terms[0].Value != "fc5" || rawGroups[0].Terms[0].TagOnly {
		t.Fatalf("ParseQuery(fc5) = %+v, want 1 raw group", rawGroups)
	}

	// Raw #tag token -> TagOnly=true, IsExpanded=false.
	tagGroups := ParseQuery("#vi", km)
	if len(tagGroups) != 1 || tagGroups[0].IsExpanded || !tagGroups[0].Terms[0].TagOnly || tagGroups[0].Terms[0].Value != "vi" {
		t.Fatalf("ParseQuery(#vi) = %+v, want 1 raw TagOnly group", tagGroups)
	}
}

func TestGoldenFixture046(t *testing.T) {
	cat, km, ov := fixture046()
	run := func(q string) []Result {
		return Run(Options{
			Query:       q,
			Distro:      "void",
			Scope:       "void",
			Catalog:     cat,
			KeywordMap:  km,
			DescOverlay: ov,
		})
	}

	// 1. "gõ tiếng việt" / "go tieng viet" -> only fcitx5-unikey.
	for _, q := range []string{"gõ tiếng việt", "go tieng viet"} {
		res := run(q)
		if len(res) != 1 || res[0].Name != "fcitx5-unikey" {
			t.Errorf("query %q got %+v, want only fcitx5-unikey", q, res)
		}
	}

	// 2. "soạn thảo" / "soan thao" -> 3 office suites.
	for _, q := range []string{"soạn thảo", "soan thao"} {
		res := run(q)
		if len(res) != 3 {
			t.Errorf("query %q got %d results (%+v), want 3 office suites", q, len(res), res)
		}
	}

	// 3. "word" -> libreoffice #1 (thanks to desc_overlay "Word/Excel"), then other 2 office suites.
	wordRes := run("word")
	if len(wordRes) != 3 {
		t.Fatalf("query 'word' got %d results (%+v), want 3", len(wordRes), wordRes)
	}
	if wordRes[0].Name != "libreoffice" {
		t.Errorf("query 'word' rank #1 = %q, want libreoffice (all=%+v)", wordRes[0].Name, wordRes)
	}

	// 4. "giao dien hien dai" -> only onlyoffice-bin (raw query folded against desc_overlay).
	ovRes := run("giao dien hien dai")
	if len(ovRes) != 1 || ovRes[0].Name != "onlyoffice-bin" {
		t.Errorf("query 'giao dien hien dai' got %+v, want only onlyoffice-bin", ovRes)
	}

	// 5. "spreadsheets" -> onlyoffice-bin, wps-office (bilingual EN desc even with VI overlay).
	enRes := run("spreadsheets")
	if len(enRes) != 2 {
		t.Fatalf("query 'spreadsheets' got %d results (%+v), want 2", len(enRes), enRes)
	}
	// Verify Entry.Desc was not overwritten by overlay.
	for _, r := range enRes {
		if r.Desc == "" || r.DescOverlay == "" {
			t.Errorf("result %q missing Desc (%q) or DescOverlay (%q)", r.Name, r.Desc, r.DescOverlay)
		}
	}

	// 6. "fc5" -> only fcitx5-unikey (raw fuzzy subsequence on name).
	fcRes := run("fc5")
	if len(fcRes) != 1 || fcRes[0].Name != "fcitx5-unikey" {
		t.Errorf("query 'fc5' got %+v, want only fcitx5-unikey", fcRes)
	}
}

func TestTagOnlyDoesNotMatchSubstrings(t *testing.T) {
	cat := &catalog.Catalog{
		Packages: []catalog.PkgRow{
			{Package: "fcitx5-unikey", Desc: "Vietnamese IME", RepoID: "void", Tags: []string{"input", "vi"}},
			{Package: "vim", Desc: "Vi IMproved editor", RepoID: "void", Tags: []string{"editor", "vim"}},
			{Package: "mpv", Desc: "Video player", RepoID: "void", Tags: []string{"video", "media"}},
			{Package: "nvidia", Desc: "NVIDIA driver", RepoID: "void", Tags: []string{"gpu", "nvidia"}},
		},
	}

	res := Run(Options{
		Query:   "#vi",
		Distro:  "void",
		Scope:   "void",
		Catalog: cat,
	})
	if len(res) != 1 || res[0].Name != "fcitx5-unikey" {
		t.Fatalf("query '#vi' got %+v, want ONLY fcitx5-unikey (never vim/video/nvidia)", res)
	}
}

func TestExpandedTermsNeverFuzzyMatch(t *testing.T) {
	cat := &catalog.Catalog{
		Packages: []catalog.PkgRow{
			{Package: "fcitx5-unikey", Desc: "Vietnamese IME", RepoID: "void", Tags: []string{"input", "vi"}},
		},
	}
	km := &catalog.KeywordMap{
		Rules: []catalog.KeywordRule{
			{Phrase: "alias", Expand: "fc5"},
		},
	}

	// Expanded "fc5" must NOT fuzzy-match fcitx5-unikey.
	expRes := Run(Options{
		Query:      "alias",
		Distro:     "void",
		Scope:      "void",
		Catalog:    cat,
		KeywordMap: km,
	})
	if len(expRes) != 0 {
		t.Errorf("expanded term 'fc5' must not fuzzy match, got %+v", expRes)
	}

	// Raw "fc5" MUST fuzzy-match fcitx5-unikey on name.
	rawRes := Run(Options{
		Query:      "fc5",
		Distro:     "void",
		Scope:      "void",
		Catalog:    cat,
		KeywordMap: km,
	})
	if len(rawRes) != 1 || rawRes[0].Name != "fcitx5-unikey" {
		t.Errorf("raw term 'fc5' should fuzzy match fcitx5-unikey, got %+v", rawRes)
	}
}

func TestFuzzyNeverRunsOnDescOrOverlayOrLongDesc(t *testing.T) {
	cat := &catalog.Catalog{
		Packages: []catalog.PkgRow{
			{
				Package:  "plain-tool",
				Desc:     "fast compiler 5",
				RepoID:   "void",
				Tags:     []string{"dev"},
				LongDesc: "fast compiler 5 stages",
			},
		},
	}
	ov := catalog.NewDescOverlay()
	ov.Set("void", "", "plain-tool", catalog.OverlayEntry{DescOverlay: "fast compiler 5 overlay"})

	// "fc5" is a subsequence of "fast compiler 5" in desc/desc_overlay/long_desc,
	// but NOT in name or tags -> must NOT match.
	res := Run(Options{
		Query:       "fc5",
		Distro:      "void",
		Scope:       "void",
		Catalog:     cat,
		DescOverlay: ov,
	})
	if len(res) != 0 {
		t.Errorf("fuzzy 'fc5' must not match desc/desc_overlay/long_desc, got %+v", res)
	}
}

func TestSevenFieldMatching(t *testing.T) {
	cat := &catalog.Catalog{
		Community: []catalog.PkgRow{
			{
				Package:  "alpha-app",
				Desc:     "Base description",
				RepoID:   "osowoso",
				Tags:     []string{"customtag"},
				LongDesc: "Detailed longinfo token",
			},
		},
	}
	ov := catalog.NewDescOverlay()
	ov.Set("community", "osowoso", "alpha-app", catalog.OverlayEntry{DescOverlay: "Mô tả tiếng Việt đặc biệt", NoteOverlay: "Lưu ý tiếng Việt"})

	queries := []string{
		"alpha-app", // name
		"customtag", // tags
		"community", // scope
		"osowoso",   // repo_id
		"base",      // desc
		"dac biet",  // desc_overlay (folded VI)
		"longinfo",  // long_desc
	}
	for _, q := range queries {
		res := Run(Options{
			Query:       q,
			Distro:      "void",
			Scope:       "all",
			Catalog:     cat,
			DescOverlay: ov,
		})
		if len(res) != 1 || res[0].Name != "alpha-app" {
			t.Errorf("query %q should match alpha-app across 7 fields, got %+v", q, res)
		}
	}
}

func TestExactMetadataSearchAndRanking(t *testing.T) {
	profiles := []profile.Entry{
		{
			Source:  "cached",
			Sources: []string{"cached"},
			Name:    "app-alpha",
			Profile: profile.Profile{
				Name: "app-alpha",
				Desc: "Plain utility",
			},
		},
		{
			Source:  "local",
			Sources: []string{"local", "cached"},
			Name:    "app-local-sync",
			Profile: profile.Profile{
				Name: "app-local-sync",
				Desc: "Synced profile",
			},
		},
		{
			Source:  "cached",
			Sources: []string{"cached"},
			Name:    "app-placeholder",
			Profile: profile.Profile{
				Name: "app-placeholder",
				Desc: "Placeholder values",
			},
		},
		{
			Source:  "cached",
			Sources: []string{"cached"},
			Name:    "app-doc",
			Profile: profile.Profile{
				Name:     "app-doc",
				Desc:     "Utility",
				LongDesc: "Documents no-meta recovery workflow",
			},
		},
	}

	meta := []ProfileMeta{
		{Sources: []string{"cached"}, States: []string{"no-meta", "installed"}, SyncState: ""},
		{Sources: []string{"local", "cached"}, States: []string{"old-token", "installed"}, SyncState: "upstream-changed"},
		{Sources: []string{"-"}, States: []string{"-", ""}, SyncState: "-"},
		{Sources: []string{"cached"}, States: []string{"installed"}, SyncState: ""},
	}

	cases := []struct {
		name      string
		query     string
		wantNames []string
	}{
		{
			name:      "exact lowercase state no-meta matches content first then metadata",
			query:     "no-meta",
			wantNames: []string{"app-doc", "app-alpha"},
		},
		{
			name:      "exact uppercase state NO-META is case-insensitive",
			query:     "NO-META",
			wantNames: []string{"app-doc", "app-alpha"},
		},
		{
			name:      "partial substring meta does not match metadata no-meta",
			query:     "meta",
			wantNames: []string{"app-doc"},
		},
		{
			name:      "partial prefix no does not match metadata no-meta",
			query:     "no",
			wantNames: []string{"app-doc"},
		},
		{
			name:      "fuzzy subsequence nmt does not match metadata no-meta",
			query:     "nmt",
			wantNames: nil,
		},
		{
			name:      "exact source local matches sources",
			query:     "local",
			wantNames: []string{"app-local-sync"},
		},
		{
			name:      "exact sync_state upstream-changed matches sync_state",
			query:     "upstream-changed",
			wantNames: []string{"app-local-sync"},
		},
		{
			name:      "partial sync_state upstream does not match upstream-changed",
			query:     "upstream",
			wantNames: nil,
		},
		{
			name:      "placeholder dash does not match any placeholder metadata",
			query:     "-",
			wantNames: nil, // note: names contain "-", let's test with dash-free names below
		},
	}

	for _, tc := range cases {
		if tc.query == "-" {
			continue
		}
		t.Run(tc.name, func(t *testing.T) {
			res := Run(Options{
				Query:       tc.query,
				Distro:      "void",
				Scope:       "profile",
				Profiles:    profiles,
				ProfileMeta: meta,
			})
			if len(res) != len(tc.wantNames) {
				t.Fatalf("query %q got %d results (%+v), want %v", tc.query, len(res), res, tc.wantNames)
			}
			for i, want := range tc.wantNames {
				if res[i].Name != want {
					t.Errorf("query %q rank[%d] = %q, want %q", tc.query, i, res[i].Name, want)
				}
			}
		})
	}

	// Verify "-" placeholder is strictly ignored when names/descs have no "-".
	dashFree := []profile.Entry{
		{
			Source:  "-",
			Sources: []string{"-"},
			Name:    "plainapp",
			Profile: profile.Profile{Name: "plainapp", Desc: "Simple tool"},
		},
	}
	dashMeta := []ProfileMeta{
		{Sources: []string{"-", ""}, States: []string{"-", ""}, SyncState: "-"},
	}
	if got := Run(Options{Query: "-", Distro: "void", Scope: "profile", Profiles: dashFree, ProfileMeta: dashMeta}); len(got) != 0 {
		t.Errorf("query '-' must not match placeholder metadata, got %+v", got)
	}

	// Verify Weights.MetaExact < Weights.LongDesc and FormatScoreBreakdown prints meta=.
	w := DefaultWeights()
	if w.MetaExact <= 0 || w.MetaExact >= w.LongDesc {
		t.Errorf("DefaultWeights().MetaExact = %d, want 0 < MetaExact < LongDesc (%d)", w.MetaExact, w.LongDesc)
	}
	res := Run(Options{
		Query:       "upstream-changed",
		Distro:      "void",
		Scope:       "profile",
		Profiles:    profiles,
		ProfileMeta: meta,
	})
	if len(res) != 1 {
		t.Fatalf("expected 1 result for upstream-changed, got %d", len(res))
	}
	bdStr := FormatScoreBreakdown(res[0])
	if !strings.Contains(bdStr, "meta=") {
		t.Errorf("FormatScoreBreakdown(%q) = %q, want substring 'meta='", res[0].Name, bdStr)
	}
}

// Regression: a local overlay conf with fewer TAGS must not hide upstream
// catalog tags from search (e.g. fcitx5-ngosen not found by "input").
func TestLocalOverlayKeepsUpstreamTagsSearchable(t *testing.T) {
	root := t.TempDir()
	upstream := filepath.Join(root, "upstream")
	local := filepath.Join(root, "local")
	if err := os.MkdirAll(filepath.Join(upstream, "catalog", "void"), 0o755); err != nil {
		t.Fatal(err)
	}
	tsv := "name\tdesc\tguide\tversion\ttags\tconf_relpath\tlong_desc\n" +
		"fcitx5-ngosen\tNgosen\t\t1.0_1\tpnix,input,vi,vietnamese,fcitx5,ime,desktop\tcached_profiles/void/fcitx5-ngosen/fcitx5-ngosen.conf\t\n"
	if err := os.WriteFile(filepath.Join(upstream, "catalog", "void", "void-profiles.tsv"), []byte(tsv), 0o644); err != nil {
		t.Fatal(err)
	}
	dir := filepath.Join(local, "cached_profiles", "void", "fcitx5-ngosen")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	conf := "NAME=fcitx5-ngosen\nDESC=\"Local\"\nTAGS=\"pnix\"\n"
	if err := os.WriteFile(filepath.Join(dir, "fcitx5-ngosen.conf"), []byte(conf), 0o644); err != nil {
		t.Fatal(err)
	}
	entries, err := profile.Discover(profile.DiscoverOptions{
		Distro: "void", ProfilesRoot: upstream, LocalRoot: local, SourceFilter: "available",
	})
	if err != nil {
		t.Fatal(err)
	}
	for _, q := range []string{"input", "vietnamese", "ime", "#input", "input vi"} {
		res := Run(Options{Query: q, Distro: "void", Scope: "profile", Profiles: entries})
		found := false
		for _, r := range res {
			if r.Name == "fcitx5-ngosen" {
				found = true
			}
		}
		if !found {
			t.Errorf("query %q did not match local fcitx5-ngosen (tags lost); results=%d", q, len(res))
		}
	}
}

// Module 193: verify real keyword-map.tsv phrase reachability, 4-word phrases,
// token-hijack prevention, and plural expansion.
func TestKeywordMapNormalizedRules(t *testing.T) {
	kmPath := filepath.Join("..", "..", "..", "..", "pnix-profiles", "catalog", "keyword-map.tsv")
	if _, err := os.Stat(kmPath); err != nil {
		t.Skipf("sibling pnix-profiles keyword-map.tsv not present: %v", err)
	}
	km, err := catalog.LoadKeywordMap(kmPath)
	if err != nil {
		t.Fatalf("LoadKeywordMap: %v", err)
	}

	// B1: every phrase in keyword-map.tsv expands cleanly (no window cutoff).
	for _, r := range km.Rules {
		groups := ParseQuery(r.Phrase, km)
		if len(groups) == 0 || !groups[0].IsExpanded {
			t.Errorf("phrase %q did not expand (got %+v)", r.Phrase, groups)
		}
	}

	hasTag := func(groups []TermGroup, tag string) bool {
		for _, g := range groups {
			for _, term := range g.Terms {
				if term.TagOnly && term.Value == tag {
					return true
				}
			}
		}
		return false
	}

	// B2: 4-word phrases work natively via MaxPhraseWords().
	if g := ParseQuery("quản lý mật khẩu", km); !hasTag(g, "password") {
		t.Errorf("quản lý mật khẩu should expand to #password, got %+v", g)
	}
	if g := ParseQuery("thu muc gan day", km); !hasTag(g, "file") || hasTag(g, "mail") {
		t.Errorf("thu muc gan day should expand to #file without #mail, got %+v", g)
	}

	// B3: no token hijacking on multi-word VN queries.
	for _, tc := range []struct {
		query  string
		forbid string
	}{
		{"thu muc", "mail"},
		{"hình nền", "archive"},
		{"tieng anh", "image"},
	} {
		if g := ParseQuery(tc.query, km); hasTag(g, tc.forbid) {
			t.Errorf("query %q hijacked into #%s: %+v", tc.query, tc.forbid, g)
		}
	}

	// B4: plural "notes" expands to both #note and #knowledge.
	gNotes := ParseQuery("notes", km)
	if !hasTag(gNotes, "note") || !hasTag(gNotes, "knowledge") {
		t.Errorf("notes should expand to #note and #knowledge, got %+v", gNotes)
	}
}
