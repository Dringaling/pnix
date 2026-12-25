// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package profile

import (
	"bufio"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"

	"pnix-core/internal/catalog"
)

// Profile holds parsed metadata from a .conf file without executing shell code.
type Profile struct {
	Name           string
	Version        string
	Desc           string
	Guide          string
	LongDesc       string
	Tags           string
	Deps           []string
	DepsCount      int
	PreDeps        []string
	SrcDeps        []string
	VupDeps        []string
	Repos          string
	PreDepProfiles string
	Hooks          string
	HooksDisable   string
	Warning        string
	RawFields      map[string]string
}

// Entry represents a discovered profile or template entry.
type Entry struct {
	Source    string   // highest-priority source: local, cached, template, unused (never "enabled")
	Sources   []string // all matching directory sources (subset of local, cached, template, unused)
	IsEnabled bool     // true when present in local/profiles/<distro>/
	Name      string
	Path      string
	Conf      string
	Profile   Profile
}

// DiscoverOptions controls profile discovery.
type DiscoverOptions struct {
	Distro       string
	ProfilesRoot string
	LocalRoot    string
	SourceFilter string // available, all, enabled, local, cached, template, unused
	IncludeAll   bool
}

// ParseConf reads a pnix .conf file safely without executing any shell commands.
func ParseConf(path string) (Profile, error) {
	f, err := os.Open(path)
	if err != nil {
		return Profile{}, err
	}
	defer f.Close()

	raw := make(map[string]string)
	scanner := bufio.NewScanner(f)
	// Allow large lines in profiles if needed.
	scanner.Buffer(make([]byte, 0, 64*1024), 1024*1024)

	var inBlock bool
	var blockKey string
	var blockQuote byte
	var blockLines []string

	for scanner.Scan() {
		line := strings.TrimRight(scanner.Text(), "\r")
		if inBlock {
			idx := findClosingQuote(line, blockQuote)
			if idx >= 0 {
				blockLines = append(blockLines, line[:idx])
				raw[blockKey] = strings.Join(blockLines, "\n")
				inBlock = false
				blockKey = ""
				blockLines = nil
			} else {
				blockLines = append(blockLines, line)
			}
			continue
		}

		trimmed := strings.TrimSpace(line)
		if trimmed == "" || strings.HasPrefix(trimmed, "#") {
			continue
		}
		eq := strings.IndexByte(trimmed, '=')
		if eq <= 0 {
			continue
		}
		key := strings.TrimSpace(trimmed[:eq])
		if !isIdent(key) {
			continue
		}
		if _, exists := raw[key]; exists {
			continue
		}
		val := strings.TrimSpace(trimmed[eq+1:])
		if len(val) > 0 && (val[0] == '"' || val[0] == '\'') {
			q := val[0]
			rest := val[1:]
			idx := findClosingQuote(rest, q)
			if idx >= 0 {
				raw[key] = rest[:idx]
			} else {
				inBlock = true
				blockKey = key
				blockQuote = q
				blockLines = []string{rest}
			}
		} else {
			// Unquoted single-line value: strip trailing inline comment if present.
			if cidx := strings.Index(val, " #"); cidx >= 0 {
				val = strings.TrimSpace(val[:cidx])
			}
			raw[key] = val
		}
	}
	if err := scanner.Err(); err != nil {
		return Profile{}, err
	}
	if inBlock {
		raw[blockKey] = strings.Join(blockLines, "\n")
	}

	deps := parseWordList(raw["DEPS"])
	p := Profile{
		Name:           strings.TrimSpace(raw["NAME"]),
		Version:        strings.TrimSpace(raw["VERSION"]),
		Desc:           strings.TrimSpace(raw["DESC"]),
		Guide:          strings.TrimSpace(raw["GUIDE"]),
		LongDesc:       strings.TrimSpace(raw["LONG_DESC"]),
		Tags:           strings.TrimSpace(raw["TAGS"]),
		Repos:          strings.TrimSpace(raw["REPOS"]),
		PreDepProfiles: strings.TrimSpace(raw["PRE_DEP_PROFILES"]),
		Hooks:          strings.TrimSpace(raw["HOOKS"]),
		HooksDisable:   strings.TrimSpace(raw["HOOKS_DISABLE"]),
		Warning:        strings.TrimSpace(raw["WARNING"]),
		Deps:           deps,
		DepsCount:      len(deps),
		PreDeps:        parseWordList(raw["PRE_DEPS"]),
		SrcDeps:        parseWordList(raw["SRC_DEPS"]),
		VupDeps:        parseWordList(raw["VUP_DEPS"]),
		RawFields:      raw,
	}
	return p, nil
}

