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
	pkgTSVHeader          = "pkg\tdesc\trepo_id\ttags\trepo_url\tlong_desc"
	keywordMapTSVHeader   = "phrase\texpand"
	descOverrideTSVHeader = "scope\tname\tdesc"
	scannerMaxBuf         = 256 * 1024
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

// DescOverlayKey uniquely identifies a localized description override by (scope, name).
type DescOverlayKey struct {
	Scope string
	Name  string
}

// DescOverlay maps (scope, name) to a localized description string without overwriting Entry.Desc.
type DescOverlay map[DescOverlayKey]string

// Get returns the localized description for (scope, name), or "" if absent.
func (d DescOverlay) Get(scope, name string) string {
	if len(d) == 0 {
		return ""
	}
	return d[DescOverlayKey{Scope: scope, Name: name}]
}

// KeywordRule is a row from keyword-map.tsv (phrase\texpand).
type KeywordRule struct {
	Phrase string
	Expand string
}

// KeywordMap stores phrase -> expand rules loaded from keyword-map.tsv.
type KeywordMap struct {
	Rules []KeywordRule
}

func foldRuneVI(r rune) (string, bool) {
	switch r {
	case 'à', 'á', 'ả', 'ã', 'ạ', 'ă', 'ằ', 'ắ', 'ẳ', 'ẵ', 'ặ', 'â', 'ầ', 'ấ', 'ẩ', 'ẫ', 'ậ',
		'À', 'Á', 'Ả', 'Ã', 'Ạ', 'Ă', 'Ằ', 'Ắ', 'Ẳ', 'Ẵ', 'Ặ', 'Â', 'Ầ', 'Ấ', 'Ẩ', 'Ẫ', 'Ậ',
		'ä', 'Ä', 'å', 'Å':
		return "a", true
	case 'è', 'é', 'ẻ', 'ẽ', 'ẹ', 'ê', 'ề', 'ế', 'ể', 'ễ', 'ệ',
		'È', 'É', 'Ẻ', 'Ẽ', 'Ẹ', 'Ê', 'Ề', 'Ế', 'Ể', 'Ễ', 'Ệ':
		return "e", true
	case 'ì', 'í', 'ỉ', 'ĩ', 'ị',
		'Ì', 'Í', 'Ỉ', 'Ĩ', 'Ị':
		return "i", true
	case 'ò', 'ó', 'ỏ', 'õ', 'ọ', 'ô', 'ồ', 'ố', 'ổ', 'ỗ', 'ộ', 'ơ', 'ờ', 'ớ', 'ở', 'ỡ', 'ợ',
		'Ò', 'Ó', 'Ỏ', 'Õ', 'Ọ', 'Ô', 'Ồ', 'Ố', 'Ổ', 'Ỗ', 'Ộ', 'Ơ', 'Ờ', 'Ớ', 'Ở', 'Ỡ', 'Ợ',
		'ö', 'Ö', 'ø', 'Ø':
		return "o", true
	case 'ù', 'ú', 'ủ', 'ũ', 'ụ', 'ư', 'ừ', 'ứ', 'ử', 'ữ', 'ự',
		'Ù', 'Ú', 'Ủ', 'Ũ', 'Ụ', 'Ư', 'Ừ', 'Ứ', 'Ử', 'Ữ', 'Ự',
		'ü', 'Ü':
		return "u", true
	case 'ỳ', 'ý', 'ỷ', 'ỹ', 'ỵ',
		'Ỳ', 'Ý', 'Ỷ', 'Ỹ', 'Ỵ':
		return "y", true
	case 'đ', 'Đ':
		return "d", true
	case 'ç', 'Ç':
		return "c", true
	case 'ñ', 'Ñ':
		return "n", true
	case 'æ', 'Æ':
		return "ae", true
	case 'œ', 'Œ':
		return "oe", true
	case 'ß':
		return "ss", true
	default:
		return "", false
	}
}

// FoldVI folds Vietnamese diacritics (including đ/Đ) and lowercases text in RAM for matching.
// ASCII fast-path: returns s unchanged with 0 allocations when all bytes are < 128 and not A-Z.
func FoldVI(s string) string {
	hasUpper := false
	hasNonASCII := false
	for i := 0; i < len(s); i++ {
		c := s[i]
		if c >= 0x80 {
			hasNonASCII = true
			break
		}
		if c >= 'A' && c <= 'Z' {
			hasUpper = true
		}
	}
	if !hasNonASCII {
		if !hasUpper {
			return s
		}
		buf := make([]byte, len(s))
		for i := 0; i < len(s); i++ {
			c := s[i]
			if c >= 'A' && c <= 'Z' {
				c += 'a' - 'A'
			}
			buf[i] = c
		}
		return string(buf)
	}

	var b strings.Builder
	b.Grow(len(s))
	for _, r := range s {
		if r < 0x80 {
			if r >= 'A' && r <= 'Z' {
				r += 'a' - 'A'
			}
			b.WriteByte(byte(r))
			continue
		}
		if mapped, ok := foldRuneVI(r); ok {
			b.WriteString(mapped)
			continue
		}
		b.WriteRune(unicode.ToLower(r))
	}
	return b.String()
}

