// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package profile

import (
	"bufio"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
)

// Profile holds parsed metadata from a .conf file without executing shell code.
type Profile struct {
	Name           string
	Version        string
	Desc           string
	LongDesc       string
	Tags           string
	Deps           []string
	DepsCount      int
	PreDeps        []string
	SrcDeps        []string
	Repos          string
	PreDepProfiles string
	Hooks          string
	HooksDisable   string
	Warning        string
	RawFields      map[string]string
}

// Entry represents a discovered profile or template entry.
type Entry struct {
	Source  string // enabled, local, cached, template, unused
	Name    string
	Path    string
	Conf    string
	Profile Profile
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
	case "enabled":
		return 3
	case "template":
		return 4
	case "unused":
		return 5
	default:
		return 9
	}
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

	seen := make(map[string]bool)
	var entries []Entry

	addRow := func(src, entryPath, confPath, name string) {
		if sourceFilter == "available" {
			if src == "unused" || src == "template" {
				return
			}
		} else if sourceFilter != "all" && sourceFilter != src {
			return
		}
		if !opts.IncludeAll && seen[name] {
			return
		}
		p, err := ParseConf(confPath)
		if err != nil {
			p = Profile{Name: name}
		}
		if p.Name == "" {
			p.Name = name
		}
		seen[name] = true
		entries = append(entries, Entry{
			Source:  src,
			Name:    name,
			Path:    entryPath,
			Conf:    confPath,
			Profile: p,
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
			addRow(src, full, conf, confStem(conf))
		}
	}

	scanDir("enabled", profilesDir)
	scanDir("local", cachedLocalDir)
	if !loadProfilesTSV(opts.ProfilesRoot, distro, sourceFilter, opts.IncludeAll, seen, &entries) {
		scanDir("cached", cachedUpstreamDir)
	}

	if tplEntries, err := os.ReadDir(templatesDir); err == nil {
		for _, de := range tplEntries {
			if de.IsDir() || !strings.HasSuffix(de.Name(), ".conf.template") {
				continue
			}
			full := filepath.Join(templatesDir, de.Name())
			name := strings.TrimSuffix(de.Name(), ".conf.template")
			addRow("template", full, full, name)
		}
	}

	scanDir("unused", unusedDir)

	sort.Slice(entries, func(i, j int) bool {
		ri, rj := sourceRank(entries[i].Source), sourceRank(entries[j].Source)
		if ri != rj {
			return ri < rj
		}
		return entries[i].Name < entries[j].Name
	})

	return entries, nil
}

// loadProfilesTSV loads upstream cached profiles from catalog/<distro>-profiles.tsv.
// Returns true if the TSV file was found and loaded.
func loadProfilesTSV(profilesRoot, distro, sourceFilter string, includeAll bool, seen map[string]bool, entries *[]Entry) bool {
	if profilesRoot == "" {
		return false
	}
	tsvPath := filepath.Join(profilesRoot, "catalog", distro+"-profiles.tsv")
	f, err := os.Open(tsvPath)
	if err != nil {
		return false
	}
	defer f.Close()

	if sourceFilter != "available" && sourceFilter != "all" && sourceFilter != "cached" {
		return true
	}

	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 0, 64*1024), 1024*1024)
	first := true
	for sc.Scan() {
		line := strings.TrimRight(sc.Text(), "\r")
		trimmed := strings.TrimSpace(line)
		if trimmed == "" || strings.HasPrefix(trimmed, "#") {
			continue
		}
		cols := strings.Split(line, "\t")
		if first && len(cols) >= 2 && cols[0] == "name" && cols[1] == "version" {
			first = false
			continue
		}
		first = false
		if len(cols) < 7 {
			continue
		}
		name := strings.TrimSpace(cols[0])
		if name == "" {
			continue
		}
		if !includeAll && seen[name] {
			continue
		}
		ver := cols[1]
		if ver == "-" {
			ver = ""
		}
		desc := cols[2]
		if desc == "-" {
			desc = ""
		}
		longDesc := cols[3]
		if longDesc == "-" {
			longDesc = ""
		}
		tags := cols[4]
		if tags == "-" {
			tags = ""
		}
		depsCount, _ := strconv.Atoi(strings.TrimSpace(cols[5]))
		confPath := filepath.Join(profilesRoot, strings.TrimSpace(cols[6]))
		entryPath := filepath.Dir(confPath)

		seen[name] = true
		*entries = append(*entries, Entry{
			Source: "cached",
			Name:   name,
			Path:   entryPath,
			Conf:   confPath,
			Profile: Profile{
				Name:      name,
				Version:   ver,
				Desc:      desc,
				LongDesc:  longDesc,
				Tags:      tags,
				DepsCount: depsCount,
			},
		})
	}
	return true
}
