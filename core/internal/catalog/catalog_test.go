// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package catalog

import (
	"os"
	"path/filepath"
	"testing"
)

func TestLoadCatalogAndCommunity(t *testing.T) {
	dir := t.TempDir()
	catDir := filepath.Join(dir, "catalog")
	if err := os.MkdirAll(catDir, 0o755); err != nil {
		t.Fatal(err)
	}

	mainTSV := "# keywords\tpackage\tdesc\ttags\tprofiles\tnote\n" +
		"gõ tiếng việt,unikey\tfcitx5-unikey\tBộ gõ Unikey\tinput,vi\tfcitx5-lotus\tcần logout\n"
	commTSV := "pkg\trepo_id\trepo_url\tdesc\tlong_desc\ttags\n" +
		"Bottles\tosowoso\thttps://repo.osowoso.org/x86_64\tRun Windows software\t-\tosowoso\n" +
		"librewolf\tlibrewolf\thttps://example.org/lw\tPrivacy browser\t-\tbrowser,librewolf\n"
	reposTSV := "repo_id\trepo_url\tcrc_profile\tarch\tnotes\n" +
		"osowoso\thttps://repo.osowoso.org/x86_64\t-\tx86_64\toSoWoSo repo\n"

	if err := os.WriteFile(filepath.Join(catDir, "void-catalog.tsv"), []byte(mainTSV), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(catDir, "void-community-catalog.tsv"), []byte(commTSV), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(catDir, "void-community-repos.tsv"), []byte(reposTSV), 0o644); err != nil {
		t.Fatal(err)
	}

	c, err := Load(dir, "void", "")
	if err != nil {
		t.Fatalf("Load failed: %v", err)
	}
	if len(c.Packages) != 1 || c.Packages[0].Package != "fcitx5-unikey" {
		t.Errorf("Packages = %+v", c.Packages)
	}
	if len(c.Community) != 2 || c.Community[0].Package != "Bottles" {
		t.Errorf("Community = %+v", c.Community)
	}
	if len(c.Repos) != 1 || c.Repos["osowoso"].URL != "https://repo.osowoso.org/x86_64" {
		t.Errorf("Repos = %+v", c.Repos)
	}
}

func TestLoadMissingCommunityNoError(t *testing.T) {
	dir := t.TempDir()
	catDir := filepath.Join(dir, "catalog")
	if err := os.MkdirAll(catDir, 0o755); err != nil {
		t.Fatal(err)
	}
	mainTSV := "pdf\tzathura\tPDF viewer\tpdf\t-\t-\n"
	if err := os.WriteFile(filepath.Join(catDir, "void-catalog.tsv"), []byte(mainTSV), 0o644); err != nil {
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

func TestKeywordNormalizeAndExpand(t *testing.T) {
	if got := Normalize("Gõ Tiếng Việt!"); got != "go tieng viet" {
		t.Errorf("Normalize = %q, want %q", got, "go tieng viet")
	}
	dir := t.TempDir()
	mapFile := filepath.Join(dir, "keyword-map.tsv")
	content := "# lang\tterm\ten_keywords\tnote\nvi\tgo tieng viet\tunikey\t-\n"
	if err := os.WriteFile(mapFile, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
	km, err := LoadKeywordMap(mapFile)
	if err != nil {
		t.Fatal(err)
	}
	terms := km.Expand("Gõ tiếng Việt")
	if len(terms) != 1 || terms[0] != "unikey" {
		t.Errorf("Expand = %v, want [unikey]", terms)
	}
}