func findClosingQuote(s string, q byte) int {
	for i := 0; i < len(s); i++ {
		if q == '"' && s[i] == '\\' && i+1 < len(s) {
			i++
			continue
		}
		if s[i] == q {
			return i
		}
	}
	return -1
}

func isIdent(s string) bool {
	if s == "" {
		return false
	}
	for i := 0; i < len(s); i++ {
		c := s[i]
		if !((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_') {
			return false
		}
	}
	return true
}

func parseWordList(block string) []string {
	var out []string
	for _, line := range strings.Split(block, "\n") {
		if idx := strings.IndexByte(line, '#'); idx >= 0 {
			line = line[:idx]
		}
		line = strings.TrimSpace(line)
		if line == "" || line == "---" {
			continue
		}
		for _, w := range strings.Fields(line) {
			if w != "" {
				out = append(out, w)
			}
		}
	}
	return out
}

func entryConf(entry string) (string, bool) {
	info, err := os.Stat(entry)
	if err != nil {
		return "", false
	}
	if info.IsDir() {
		base := filepath.Base(entry)
		cand := filepath.Join(entry, base+".conf")
		if st, err := os.Stat(cand); err == nil && !st.IsDir() {
			return cand, true
		}
		matches, _ := filepath.Glob(filepath.Join(entry, "*.conf"))
		sort.Strings(matches)
		if len(matches) > 0 {
			return matches[0], true
		}
		return "", false
	}
	if strings.HasSuffix(entry, ".conf") {
		return entry, true
	}
	return "", false
}

func confStem(conf string) string {
	base := filepath.Base(conf)
	return strings.TrimSuffix(base, ".conf")
}

func sourceRank(src string) int {
	switch src {
	case "local":
		return 1
	case "cached":
		return 2
	case "template":
		return 3
	case "unused":
		return 4
	default:
		return 9
	}
}

func appendUnique(list []string, val string) []string {
	for _, item := range list {
		if item == val {
			return list
		}
	}
	return append(list, val)
}

func hasSource(sources []string, target string) bool {
	for _, s := range sources {
		if s == target {
			return true
		}
	}
	return false
}

// MergeTags unions tag lists (space or comma separated) into one space-separated
// string. Order is first-list-first; duplicates are dropped by folded
// (case/diacritic-insensitive) comparison, keeping the first casing seen.
func MergeTags(lists ...string) string {
	seen := make(map[string]struct{})
	var out []string
	for _, raw := range lists {
		for _, tg := range strings.FieldsFunc(raw, func(r rune) bool {
			return r == ',' || r == ' ' || r == '\t'
		}) {
			key := catalog.FoldVI(tg)
			if key == "" {
				continue
			}
			if _, dup := seen[key]; dup {
				continue
			}
			seen[key] = struct{}{}
			out = append(out, tg)
		}
	}
	return strings.Join(out, " ")
}

// Discover scans local overlay and upstream profile directories.
func Discover(opts DiscoverOptions) ([]Entry, error) {
	distro := opts.Distro
	if distro == "" {
		distro = "void"
	}
	sourceFilter := opts.SourceFilter
	if sourceFilter == "" {
		sourceFilter = "available"
	}

	profilesDir := filepath.Join(opts.LocalRoot, "profiles", distro)
	cachedLocalDir := filepath.Join(opts.LocalRoot, "cached_profiles", distro)
	cachedUpstreamDir := filepath.Join(opts.ProfilesRoot, "cached_profiles", distro)
	templatesDir := filepath.Join(opts.ProfilesRoot, "templates", distro)
	unusedDir := filepath.Join(opts.LocalRoot, "unused", distro)

	type enabledLoc struct {
		entryPath string
		confPath  string
	}
	enabledMap := make(map[string]enabledLoc)
	if dirEntries, err := os.ReadDir(profilesDir); err == nil {
		for _, de := range dirEntries {
			full := filepath.Join(profilesDir, de.Name())
			conf, ok := entryConf(full)
			if !ok {
				continue
			}
			enabledMap[confStem(conf)] = enabledLoc{entryPath: full, confPath: conf}
		}
	}

	var entries []Entry
	byName := make(map[string]int)

	specificSource := sourceFilter == "local" || sourceFilter == "cached" || sourceFilter == "template" || sourceFilter == "unused"

	addRow := func(src, entryPath, confPath, name string, preParsed *Profile) {
		if opts.IncludeAll {
			if sourceFilter == "available" {
				if src == "unused" || src == "template" {
					return
				}
			} else if sourceFilter == "enabled" {
				if _, ok := enabledMap[name]; !ok {
					return
				}
			} else if sourceFilter != "all" && sourceFilter != src {
				return
			}
			var p Profile
			if preParsed != nil {
				p = *preParsed
			} else {
				parsed, err := ParseConf(confPath)
				if err != nil {
					p = Profile{Name: name}
				} else {
					p = parsed
				}
			}
			if p.Name == "" {
				p.Name = name
			}
			_, isEnabled := enabledMap[name]
			entries = append(entries, Entry{
				Source:    src,
				Sources:   []string{src},
				IsEnabled: isEnabled,
				Name:      name,
				Path:      entryPath,
				Conf:      confPath,
				Profile:   p,
			})
			return
		}

		if idx, exists := byName[name]; exists {
			entries[idx].Sources = appendUnique(entries[idx].Sources, src)
			mergedTags := entries[idx].Profile.Tags
			if src == "local" || src == "cached" {
				var extra string
				if preParsed != nil {
					extra = preParsed.Tags
				} else if parsed, err := ParseConf(confPath); err == nil {
					extra = parsed.Tags
				}
				mergedTags = MergeTags(mergedTags, extra)
				entries[idx].Profile.Tags = mergedTags
			}
			if specificSource && src == sourceFilter {
				var p Profile
				if preParsed != nil {
					p = *preParsed
				} else {
					parsed, err := ParseConf(confPath)
					if err != nil {
						p = Profile{Name: name}
					} else {
						p = parsed
					}
				}
				if p.Name == "" {
					p.Name = name
				}
				entries[idx].Source = src
				entries[idx].Path = entryPath
				entries[idx].Conf = confPath
				entries[idx].Profile = p
				entries[idx].Profile.Tags = mergedTags
			}
			return
		}

		var p Profile
		if preParsed != nil {
			p = *preParsed
		} else {
			parsed, err := ParseConf(confPath)
			if err != nil {
				p = Profile{Name: name}
			} else {
				p = parsed
			}
		}
		if p.Name == "" {
			p.Name = name
		}
		_, isEnabled := enabledMap[name]
		byName[name] = len(entries)
		entries = append(entries, Entry{
			Source:    src,
			Sources:   []string{src},
			IsEnabled: isEnabled,
			Name:      name,
			Path:      entryPath,
			Conf:      confPath,
			Profile:   p,
		})
	}

	scanDir := func(src, dir string) {
		dirEntries, err := os.ReadDir(dir)
		if err != nil {
			return
		}
		for _, de := range dirEntries {
			full := filepath.Join(dir, de.Name())
			conf, ok := entryConf(full)
			if !ok {
				continue
			}
			addRow(src, full, conf, confStem(conf), nil)
		}
	}

	scanDir("local", cachedLocalDir)
	loadedTSV, err := loadProfilesTSV(opts.ProfilesRoot, distro, addRow)
	if err != nil {
		return nil, err
	}
	if !loadedTSV {
		scanDir("cached", cachedUpstreamDir)
	}

	if tplEntries, err := os.ReadDir(templatesDir); err == nil {
		for _, de := range tplEntries {
			if de.IsDir() || !strings.HasSuffix(de.Name(), ".conf.template") {
				continue
			}
			full := filepath.Join(templatesDir, de.Name())
			name := strings.TrimSuffix(de.Name(), ".conf.template")
			addRow("template", full, full, name, nil)
		}
	}

	scanDir("unused", unusedDir)

	// Include standalone enabled profiles that do not exist in any other source directory.
	for name, loc := range enabledMap {
		if _, exists := byName[name]; !exists {
			addRow("local", loc.entryPath, loc.confPath, name, nil)
		}
	}

	if !opts.IncludeAll {
		filtered := make([]Entry, 0, len(entries))
		for _, e := range entries {
			switch sourceFilter {
			case "all":
				filtered = append(filtered, e)
			case "available":
				if hasSource(e.Sources, "local") || hasSource(e.Sources, "cached") || e.IsEnabled {
					filtered = append(filtered, e)
				}
			case "enabled":
				if e.IsEnabled {
					filtered = append(filtered, e)
				}
			default:
				if hasSource(e.Sources, sourceFilter) {
					filtered = append(filtered, e)
				}
			}
		}
		entries = filtered
	}

	sort.Slice(entries, func(i, j int) bool {
		ri, rj := sourceRank(entries[i].Source), sourceRank(entries[j].Source)
		if ri != rj {
			return ri < rj
		}
		return entries[i].Name < entries[j].Name
	})

	return entries, nil
}

const (
	profilesTSVHeader         = "name\tdesc\tguide\tversion\ttags\tconf_relpath\tlong_desc"
	profilesOverrideTSVHeader = "name\tdesc_override\tguide_override\tlong_desc_override"
	profilesOverlayTSVHeader  = "name\tdesc_overlay\tguide_overlay\tlong_desc_overlay"
)

// ProfileOverride holds English-only replacement fields for a profile without editing .conf.
type ProfileOverride struct {
	DescOverride     string
	GuideOverride    string
	LongDescOverride string
}

// ProfileOverlay holds localized overlay fields for a profile.
type ProfileOverlay struct {
	DescOverlay     string
	GuideOverlay    string
	LongDescOverlay string
}

// cutN splits a TSV line into exactly n columns using strings.Cut.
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

// LoadProfilesOverride loads optional catalog/<distro>/<distro>-profiles-override.tsv.
// Missing file returns an empty map with nil error.
func LoadProfilesOverride(profilesRoot, distro string) (map[string]ProfileOverride, error) {
	out := make(map[string]ProfileOverride)
	if profilesRoot == "" {
		return out, nil
	}
	if distro == "" {
		distro = "void"
	}
	path := filepath.Join(profilesRoot, "catalog", distro, distro+"-profiles-override.tsv")
	f, err := os.Open(path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return out, nil
		}
		return nil, fmt.Errorf("open %s: %w", path, err)
	}
	defer f.Close()

	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 0, 64*1024), 256*1024)
	if !sc.Scan() {
		if err := sc.Err(); err != nil {
			return nil, fmt.Errorf("read %s: %w", path, err)
		}
		return nil, fmt.Errorf("invalid header in %s (empty file, expected %q)", path, profilesOverrideTSVHeader)
	}
	header := strings.TrimRight(sc.Text(), "\r")
	if header != profilesOverrideTSVHeader {
		return nil, fmt.Errorf("invalid header in %s (got %q, expected %q)", path, header, profilesOverrideTSVHeader)
	}
	lineNo := 1
	for sc.Scan() {
		lineNo++
		line := strings.TrimRight(sc.Text(), "\r")
		if strings.TrimSpace(line) == "" {
			continue
		}
		cols, ok := cutN(line, 4)
		if !ok {
			return nil, fmt.Errorf("invalid column count in %s:%d (expected 4)", path, lineNo)
		}
		name := strings.TrimSpace(cols[0])
		if name == "" {
			continue
		}
		out[name] = ProfileOverride{
			DescOverride:     cols[1],
			GuideOverride:    cols[2],
			LongDescOverride: cols[3],
		}
	}
	return out, sc.Err()
}

