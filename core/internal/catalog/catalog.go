// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package catalog

import (
	"bufio"
	"os"
	"path/filepath"
	"strings"
	"unicode"
)

// CatalogPkg is a row from <distro>-catalog.tsv.
type CatalogPkg struct {
	Keywords string
	Package  string
	Desc     string
	Tags     string
	Profiles string
	Note     string
}

// CommunityPkg is a row from <distro>-community-catalog.tsv.
type CommunityPkg struct {
	Package  string
	RepoID   string
	RepoURL  string
	Desc     string
	LongDesc string
	Tags     string
}

// CommunityRepo is a row from <distro>-community-repos.tsv.
type CommunityRepo struct {
	RepoID     string
	URL        string
	CRCProfile string
	Arch       string
	Notes      string
}

// Catalog holds official catalog, community catalog, and community repos.
type Catalog struct {
	Packages  []CatalogPkg
	Community []CommunityPkg
	Repos     map[string]CommunityRepo
}

// KeywordRule is a row from keyword-map.tsv.
type KeywordRule struct {
	Lang       string
	Term       string
	EnKeywords []string
	Note       string
}

// KeywordMap expands non-English queries to English keywords.
type KeywordMap struct {
	Rules []KeywordRule
}

var diacriticReplacer = strings.NewReplacer(
	"à", "a", "á", "a", "ả", "a", "ã", "a", "ạ", "a", "ă", "a", "ằ", "a", "ắ", "a", "ẳ", "a", "ẵ", "a", "ặ", "a",
	"â", "a", "ầ", "a", "ấ", "a", "ẩ", "a", "ẫ", "a", "ậ", "a",
	"è", "e", "é", "e", "ẻ", "e", "ẽ", "e", "ẹ", "e", "ê", "e", "ề", "e", "ế", "e", "ể", "e", "ễ", "e", "ệ", "e",
	"ì", "i", "í", "i", "ỉ", "i", "ĩ", "i", "ị", "i",
	"ò", "o", "ó", "o", "ỏ", "o", "õ", "o", "ọ", "o", "ô", "o", "ồ", "o", "ố", "o", "ổ", "o", "ỗ", "o", "ộ", "o",
	"ơ", "o", "ờ", "o", "ớ", "o", "ở", "o", "ỡ", "o", "ợ", "o",
	"ù", "u", "ú", "u", "ủ", "u", "ũ", "u", "ụ", "u", "ư", "u", "ừ", "u", "ứ", "u", "ử", "u", "ữ", "u", "ự", "u",
	"ỳ", "y", "ý", "y", "ỷ", "y", "ỹ", "y", "ỵ", "y",
	"đ", "d",
	"À", "a", "Á", "a", "Ả", "a", "Ã", "a", "Ạ", "a", "Ă", "a", "Ằ", "a", "Ắ", "a", "Ẳ", "a", "Ẵ", "a", "Ặ", "a",
	"Â", "a", "Ầ", "a", "Ấ", "a", "Ẩ", "a", "Ẫ", "a", "Ậ", "a",
	"È", "e", "É", "e", "Ẻ", "e", "Ẽ", "e", "Ẹ", "e", "Ê", "e", "Ề", "e", "Ế", "e", "Ể", "e", "Ễ", "e", "Ệ", "e",
	"Ì", "i", "Í", "i", "Ỉ", "i", "Ĩ", "i", "Ị", "i",
	"Ò", "o", "Ó", "o", "Ỏ", "o", "Õ", "o", "Ọ", "o", "Ô", "o", "Ồ", "o", "Ố", "o", "Ổ", "o", "Ỗ", "o", "Ộ", "o",
	"Ơ", "o", "Ờ", "o", "Ớ", "o", "Ở", "o", "Ỡ", "o", "Ợ", "o",
	"Ù", "u", "Ú", "u", "Ủ", "u", "Ũ", "u", "Ụ", "u", "Ư", "u", "Ừ", "u", "Ứ", "u", "Ử", "u", "Ữ", "u", "Ự", "u",
	"Ỳ", "y", "Ý", "y", "Ỷ", "y", "Ỹ", "y", "Ỵ", "y",
	"Đ", "d",
	"ç", "c", "Ç", "c", "ñ", "n", "Ñ", "n", "ü", "u", "Ü", "u", "ö", "o", "Ö", "o", "ä", "a", "Ä", "a",
	"å", "a", "Å", "a", "ø", "o", "Ø", "o", "æ", "ae", "Æ", "ae", "œ", "oe", "Œ", "oe", "ß", "ss",
)

// Normalize folds Vietnamese/Latin diacritics, lowercases, replaces punctuation with spaces.
func Normalize(text string) string {
	s := diacriticReplacer.Replace(text)
	s = strings.ToLower(s)
	var b strings.Builder
	b.Grow(len(s))
	lastSpace := true
	for _, r := range s {
		if unicode.IsSpace(r) || (unicode.IsPunct(r) && r != '-') || unicode.IsSymbol(r) {
			if !lastSpace {
				b.WriteByte(' ')
				lastSpace = true
			}
			continue
		}
		b.WriteRune(r)
		lastSpace = false
	}
	return strings.TrimSpace(b.String())
}

