// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package catalog

import (
	"bufio"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"unicode"
)

const (
	pkgTSVHeader        = "pkg\tdesc\trepo_id\ttags\trepo_url\tlong_desc"
	keywordMapTSVHeader = "phrase\texpand"
	scannerMaxBuf       = 256 * 1024
)

// PkgRow is a unified row from <distro>-official.tsv or <distro>-community.tsv.
type PkgRow struct {
	Package  string
	Desc     string
	RepoID   string
	Tags     []string
	RepoURL  string
	LongDesc string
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
	Packages  []PkgRow
	Community []PkgRow
	Repos     map[string]CommunityRepo
}

// KeywordRule is a row from keyword-map.tsv (phrase\texpand).
type KeywordRule struct {
	Phrase string
	Expand string
	Terms  []string // flat parsed terms for M180 bridge (split on ',' and '+', strip '#')
}

// KeywordMap expands queries via keyword-map.tsv.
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

// cut6 splits a TSV line into exactly 6 columns using strings.Cut (no CSV quoting).
func cut6(line string) ([6]string, bool) {
	var cols [6]string
	rest := line
	for i := 0; i < 5; i++ {
		c, after, ok := strings.Cut(rest, "\t")
		if !ok {
			return cols, false
		}
		cols[i] = c
		rest = after
	}
	if strings.Contains(rest, "\t") {
		return cols, false
	}
	cols[5] = rest
	return cols, true
}

func parseTags(raw string) []string {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return nil
	}
	var out []string
	for _, part := range strings.Split(raw, ",") {
		p := strings.TrimSpace(part)
		if p != "" {
			out = append(out, p)
		}
	}
	return out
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
		mainFile = filepath.Join(profilesRoot, "catalog", distro+"-official.tsv")
	}
	if mainFile != "" {
		pkgs, err := loadPkgTSV(mainFile)
		if err != nil {
			if !errors.Is(err, os.ErrNotExist) {
				return nil, err
			}
		} else {
			cat.Packages = pkgs
		}
	}

	if profilesRoot != "" {
		commFile := filepath.Join(profilesRoot, "catalog", distro+"-community.tsv")
		pkgs, err := loadPkgTSV(commFile)
		if err != nil {
			if !errors.Is(err, os.ErrNotExist) {
				return nil, err
			}
		} else {
			cat.Community = pkgs
		}
		reposFile := filepath.Join(profilesRoot, "catalog", distro+"-community-repos.tsv")
		if repos, err := loadCommunityRepos(reposFile); err == nil {
			cat.Repos = repos
		}
	}

	return cat, nil
}

// loadPkgTSV loads a 6-column package catalog TSV (official or community).
func loadPkgTSV(path string) ([]PkgRow, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()

	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 0, 64*1024), scannerMaxBuf)

	if !sc.Scan() {
		if err := sc.Err(); err != nil {
			return nil, fmt.Errorf("read %s: %w", path, err)
		}
		return nil, fmt.Errorf("invalid header in %s (empty file, expected %q); run pnix-update to sync catalog schema", path, pkgTSVHeader)
	}
	header := strings.TrimRight(sc.Text(), "\r")
	if header != pkgTSVHeader {
		return nil, fmt.Errorf("invalid header in %s (got %q, expected %q); run pnix-update to sync catalog schema", path, header, pkgTSVHeader)
	}

	var out []PkgRow
	lineNo := 1
	for sc.Scan() {
		lineNo++
		line := strings.TrimRight(sc.Text(), "\r")
		if strings.TrimSpace(line) == "" {
			continue
		}
		cols, ok := cut6(line)
		if !ok {
			return nil, fmt.Errorf("invalid column count in %s:%d (expected 6); run pnix-update to sync catalog schema", path, lineNo)
		}
		out = append(out, PkgRow{
			Package:  cols[0],
			Desc:     cols[1],
			RepoID:   cols[2],
			Tags:     parseTags(cols[3]),
			RepoURL:  cols[4],
			LongDesc: cols[5],
		})
	}
	if err := sc.Err(); err != nil {
		return nil, fmt.Errorf("scan %s: %w", path, err)
	}
	return out, nil
}

func loadCommunityRepos(path string) (map[string]CommunityRepo, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	out := make(map[string]CommunityRepo)
	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 0, 64*1024), scannerMaxBuf)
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

// parseExpandFlat splits a v2 expand expression on ',' and '+' and strips leading '#' (M180 bridge).
func parseExpandFlat(expand string) []string {
	parts := strings.FieldsFunc(expand, func(r rune) bool {
		return r == ',' || r == '+'
	})
	seen := make(map[string]bool, len(parts))
	var out []string
	for _, p := range parts {
		p = strings.TrimSpace(p)
		p = strings.TrimPrefix(p, "#")
		p = strings.TrimSpace(p)
		if p == "" || seen[p] {
			continue
		}
		seen[p] = true
		out = append(out, p)
	}
	return out
}

// LoadKeywordMap reads catalog/keyword-map.tsv (2-column phrase\texpand schema).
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
	sc.Buffer(make([]byte, 0, 64*1024), scannerMaxBuf)

	if !sc.Scan() {
		if err := sc.Err(); err != nil {
			return nil, fmt.Errorf("read %s: %w", path, err)
		}
		return nil, fmt.Errorf("invalid header in %s (empty file, expected %q); run pnix-update to sync catalog schema", path, keywordMapTSVHeader)
	}
	header := strings.TrimRight(sc.Text(), "\r")
	if header != keywordMapTSVHeader {
		return nil, fmt.Errorf("invalid header in %s (got %q, expected %q); run pnix-update to sync catalog schema", path, header, keywordMapTSVHeader)
	}

	lineNo := 1
	for sc.Scan() {
		lineNo++
		line := strings.TrimRight(sc.Text(), "\r")
		if strings.TrimSpace(line) == "" {
			continue
		}
		phrase, expand, ok := strings.Cut(line, "\t")
		if !ok || strings.Contains(expand, "\t") {
			return nil, fmt.Errorf("invalid column count in %s:%d (expected 2); run pnix-update to sync catalog schema", path, lineNo)
		}
		km.Rules = append(km.Rules, KeywordRule{
			Phrase: Normalize(phrase),
			Expand: strings.TrimSpace(expand),
			Terms:  parseExpandFlat(expand),
		})
	}
	if err := sc.Err(); err != nil {
		return nil, fmt.Errorf("scan %s: %w", path, err)
	}
	return km, nil
}

// Expand returns deduplicated expanded terms matching the normalized query.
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
		if r.Phrase == "" {
			continue
		}
		if norm == r.Phrase || strings.Contains(padded, " "+r.Phrase+" ") {
			for _, kw := range r.Terms {
				if !seen[kw] {
					seen[kw] = true
					out = append(out, kw)
				}
			}
		}
	}
	return out
}