// LoadProfilesOverlay loads optional catalog/<distro>/lang/<lang>/<distro>-profiles-overlay.tsv.
// Missing file returns an empty map with nil error.
func LoadProfilesOverlay(profilesRoot, lang, distro string) (map[string]ProfileOverlay, error) {
	out := make(map[string]ProfileOverlay)
	if profilesRoot == "" || lang == "" {
		return out, nil
	}
	if distro == "" {
		distro = "void"
	}
	path := filepath.Join(profilesRoot, "catalog", distro, "lang", lang, distro+"-profiles-overlay.tsv")
	f, err := os.Open(path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return out, nil
		}
		return nil, fmt.Errorf("open %s: %w", path, err)
	}
	defer f.Close()

	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 0, 64*1024), 256*1024)
	if !sc.Scan() {
		if err := sc.Err(); err != nil {
			return nil, fmt.Errorf("read %s: %w", path, err)
		}
		return nil, fmt.Errorf("invalid header in %s (empty file, expected %q)", path, profilesOverlayTSVHeader)
	}
	header := strings.TrimRight(sc.Text(), "\r")
	if header != profilesOverlayTSVHeader {
		return nil, fmt.Errorf("invalid header in %s (got %q, expected %q)", path, header, profilesOverlayTSVHeader)
	}
	lineNo := 1
	for sc.Scan() {
		lineNo++
		line := strings.TrimRight(sc.Text(), "\r")
		if strings.TrimSpace(line) == "" {
			continue
		}
		cols, ok := cutN(line, 4)
		if !ok {
			return nil, fmt.Errorf("invalid column count in %s:%d (expected 4)", path, lineNo)
		}
		name := strings.TrimSpace(cols[0])
		if name == "" {
			continue
		}
		out[name] = ProfileOverlay{
			DescOverlay:     cols[1],
			GuideOverlay:    cols[2],
			LongDescOverlay: cols[3],
		}
	}
	return out, sc.Err()
}

