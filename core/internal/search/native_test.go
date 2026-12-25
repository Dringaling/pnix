// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package search

import (
	"math"
	"strings"
	"testing"

	"pnix-core/internal/catalog"
)

func TestNormalizeNFCVI(t *testing.T) {
	// NFD decomposed forms -> NFC composed forms.
	cases := []struct {
		in   string
		want string
	}{
		{"a\u0309nh", "ảnh"},
		{"A\u0309nh", "ảnh"},
		{"ch\u0069\u0309nh su\u031b\u0309a a\u0309nh", "chỉnh sửa ảnh"},
		{"Đọc", "đọc"},
		{"ascii plain", "ascii plain"},
	}
	for _, tc := range cases {
		if got := NormalizeNFCVI(tc.in); got != tc.want {
			t.Errorf("NormalizeNFCVI(%q) = %q, want %q", tc.in, got, tc.want)
		}
	}
}

func TestNativeWordBoundaryAndNoFuzzy(t *testing.T) {
	nq := parseNativeQuery("ảnh")
	if b := matchNativeField("chỉnh sửa ảnh, video", nq, 30, 0.5, 1.0, true); b <= 0 {
		t.Fatalf("expected native token boost for 'chỉnh sửa ảnh', got %v", b)
	}
	if b := matchNativeField("cảnh báo mảnh vỡ", nq, 30, 0.5, 1.0, true); b != 0 {
		t.Fatalf("expected 0 boost for substring inside words ('cảnh báo mảnh vỡ'), got %v", b)
	}

	// No fuzzy on accented query: máy must NOT match mây or may.
	nqMay := parseNativeQuery("máy")
	if b := matchNativeField("đám mây và may mắn", nqMay, 30, 0.5, 1.0, true); b != 0 {
		t.Fatalf("expected 0 native boost for non-exact 'mây'/'may', got %v", b)
	}
}

func TestNativeThresholdsStopwordsAndPhrases(t *testing.T) {
	// 1-rune accented token must NOT activate native token boost.
	for _, q := range []string{"ổ", "ý", "ở"} {
		nq := parseNativeQuery(q)
		if len(nq.tokens) != 0 {
			t.Fatalf("expected 0 native tokens for 1-rune %q, got %v", q, nq.tokens)
		}
	}
	// 2-rune accented token MUST activate native token boost.
	for _, q := range []string{"vẽ", "gõ", "mã"} {
		nq := parseNativeQuery(q)
		if len(nq.tokens) != 1 {
			t.Fatalf("expected 1 native token for 2-rune %q, got %v", q, nq.tokens)
		}
	}
	// Pure ASCII query must NOT activate native token or phrase boost.
	for _, q := range []string{"anh", "ghi chu"} {
		nq := parseNativeQuery(q)
		if len(nq.tokens) != 0 || len(nq.phrase) != 0 {
			t.Fatalf("expected no native boost for ASCII %q, got %+v", q, nq)
		}
	}
	// Stopwords ignored at single-token tier.
	for _, q := range []string{"của", "không", "để", "và", "với"} {
		nq := parseNativeQuery(q)
		if len(nq.tokens) != 0 {
			t.Fatalf("expected stopword %q ignored, got %v", q, nq.tokens)
		}
	}
	// Multi-word phrases keep 1-rune words and stopwords.
	for _, q := range []string{"ổ cứng", "ý tưởng", "không dấu"} {
		nq := parseNativeQuery(q)
		if len(nq.phrase) != 2 {
			t.Fatalf("expected 2-word phrase for %q, got %+v", q, nq)
		}
		if b := matchNativeField("công cụ "+q+" nhanh", nq, 30, 0.5, 1.0, true); b <= 0 {
			t.Fatalf("expected phrase boost for %q, got %v", q, b)
		}
	}
}

