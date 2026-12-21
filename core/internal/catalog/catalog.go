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
	pkgTSVHeader        = "name\trepo_id\tdesc\tnote\ttags\trepo_url\tlong_desc"
	keywordMapTSVHeader = "phrase\texpand"
	overlayTSVHeader    = "scope\trepo_id\tname\tdesc_overlay\tnote_overlay"
	scannerMaxBuf       = 256 * 1024
)

// PkgRow is a unified row from <distro>-official.tsv or <distro>-community.tsv.
type PkgRow struct {
	Package  string
	RepoID   string
	Desc     string
	Note     string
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

// OverlayEntry holds localized description and note overlays without overwriting base values.
type OverlayEntry struct {
	DescOverlay string
	NoteOverlay string
}

// DescOverlayKey uniquely identifies a localized overlay entry by (scope, repo_id, name).
type DescOverlayKey struct {
	Scope  string
	RepoID string
	Name   string
}

// DescOverlay maps (scope, repo_id, name) to localized desc/note overlays and tracks first-seen fallbacks.
type DescOverlay struct {
	entries      map[DescOverlayKey]OverlayEntry
	firstByScope map[string]OverlayEntry // key: scope + "\x00" + name
}

// NewDescOverlay constructs an empty DescOverlay.
func NewDescOverlay() DescOverlay {
	return DescOverlay{
		entries:      make(map[DescOverlayKey]OverlayEntry),
		firstByScope: make(map[string]OverlayEntry),
	}
}

// Set inserts an overlay entry for (scope, repoID, name), preserving first-seen order for scope fallback.
func (d *DescOverlay) Set(scope, repoID, name string, ov OverlayEntry) {
	if d.entries == nil {
		d.entries = make(map[DescOverlayKey]OverlayEntry)
	}
	if d.firstByScope == nil {
		d.firstByScope = make(map[string]OverlayEntry)
	}
	d.entries[DescOverlayKey{Scope: scope, RepoID: repoID, Name: name}] = ov
	skey := scope + "\x00" + name
	if _, exists := d.firstByScope[skey]; !exists {
		d.firstByScope[skey] = ov
	}
}

// Lookup resolves overlay with priority:
// For community: (community, repoID, name) -> (community, "", name) -> first (community, *, name) -> first (distro, *, name).
// For official/other: (scope, repoID, name) -> (scope, "", name) -> first (scope, *, name).
func (d DescOverlay) Lookup(distro, scope, repoID, name string) OverlayEntry {
	if len(d.entries) == 0 {
		return OverlayEntry{}
	}
	if ov, ok := d.entries[DescOverlayKey{Scope: scope, RepoID: repoID, Name: name}]; ok {
		return ov
	}
	if repoID != "" {
		if ov, ok := d.entries[DescOverlayKey{Scope: scope, RepoID: "", Name: name}]; ok {
			return ov
		}
	}
	if ov, ok := d.firstByScope[scope+"\x00"+name]; ok {
		return ov
	}
	if scope == "community" && distro != "" {
		if ov, ok := d.firstByScope[distro+"\x00"+name]; ok {
			return ov
		}
	}
	return OverlayEntry{}
}

// Get returns the localized description overlay for (scope, name), or "" if absent.
func (d DescOverlay) Get(scope, name string) string {
	return d.Lookup("", scope, "", name).DescOverlay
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

// cutN splits a TSV line into exactly n columns using strings.Cut (no CSV quoting).
func cutN(line string, n int) ([]string, bool) {
	cols := make([]string, n)
	rest := line
	for i := 0; i < n-1; i++ {
		c, after, ok := strings.Cut(rest, "\t")
		if !ok {
			return nil, false
		}
		cols[i] = c
		rest = after
	}
	if strings.Contains(rest, "\t") {
		return nil, false
	}
	cols[n-1] = rest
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
		cols, ok := cutN(line, 7)
		if !ok {
			return nil, fmt.Errorf("invalid column count in %s:%d (expected 7); run pnix-update to sync catalog schema", path, lineNo)
		}
		out = append(out, PkgRow{
			Package:  cols[0],
			RepoID:   cols[1],
			Desc:     cols[2],
			Note:     cols[3],
			Tags:     parseTags(cols[4]),
			RepoURL:  cols[5],
			LongDesc: cols[6],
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

// LoadDescOverlay loads optional catalog/<distro>/lang/<lang>/<distro>-overlay.tsv (5 columns).
// A missing file is silently ignored and returns an empty overlay with nil error.
func LoadDescOverlay(profilesRoot, lang, distro string) (DescOverlay, error) {
	out := NewDescOverlay()
	if profilesRoot == "" || lang == "" {
		return out, nil
	}
	if distro == "" {
		distro = "void"
	}
	path := filepath.Join(profilesRoot, "catalog", distro, "lang", lang, distro+"-overlay.tsv")
	f, err := os.Open(path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return out, nil
		}
		return DescOverlay{}, fmt.Errorf("open overlay %s: %w", path, err)
	}
	defer f.Close()

	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 0, 64*1024), scannerMaxBuf)

	if !sc.Scan() {
		if err := sc.Err(); err != nil {
			return DescOverlay{}, fmt.Errorf("read %s: %w", path, err)
		}
		return DescOverlay{}, fmt.Errorf("invalid header in %s (empty file, expected %q)", path, overlayTSVHeader)
	}
	header := strings.TrimRight(sc.Text(), "\r")
	if header != overlayTSVHeader {
		return DescOverlay{}, fmt.Errorf("invalid header in %s (got %q, expected %q)", path, header, overlayTSVHeader)
	}

	lineNo := 1
	for sc.Scan() {
		lineNo++
		line := strings.TrimRight(sc.Text(), "\r")
		if strings.TrimSpace(line) == "" {
			continue
		}
		cols, ok := cutN(line, 5)
		if !ok {
			return DescOverlay{}, fmt.Errorf("invalid column count in %s:%d (expected 5)", path, lineNo)
		}
		scope := strings.TrimSpace(cols[0])
		repoID := strings.TrimSpace(cols[1])
		name := strings.TrimSpace(cols[2])
		if scope == "" || name == "" {
			continue
		}
		out.Set(scope, repoID, name, OverlayEntry{
			DescOverlay: cols[3],
			NoteOverlay: cols[4],
		})
	}
	if err := sc.Err(); err != nil {
		return DescOverlay{}, fmt.Errorf("scan %s: %w", path, err)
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
