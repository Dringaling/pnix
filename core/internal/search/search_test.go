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
	ov := catalog.DescOverlay{
		{Scope: "void", Name: "libreoffice"}:    "Bộ văn phòng đầy đủ, tương thích Word/Excel",
		{Scope: "void", Name: "onlyoffice-bin"}: "Bộ văn phòng giao diện hiện đại",
		{Scope: "void", Name: "wps-office"}:     "Bộ văn phòng WPS",
		{Scope: "void", Name: "fcitx5-unikey"}:  "Bộ gõ Unikey cho Fcitx5",
	}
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
	ov := catalog.DescOverlay{
		{Scope: "void", Name: "plain-tool"}: "fast compiler 5 overlay",
	}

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
	ov := catalog.DescOverlay{
		{Scope: "community", Name: "alpha-app"}: "Mô tả tiếng Việt đặc biệt",
	}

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
