// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package catalog

import (
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
)

func TestLoadPkgTSVUnifiedSchema(t *testing.T) {
	dir := t.TempDir()
	catDir := filepath.Join(dir, "catalog", "void")
	if err := os.MkdirAll(catDir, 0o755); err != nil {
		t.Fatal(err)
	}

	// 4-row fixture from discussions/046 + embedded quotes + empty optional columns.
	officialTSV := "name\trepo_id\tdesc\tnote\ttags\trepo_url\tlong_desc\n" +
		"libreoffice\tvoid\tProductivity suite compatible with \"Microsoft Office\"\t\toffice,doc\t\tFull-featured open-source office suite - Writer, Calc, Impress.\n" +
		"onlyoffice-bin\tvoid\tModern office suite for text documents, spreadsheets, and presentations\t\toffice,doc\t\tDesktop editors with high compatibility for DOCX, XLSX, and PPTX formats.\n" +
		"wps-office\tvoid\tWPS Office suite for documents, spreadsheets, and presentations\t\toffice,doc\t\tLightweight office productivity suite with a familiar ribbon interface.\n" +
		"fcitx5-unikey\tvoid\tUnikey Vietnamese input method engine for Fcitx5\tVietnamese IME\tinput,vi\t\tProvides Telex, VNI, and VIQR Vietnamese typing methods under Fcitx5.\n" +
		"bare-pkg\tvoid\tPackage with empty optional fields\t\t\t\t\n"

	commTSV := "name\trepo_id\tdesc\tnote\ttags\trepo_url\tlong_desc\n" +
		"Bottles\tosowoso\tRun \"Windows\" software and games on Linux\t\tosowoso\thttps://repo.osowoso.org/x86_64\t\n" +
		"librewolf\tlibrewolf\tPrivacy browser\tFirefox fork\tbrowser,librewolf\thttps://example.org/lw\tFork of Firefox - privacy focused\n"

	reposTSV := "repo_id\trepo_url\tcrc_profile\tarch\tnotes\n" +
		"osowoso\thttps://repo.osowoso.org/x86_64\t\tx86_64\toSoWoSo repo\n"

	if err := os.WriteFile(filepath.Join(catDir, "void-official.tsv"), []byte(officialTSV), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(catDir, "void-community.tsv"), []byte(commTSV), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(catDir, "void-community-repos.tsv"), []byte(reposTSV), 0o644); err != nil {
		t.Fatal(err)
	}

	c, err := Load(dir, "void", "")
	if err != nil {
		t.Fatalf("Load failed: %v", err)
	}
	if len(c.Packages) != 5 {
		t.Fatalf("len(Packages) = %d, want 5", len(c.Packages))
	}
	if c.Packages[0].Package != "libreoffice" || !strings.Contains(c.Packages[0].Desc, `"Microsoft Office"`) {
		t.Errorf("Packages[0] = %+v", c.Packages[0])
	}
	if !slices.Equal(c.Packages[0].Tags, []string{"office", "doc"}) {
		t.Errorf("Packages[0].Tags = %v, want [office doc]", c.Packages[0].Tags)
	}
	if c.Packages[0].RepoURL != "" {
		t.Errorf("Packages[0].RepoURL = %q, want empty", c.Packages[0].RepoURL)
	}
	// Empty optional columns: tags must be empty slice (no "-").
	bare := c.Packages[4]
	if bare.Package != "bare-pkg" || len(bare.Tags) != 0 || bare.RepoURL != "" || bare.LongDesc != "" {
		t.Errorf("bare-pkg = %+v, want empty Tags/RepoURL/LongDesc", bare)
	}

	if len(c.Community) != 2 || c.Community[0].Package != "Bottles" {
		t.Errorf("Community = %+v", c.Community)
	}
	if !strings.Contains(c.Community[0].Desc, `"Windows"`) || c.Community[0].LongDesc != "" {
		t.Errorf("Community[0] = %+v", c.Community[0])
	}
	if !slices.Equal(c.Community[1].Tags, []string{"browser", "librewolf"}) {
		t.Errorf("Community[1].Tags = %v, want [browser librewolf]", c.Community[1].Tags)
	}
	if len(c.Repos) != 1 || c.Repos["osowoso"].URL != "https://repo.osowoso.org/x86_64" {
		t.Errorf("Repos = %+v", c.Repos)
	}
}