// Load reads official catalog, optional community catalog, and optional community repos.
func Load(profilesRoot, distro, explicitCatalogFile string) (*Catalog, error) {
	if distro == "" {
		distro = "void"
	}
	cat := &Catalog{
		Repos: make(map[string]CommunityRepo),
	}

	mainFile := explicitCatalogFile
	if mainFile == "" && profilesRoot != "" {
		mainFile = filepath.Join(profilesRoot, "catalog", distro+"-catalog.tsv")
	}
	if mainFile != "" {
		if pkgs, err := loadMainCatalog(mainFile); err == nil {
			cat.Packages = pkgs
		}
	}

	if profilesRoot != "" {
		commFile := filepath.Join(profilesRoot, "catalog", distro+"-community-catalog.tsv")
		if pkgs, err := loadCommunityCatalog(commFile); err == nil {
			cat.Community = pkgs
		}
		reposFile := filepath.Join(profilesRoot, "catalog", distro+"-community-repos.tsv")
		if repos, err := loadCommunityRepos(reposFile); err == nil {
			cat.Repos = repos
		}
	}

	return cat, nil
}

func loadMainCatalog(path string) ([]CatalogPkg, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	var out []CatalogPkg
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		line := strings.TrimRight(sc.Text(), "\r")
		if strings.TrimSpace(line) == "" || strings.HasPrefix(strings.TrimSpace(line), "#") {
			continue
		}
		cols := strings.Split(line, "\t")
		if len(cols) < 6 {
			continue
		}
		tags := cols[3]
		if tags == "" {
			tags = "-"
		}
		profs := cols[4]
		if profs == "" {
			profs = "-"
		}
		note := cols[5]
		if note == "" {
			note = "-"
		}
		out = append(out, CatalogPkg{
			Keywords: cols[0],
			Package:  cols[1],
			Desc:     cols[2],
			Tags:     tags,
			Profiles: profs,
			Note:     note,
		})
	}
	return out, sc.Err()
}

func loadCommunityCatalog(path string) ([]CommunityPkg, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	var out []CommunityPkg
	sc := bufio.NewScanner(f)
	first := true
	for sc.Scan() {
		line := strings.TrimRight(sc.Text(), "\r")
		trimmed := strings.TrimSpace(line)
		if trimmed == "" || strings.HasPrefix(trimmed, "#") {
			continue
		}
		cols := strings.Split(line, "\t")
		if first && len(cols) >= 2 && cols[0] == "pkg" && cols[1] == "repo_id" {
			first = false
			continue
		}
		first = false
		if len(cols) < 6 {
			continue
		}
		out = append(out, CommunityPkg{
			Package:  cols[0],
			RepoID:   cols[1],
			RepoURL:  cols[2],
			Desc:     cols[3],
			LongDesc: cols[4],
			Tags:     cols[5],
		})
	}
	return out, sc.Err()
}

func loadCommunityRepos(path string) (map[string]CommunityRepo, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	out := make(map[string]CommunityRepo)
	sc := bufio.NewScanner(f)
	first := true
	for sc.Scan() {
		line := strings.TrimRight(sc.Text(), "\r")
		trimmed := strings.TrimSpace(line)
		if trimmed == "" || strings.HasPrefix(trimmed, "#") {
			continue
		}
		cols := strings.Split(line, "\t")
		if first && len(cols) >= 2 && cols[0] == "repo_id" && cols[1] == "repo_url" {
			first = false
			continue
		}
		first = false
		if len(cols) < 5 {
			continue
		}
		out[cols[0]] = CommunityRepo{
			RepoID:     cols[0],
			URL:        cols[1],
			CRCProfile: cols[2],
			Arch:       cols[3],
			Notes:      cols[4],
		}
	}
	return out, sc.Err()
}

// LoadKeywordMap reads catalog/keyword-map.tsv.
func LoadKeywordMap(path string) (*KeywordMap, error) {
	km := &KeywordMap{}
	if path == "" {
		return km, nil
	}
	f, err := os.Open(path)
	if err != nil {
		return km, err
	}
	defer f.Close()
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		line := strings.TrimRight(sc.Text(), "\r")
		trimmed := strings.TrimSpace(line)
		if trimmed == "" || strings.HasPrefix(trimmed, "#") {
			continue
		}
		cols := strings.Split(line, "\t")
		if len(cols) < 3 {
			continue
		}
		var kws []string
		for _, k := range strings.Split(cols[2], ",") {
			k = strings.TrimSpace(k)
			if k != "" {
				kws = append(kws, k)
			}
		}
		note := "-"
		if len(cols) >= 4 {
			note = cols[3]
		}
		km.Rules = append(km.Rules, KeywordRule{
			Lang:       strings.TrimSpace(cols[0]),
			Term:       Normalize(cols[1]),
			EnKeywords: kws,
			Note:       note,
		})
	}
	return km, sc.Err()
}

// Expand returns deduplicated English keywords matching the normalized query.
func (km *KeywordMap) Expand(query string) []string {
	if km == nil {
		return nil
	}
	norm := Normalize(query)
	if norm == "" {
		return nil
	}
	seen := make(map[string]bool)
	var out []string
	padded := " " + norm + " "
	for _, r := range km.Rules {
		if r.Term == "" {
			continue
		}
		if norm == r.Term || strings.Contains(padded, " "+r.Term+" ") {
			for _, kw := range r.EnKeywords {
				if !seen[kw] {
					seen[kw] = true
					out = append(out, kw)
				}
			}
		}
	}
	return out
}