// Normalize folds Vietnamese/Latin diacritics, lowercases, and replaces punctuation with spaces.
func Normalize(text string) string {
	s := FoldVI(text)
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
		mainFile = filepath.Join(profilesRoot, "catalog", distro, distro+"-official.tsv")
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
		commFile := filepath.Join(profilesRoot, "catalog", distro, distro+"-community.tsv")
		pkgs, err := loadPkgTSV(commFile)
		if err != nil {
			if !errors.Is(err, os.ErrNotExist) {
				return nil, err
			}
		} else {
			cat.Community = pkgs
		}
		reposFile := filepath.Join(profilesRoot, "catalog", distro, distro+"-community-repos.tsv")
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

// LoadDescOverlay loads optional catalog/<distro>/lang/<lang>/<distro>-desc-override.tsv keyed by (scope, name).
// A missing file is silently ignored and returns an empty map with nil error.
func LoadDescOverlay(profilesRoot, lang, distro string) (DescOverlay, error) {
	out := make(DescOverlay)
	if profilesRoot == "" || lang == "" {
		return out, nil
	}
	if distro == "" {
		distro = "void"
	}
	path := filepath.Join(profilesRoot, "catalog", distro, "lang", lang, distro+"-desc-override.tsv")
	f, err := os.Open(path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return out, nil
		}
		return nil, fmt.Errorf("open desc overlay %s: %w", path, err)
	}
	defer f.Close()

	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 0, 64*1024), scannerMaxBuf)

	if !sc.Scan() {
		if err := sc.Err(); err != nil {
			return nil, fmt.Errorf("read %s: %w", path, err)
		}
		return nil, fmt.Errorf("invalid header in %s (empty file, expected %q)", path, descOverrideTSVHeader)
	}
	header := strings.TrimRight(sc.Text(), "\r")
	if header != descOverrideTSVHeader {
		return nil, fmt.Errorf("invalid header in %s (got %q, expected %q)", path, header, descOverrideTSVHeader)
	}

	lineNo := 1
	for sc.Scan() {
		lineNo++
		line := strings.TrimRight(sc.Text(), "\r")
		if strings.TrimSpace(line) == "" {
			continue
		}
		scope, rest, ok := strings.Cut(line, "\t")
		if !ok {
			return nil, fmt.Errorf("invalid column count in %s:%d (expected 3)", path, lineNo)
		}
		name, desc, ok := strings.Cut(rest, "\t")
		if !ok || strings.Contains(desc, "\t") {
			return nil, fmt.Errorf("invalid column count in %s:%d (expected 3)", path, lineNo)
		}
		scope = strings.TrimSpace(scope)
		name = strings.TrimSpace(name)
		if scope == "" || name == "" {
			continue
		}
		out[DescOverlayKey{Scope: scope, Name: name}] = desc
	}
	if err := sc.Err(); err != nil {
		return nil, fmt.Errorf("scan %s: %w", path, err)
	}
	return out, nil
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
		normPhrase := strings.Join(strings.Fields(FoldVI(phrase)), " ")
		if normPhrase == "" {
			continue
		}
		km.Rules = append(km.Rules, KeywordRule{
			Phrase: normPhrase,
			Expand: strings.TrimSpace(expand),
		})
	}
	if err := sc.Err(); err != nil {
		return nil, fmt.Errorf("scan %s: %w", path, err)
	}
	return km, nil
}

// Lookup returns the raw expand expression for a folded, whitespace-normalized phrase.
func (km *KeywordMap) Lookup(phrase string) (string, bool) {
	if km == nil || phrase == "" {
		return "", false
	}
	for _, r := range km.Rules {
		if r.Phrase == phrase {
			return r.Expand, true
		}
	}
	return "", false
}

// MaxPhraseWords returns the maximum word count of any phrase in the map (at least 3 when non-empty).
func (km *KeywordMap) MaxPhraseWords() int {
	if km == nil || len(km.Rules) == 0 {
		return 0
	}
	maxW := 3
	for _, r := range km.Rules {
		if n := len(strings.Fields(r.Phrase)); n > maxW {
			maxW = n
		}
	}
	return maxW
}