func TestLoadPkgTSVBadHeaderFailFast(t *testing.T) {
	cases := []struct {
		name    string
		content string
	}{
		{
			name:    "old official schema with hash header",
			content: "# keywords\tpackage\tdesc\ttags\tprofiles\tnote\npdf\tzathura\tPDF viewer\tpdf\t-\t-\n",
		},
		{
			name:    "old community column order",
			content: "pkg\trepo_id\trepo_url\tdesc\tlong_desc\ttags\nBottles\tosowoso\thttps://example.org\tDesc\t-\tosowoso\n",
		},
		{
			name:    "missing header",
			content: "zathura\tPDF viewer\tvoid\tpdf\t\t\n",
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			dir := t.TempDir()
			catDir := filepath.Join(dir, "catalog", "void")
			if err := os.MkdirAll(catDir, 0o755); err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(filepath.Join(catDir, "void-official.tsv"), []byte(tc.content), 0o644); err != nil {
				t.Fatal(err)
			}
			_, err := Load(dir, "void", "")
			if err == nil {
				t.Fatalf("expected fail-fast error for %s, got nil", tc.name)
			}
			if !strings.Contains(err.Error(), "pnix-update") {
				t.Errorf("error %q should mention pnix-update", err.Error())
			}
		})
	}
}

func TestLoadMissingCommunityNoError(t *testing.T) {
	dir := t.TempDir()
	catDir := filepath.Join(dir, "catalog", "void")
	if err := os.MkdirAll(catDir, 0o755); err != nil {
		t.Fatal(err)
	}
	mainTSV := "name\trepo_id\tdesc\tnote\ttags\trepo_url\tlong_desc\n" +
		"zathura\tvoid\tPDF viewer\t\tpdf\t\t\n"
	if err := os.WriteFile(filepath.Join(catDir, "void-official.tsv"), []byte(mainTSV), 0o644); err != nil {
		t.Fatal(err)
	}

	c, err := Load(dir, "void", "")
	if err != nil {
		t.Fatalf("Load should succeed when community files are missing: %v", err)
	}
	if len(c.Packages) != 1 || len(c.Community) != 0 {
		t.Errorf("unexpected counts: pkg=%d comm=%d", len(c.Packages), len(c.Community))
	}
}