func TestBM25SaturationValuesAndHierarchyInvariants(t *testing.T) {
	w := DefaultWeights()
	check := func(name string, got, want float64) {
		t.Helper()
		if math.Abs(got-want) > 0.15 {
			t.Fatalf("%s: got %.2f, want %.2f", name, got, want)
		}
	}
	// Verify exact BM25 table from Module 220 design.
	check("desc 1 ASCII", bm25Saturate(30, w.DescMax, w.DescK), 32.5)
	check("desc 1 native token", bm25Saturate(45, w.DescMax, w.DescK), 39.0)
	check("desc 1 native phrase", bm25Saturate(60, w.DescMax, w.DescK), 43.33)
	check("desc 3 native tokens", bm25Saturate(135, w.DescMax, w.DescK), 53.18)
	check("note 1 ASCII", bm25Saturate(12, w.NoteMax, w.NoteK), 9.38)
	check("note 1 native token", bm25Saturate(15, w.NoteMax, w.NoteK), 10.71)
	check("note 1 native phrase", bm25Saturate(18, w.NoteMax, w.NoteK), 11.84)
	check("note 3 native tokens", bm25Saturate(45, w.NoteMax, w.NoteK), 17.31)

	// Hard invariants:
	// 1. exact_pkg / #tag (100) > Max_desc (65) + Max_note (25) = 90.
	if float64(w.HashTagExact) <= w.DescMax+w.NoteMax {
		t.Fatalf("invariant 1 violated: #tag (%d) <= Max_desc+Max_note (%.1f)", w.HashTagExact, w.DescMax+w.NoteMax)
	}
	// 2. 1 desc ASCII (32.5) > Max_note (25.0) even with infinite note matches.
	if bm25Saturate(w.DescBase, w.DescMax, w.DescK) <= w.NoteMax {
		t.Fatalf("invariant 2 violated: desc ASCII <= Max_note")
	}

	// End-to-end ranking check:
	// desc phrase > desc native token > desc ASCII > note with 6 native tokens!
	cat := &catalog.Catalog{
		Packages: []catalog.PkgRow{
			{Package: "pkg-note-spam", RepoID: "void", Desc: "other"},
			{Package: "pkg-desc-ascii", RepoID: "void", Desc: "chinh sua anh co ban"},
			{Package: "pkg-desc-token", RepoID: "void", Desc: "chinh sua anh"},
			{Package: "pkg-desc-phrase", RepoID: "void", Desc: "chinh sua anh"},
		},
	}
	ov := catalog.NewDescOverlay()
	ov.Set("void", "void", "pkg-note-spam", catalog.OverlayEntry{
		NoteOverlay: "chỉnh sửa ảnh ảnh ảnh ảnh ảnh ảnh",
	})
	ov.Set("void", "void", "pkg-desc-ascii", catalog.OverlayEntry{
		DescOverlay: "chinh sua anh khong dau",
	})
	ov.Set("void", "void", "pkg-desc-token", catalog.OverlayEntry{
		DescOverlay: "công cụ sửa chữa cho ảnh",
	})
	ov.Set("void", "void", "pkg-desc-phrase", catalog.OverlayEntry{
		DescOverlay: "trình chỉnh sửa ảnh chuyên nghiệp",
	})

	res := Run(Options{
		Query:       "chỉnh sửa ảnh",
		Distro:      "void",
		Scope:       "void",
		Catalog:     cat,
		DescOverlay: ov,
	})
	if len(res) != 4 {
		t.Fatalf("expected 4 results, got %d", len(res))
	}
	wantOrder := []string{"pkg-desc-phrase", "pkg-desc-token", "pkg-desc-ascii", "pkg-note-spam"}
	for i, want := range wantOrder {
		if res[i].Name != want {
			t.Fatalf("rank[%d] = %s (score=%d), want %s (all: %+v)", i, res[i].Name, res[i].Score, want, res)
		}
	}
	// Verify --explain-score emits desc= and note= and no legacy diacritic=.
	explained := FormatScoreBreakdown(res[0])
	if !strings.Contains(explained, "desc=") || strings.Contains(explained, "diacritic=") {
		t.Fatalf("unexpected explain-score format: %s", explained)
	}
}