// loadProfilesTSV loads upstream cached profiles from catalog/<distro>/<distro>-profiles.tsv.
// Returns (true, nil) if the TSV file was found and loaded, (false, nil) if missing,
// or (false, err) on invalid header/schema.
func loadProfilesTSV(profilesRoot, distro string, addRow func(src, entryPath, confPath, name string, preParsed *Profile)) (bool, error) {
	if profilesRoot == "" {
		return false, nil
	}
	tsvPath := filepath.Join(profilesRoot, "catalog", distro, distro+"-profiles.tsv")
	f, err := os.Open(tsvPath)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return false, nil
		}
		return false, fmt.Errorf("open %s: %w", tsvPath, err)
	}
	defer f.Close()

	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 0, 64*1024), 256*1024)
	if !sc.Scan() {
		if err := sc.Err(); err != nil {
			return false, fmt.Errorf("read %s: %w", tsvPath, err)
		}
		return false, fmt.Errorf("invalid header in %s (empty file, expected %q); run pnix-update to sync catalog schema", tsvPath, profilesTSVHeader)
	}
	header := strings.TrimRight(sc.Text(), "\r")
	if header != profilesTSVHeader {
		return false, fmt.Errorf("invalid header in %s (got %q, expected %q); run pnix-update to sync catalog schema", tsvPath, header, profilesTSVHeader)
	}

	lineNo := 1
	for sc.Scan() {
		lineNo++
		line := strings.TrimRight(sc.Text(), "\r")
		if strings.TrimSpace(line) == "" {
			continue
		}
		cols, ok := cutN(line, 7)
		if !ok {
			return false, fmt.Errorf("invalid column count in %s:%d (expected 7); run pnix-update to sync catalog schema", tsvPath, lineNo)
		}
		name := strings.TrimSpace(cols[0])
		if name == "" {
			continue
		}
		desc := cols[1]
		guide := cols[2]
		ver := cols[3]
		tags := cols[4]
		confPath := filepath.Join(profilesRoot, strings.TrimSpace(cols[5]))
		longDesc := cols[6]
		entryPath := filepath.Dir(confPath)

		p := Profile{
			Name:     name,
			Version:  ver,
			Desc:     desc,
			Guide:    guide,
			LongDesc: longDesc,
			Tags:     tags,
		}
		if parsed, parseErr := ParseConf(confPath); parseErr == nil {
			p.Deps = parsed.Deps
			p.DepsCount = parsed.DepsCount
			p.PreDeps = parsed.PreDeps
			p.SrcDeps = parsed.SrcDeps
			p.VupDeps = parsed.VupDeps
		}
		addRow("cached", entryPath, confPath, name, &p)
	}
	if err := sc.Err(); err != nil {
		return false, fmt.Errorf("scan %s: %w", tsvPath, err)
	}
	return true, nil
}