func TestKeywordMapNewSchema(t *testing.T) {
	if got := Normalize("Gõ Tiếng Việt!"); got != "go tieng viet" {
		t.Errorf("Normalize = %q, want %q", got, "go tieng viet")
	}
	dir := t.TempDir()
	mapFile := filepath.Join(dir, "keyword-map.tsv")
	content := "phrase\texpand\n" +
		"go tieng viet\t#input,ime,fcitx5,ibus + #vi,vietnamese\n" +
		"soan thao\t#office,#doc,libreoffice,onlyoffice,wps,writer\n"
	if err := os.WriteFile(mapFile, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
	km, err := LoadKeywordMap(mapFile)
	if err != nil {
		t.Fatalf("LoadKeywordMap failed: %v", err)
	}
	exp, ok := km.Lookup("go tieng viet")
	if !ok || exp != "#input,ime,fcitx5,ibus + #vi,vietnamese" {
		t.Errorf("Lookup(go tieng viet) = (%q, %v)", exp, ok)
	}
	exp2, ok2 := km.Lookup("soan thao")
	if !ok2 || exp2 != "#office,#doc,libreoffice,onlyoffice,wps,writer" {
		t.Errorf("Lookup(soan thao) = (%q, %v)", exp2, ok2)
	}
	if km.MaxPhraseWords() != 3 {
		t.Errorf("MaxPhraseWords() = %d, want 3", km.MaxPhraseWords())
	}

	// Bad header must fail fast with pnix-update hint.
	badFile := filepath.Join(dir, "bad-map.tsv")
	if err := os.WriteFile(badFile, []byte("# lang\tterm\ten_keywords\tnote\nvi\tvan ban\tdocument\t-\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := LoadKeywordMap(badFile); err == nil || !strings.Contains(err.Error(), "pnix-update") {
		t.Errorf("expected fail-fast error with pnix-update, got: %v", err)
	}
}

func TestFoldVI(t *testing.T) {
	cases := []struct {
		in   string
		want string
	}{
		{"", ""},
		{"libreoffice", "libreoffice"},
		{"fcitx5-unikey", "fcitx5-unikey"},
		{"#vi", "#vi"},
		{"LibreOffice", "libreoffice"},
		{"Word/Excel", "word/excel"},
		{"Gõ Tiếng Việt", "go tieng viet"},
		{"Đọc Sách Điện Tử", "doc sach dien tu"},
		{"đồng bộ hóa", "dong bo hoa"},
		{"ÀÁẢÃẠĂẰẮẲẴẶÂẦẤẨẪẬ", "aaaaaaaaaaaaaaaaa"},
		{"àáảãạăằắẳẵặâầấẩẫậ", "aaaaaaaaaaaaaaaaa"},
		{"ÈÉẺẼẸÊỀẾỂỄỆ", "eeeeeeeeeee"},
		{"èéẻẽẹêềếểễệ", "eeeeeeeeeee"},
		{"ÌÍỈĨỊìíỉĩị", "iiiiiiiiii"},
		{"ÒÓỎÕỌÔỒỐỔỖỘƠỜỚỞỠỢ", "ooooooooooooooooo"},
		{"òóỏõọôồốổỗộơờớởỡợ", "ooooooooooooooooo"},
		{"ÙÚỦŨỤƯỪỨỬỮỰ", "uuuuuuuuuuu"},
		{"ùúủũụưừứửữự", "uuuuuuuuuuu"},
		{"ỲÝỶỸỴỳýỷỹỵ", "yyyyyyyyyy"},
		{"Đđ", "dd"},
		{"Bộ văn phòng giao diện hiện đại", "bo van phong giao dien hien dai"},
	}

	for _, tc := range cases {
		if got := FoldVI(tc.in); got != tc.want {
			t.Errorf("FoldVI(%q) = %q, want %q", tc.in, got, tc.want)
		}
	}

	// ASCII lowercase fast-path must perform 0 allocations.
	asciiLower := "fcitx5-unikey"
	allocs := testing.AllocsPerRun(100, func() {
		if got := FoldVI(asciiLower); got != asciiLower {
			t.Fatalf("unexpected result %q", got)
		}
	})
	if allocs != 0 {
		t.Errorf("FoldVI(%q) allocs = %v, want 0", asciiLower, allocs)
	}
}

func TestLoadDescOverlay(t *testing.T) {
	dir := t.TempDir()

	// Missing file must return empty map with nil error.
	empty, err := LoadDescOverlay(dir, "vi", "void")
	if err != nil {
		t.Fatalf("LoadDescOverlay(missing) error = %v, want nil", err)
	}
	if got := empty.Get("void", "libreoffice"); got != "" {
		t.Errorf("missing overlay Get = %q, want empty", got)
	}

	// Valid overlay file with (scope, name) keying.
	langDir := filepath.Join(dir, "catalog", "void", "lang", "vi")
	if err := os.MkdirAll(langDir, 0o755); err != nil {
		t.Fatal(err)
	}
	tsv := "scope\trepo_id\tname\tdesc_overlay\tnote_overlay\n" +
		"void\t\tlibreoffice\tBộ văn phòng đầy đủ, tương thích Word/Excel\tGhi chú VI\n" +
		"community\tosowoso\tfcitx5-lotus\tBộ gõ Lotus (osowoso)\t\n" +
		"community\tbrgvos\tfcitx5-lotus\tBộ gõ Lotus (brgvos)\t\n" +
		"community\t\tgeneric-comm\tGói community chung\t\n" +
		"community\tosowoso\tonly-osowoso\tChỉ có ở osowoso\t\n" +
		"void\tvoid\tofficial-only\tBản official fallback\t\n"
	if err := os.WriteFile(filepath.Join(langDir, "void-overlay.tsv"), []byte(tsv), 0o644); err != nil {
		t.Fatal(err)
	}

	ov, err := LoadDescOverlay(dir, "vi", "void")
	if err != nil {
		t.Fatalf("LoadDescOverlay() error = %v", err)
	}
	if got := ov.Lookup("void", "void", "void", "libreoffice"); got.DescOverlay != "Bộ văn phòng đầy đủ, tương thích Word/Excel" || got.NoteOverlay != "Ghi chú VI" {
		t.Errorf("Lookup(void, libreoffice) = %+v", got)
	}
	// 1. Exact repo match
	if got := ov.Lookup("void", "community", "brgvos", "fcitx5-lotus").DescOverlay; got != "Bộ gõ Lotus (brgvos)" {
		t.Errorf("exact repo match = %q", got)
	}
	// 2. Generic (community, "", name)
	if got := ov.Lookup("void", "community", "other", "generic-comm").DescOverlay; got != "Gói community chung" {
		t.Errorf("generic community match = %q", got)
	}
	// 3. Any community repo (first seen when multiple exist)
	if got := ov.Lookup("void", "community", "other", "fcitx5-lotus").DescOverlay; got != "Bộ gõ Lotus (osowoso)" {
		t.Errorf("first-seen community match = %q", got)
	}
	if got := ov.Lookup("void", "community", "other", "only-osowoso").DescOverlay; got != "Chỉ có ở osowoso" {
		t.Errorf("single community repo fallback = %q", got)
	}
	// 4. Fallback to official distro
	if got := ov.Lookup("void", "community", "other", "official-only").DescOverlay; got != "Bản official fallback" {
		t.Errorf("official fallback = %q", got)
	}
	// Missing language (e.g. en) must still return empty with nil error.
	enOv, err := LoadDescOverlay(dir, "en", "void")
	if err != nil {
		t.Fatalf("LoadDescOverlay(en) error = %v, want nil", err)
	}
	if got := enOv.Get("void", "libreoffice"); got != "" {
		t.Errorf("en overlay Get = %q, want empty", got)
	}
}
