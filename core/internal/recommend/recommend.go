// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package recommend

import (
	"bufio"
	"fmt"
	"os"
	"sort"
	"strconv"
	"strings"

	"pnix-core/internal/catalog"
	"pnix-core/internal/profile"
)

// Rule is a directed recommendation rule from recommend.tsv.
type Rule struct {
	SourceKind string // profile or tag
	Source     string
	TargetKind string // profile, package, or tag
	Target     string
	Weight     int
	ReasonKey  string
}

// Item is a recommended profile or package.
type Item struct {
	TargetKind string
	Target     string
	Score      int
	ReasonKey  string
	Origin     string // explicit or fallback
	Desc       string
}

// Options configures recommendation evaluation.
type Options struct {
	Target           string
	Limit            int
	Depth            int
	Kind             string // all, profile, package
	IncludeInstalled bool
	NoFallback       bool
	InstalledSet     map[string]bool // package names or "pnix-<tok>-<profile>"
	Token            string
	Profiles         []profile.Entry
	Catalog          *catalog.Catalog
	Rules            []Rule
}

const recommendTSVHeader = "source_kind\tsource\ttarget_kind\ttarget\tweight\treason_key"

// LoadRules parses catalog/<distro>-recommend.tsv.
func LoadRules(path string) ([]Rule, error) {
	if path == "" {
		return nil, nil
	}
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	var rules []Rule
	seen := make(map[string]bool)
	sc := bufio.NewScanner(f)
	if !sc.Scan() {
		if err := sc.Err(); err != nil {
			return nil, fmt.Errorf("read %s: %w", path, err)
		}
		return nil, fmt.Errorf("invalid header in %s (empty file, expected %q); run pnix-update to sync catalog schema", path, recommendTSVHeader)
	}
	header := strings.TrimRight(sc.Text(), "\r")
	if header != recommendTSVHeader {
		return nil, fmt.Errorf("invalid header in %s (got %q, expected %q); run pnix-update to sync catalog schema", path, header, recommendTSVHeader)
	}
	for sc.Scan() {
		line := strings.TrimRight(sc.Text(), "\r")
		trimmed := strings.TrimSpace(line)
		if trimmed == "" {
			continue
		}
		cols := strings.Split(line, "\t")
		if len(cols) != 6 {
			return nil, fmt.Errorf("bad column count in %s", path)
		}
		if cols[0] != "profile" && cols[0] != "tag" {
			return nil, fmt.Errorf("bad source_kind %q in %s", cols[0], path)
		}
		if cols[2] != "profile" && cols[2] != "package" && cols[2] != "tag" {
			return nil, fmt.Errorf("bad target_kind %q in %s", cols[2], path)
		}
		w, err := strconv.Atoi(cols[4])
		if err != nil || w < 1 || w > 100 {
			return nil, fmt.Errorf("bad weight %q in %s", cols[4], path)
		}
		key := cols[0] + "|" + cols[1] + "|" + cols[2] + "|" + cols[3]
		if seen[key] {
			return nil, fmt.Errorf("duplicate rule %s", key)
		}
		seen[key] = true
		rules = append(rules, Rule{
			SourceKind: cols[0],
			Source:     cols[1],
			TargetKind: cols[2],
			Target:     cols[3],
			Weight:     w,
			ReasonKey:  cols[5],
		})
	}
	return rules, sc.Err()
}

var stopwords = map[string]bool{
	"pnix": true, "metapackage": true, "profile": true, "package": true,
	"cai": true, "goi": true, "dung": true, "cho": true,
}

func similarityScore(sourceTags, sourceWords, candTags, candWords []string, candKind string) int {
	score := 0
	ctSet := make(map[string]bool, len(candTags))
	for _, t := range candTags {
		ctSet[t] = true
	}
	cwSet := make(map[string]bool, len(candWords))
	for _, w := range candWords {
		cwSet[w] = true
	}
	for _, t := range sourceTags {
		if stopwords[t] {
			continue
		}
		if ctSet[t] {
			score += 3
		}
	}
	weight := 1
	if candKind == "package" {
		weight = 2
	}
	for _, w := range sourceWords {
		if stopwords[w] {
			continue
		}
		if cwSet[w] {
			score += weight
		}
	}
	return score
}

func isInstalled(opts Options, kind, target string) bool {
	if opts.IncludeInstalled || len(opts.InstalledSet) == 0 {
		return false
	}
	if kind == "profile" {
		if opts.Token != "" {
			return opts.InstalledSet["pnix-"+opts.Token+"-"+target]
		}
		return opts.InstalledSet[target]
	}
	return opts.InstalledSet[target]
}

func splitFoldTags(raw string) map[string]bool {
	parts := strings.FieldsFunc(raw, func(r rune) bool {
		return r == ',' || r == ' ' || r == '\t'
	})
	out := make(map[string]bool, len(parts))
	for _, p := range parts {
		if p == "" || p == "-" {
			continue
		}
		if f := catalog.FoldVI(p); f != "" {
			out[f] = true
		}
	}
	return out
}

// ForProfile computes recommendations for a single profile.
func ForProfile(opts Options) ([]Item, error) {
	limit := opts.Limit
	if limit <= 0 {
		limit = 5
	}
	kindFilter := opts.Kind
	if kindFilter == "" {
		kindFilter = "all"
	}

	var srcEntry *profile.Entry
	byName := make(map[string]profile.Entry, len(opts.Profiles))
	for i := range opts.Profiles {
		e := opts.Profiles[i]
		byName[e.Name] = e
		if e.Name == opts.Target || e.Profile.Name == opts.Target {
			srcEntry = &opts.Profiles[i]
		}
	}
	if srcEntry == nil {
		return nil, fmt.Errorf("profile not found: %s", opts.Target)
	}

	name := srcEntry.Profile.Name
	if name == "" {
		name = srcEntry.Name
	}
	srcTagSet := splitFoldTags(srcEntry.Profile.Tags)
	tagsNorm := catalog.Normalize(srcEntry.Profile.Tags)
	tagsWords := strings.Fields(tagsNorm)
	sourceWords := strings.Fields(catalog.Normalize(name + " " + srcEntry.Profile.Desc))

	pkgDesc := make(map[string]string)
	if opts.Catalog != nil {
		for _, p := range opts.Catalog.Packages {
			pkgDesc[p.Package] = p.Desc
		}
	}

	explicitByKey := make(map[string]Item)
	addExplicit := func(kind, target string, weight int, reasonKey, desc string) {
		if kindFilter != "all" && kindFilter != kind {
			return
		}
		if kind == "profile" && target == name {
			return
		}
		if isInstalled(opts, kind, target) {
			return
		}
		key := kind + ":" + target
		if prev, ok := explicitByKey[key]; ok {
			if weight <= prev.Score {
				return
			}
		}
		explicitByKey[key] = Item{
			TargetKind: kind,
			Target:     target,
			Score:      weight,
			ReasonKey:  reasonKey,
			Origin:     "explicit",
			Desc:       desc,
		}
	}

	for _, r := range opts.Rules {
		switch r.SourceKind {
		case "profile":
			if r.Source != name {
				continue
			}
		case "tag":
			if !srcTagSet[catalog.FoldVI(r.Source)] {
				continue
			}
		default:
			continue
		}

		switch r.TargetKind {
		case "profile":
			desc := ""
			if e, ok := byName[r.Target]; ok {
				desc = e.Profile.Desc
			}
			addExplicit("profile", r.Target, r.Weight, r.ReasonKey, desc)
		case "package":
			addExplicit("package", r.Target, r.Weight, r.ReasonKey, pkgDesc[r.Target])
		case "tag":
			wantTag := catalog.FoldVI(r.Target)
			for _, e := range opts.Profiles {
				if !splitFoldTags(e.Profile.Tags)[wantTag] {
					continue
				}
				pName := e.Name
				if pName == "" {
					pName = e.Profile.Name
				}
				addExplicit("profile", pName, r.Weight, r.ReasonKey, e.Profile.Desc)
			}
		}
	}

	if len(explicitByKey) > 0 {
		explicit := make([]Item, 0, len(explicitByKey))
		for _, it := range explicitByKey {
			explicit = append(explicit, it)
		}
		sortItems(explicit)
		if len(explicit) > limit {
			explicit = explicit[:limit]
		}
		return explicit, nil
	}
	if opts.NoFallback {
		return nil, nil
	}

	seen := make(map[string]bool)

	var fallback []Item
	if kindFilter == "all" || kindFilter == "profile" {
		for _, e := range opts.Profiles {
			if e.Name == name {
				continue
			}
			if isInstalled(opts, "profile", e.Name) {
				continue
			}
			key := "profile:" + e.Name
			if seen[key] {
				continue
			}
			ctags := strings.Fields(catalog.Normalize(e.Profile.Tags))
			cwords := strings.Fields(catalog.Normalize(e.Name + " " + e.Profile.Desc))
			sc := similarityScore(tagsWords, sourceWords, ctags, cwords, "profile")
			if sc < 3 {
				continue
			}
			seen[key] = true
			fallback = append(fallback, Item{
				TargetKind: "profile",
				Target:     e.Name,
				Score:      sc,
				ReasonKey:  "generic",
				Origin:     "fallback",
				Desc:       e.Profile.Desc,
			})
		}
	}

	if opts.Catalog != nil && (kindFilter == "all" || kindFilter == "package") {
		for _, p := range opts.Catalog.Packages {
			if isInstalled(opts, "package", p.Package) {
				continue
			}
			key := "package:" + p.Package
			if seen[key] {
				continue
			}
			ctags := strings.Fields(catalog.Normalize(strings.Join(p.Tags, " ")))
			cwords := strings.Fields(catalog.Normalize(p.Package + " " + p.Desc + " " + p.LongDesc))
			sc := similarityScore(tagsWords, sourceWords, ctags, cwords, "package")
			if sc < 3 {
				continue
			}
			seen[key] = true
			fallback = append(fallback, Item{
				TargetKind: "package",
				Target:     p.Package,
				Score:      sc,
				ReasonKey:  "generic",
				Origin:     "fallback",
				Desc:       p.Desc,
			})
		}
	}

	sortItems(fallback)
	if len(fallback) > limit {
		fallback = fallback[:limit]
	}
	return fallback, nil
}

// Chain runs breadth-first recommendations up to depth (1 or 2).
func Chain(opts Options) ([]Item, error) {
	depth := opts.Depth
	if depth < 1 {
		depth = 1
	}
	if depth > 2 {
		depth = 2
	}
	limit := opts.Limit
	if limit <= 0 {
		limit = 5
	}

	queue := []string{opts.Target}
	seen := map[string]bool{"profile:" + opts.Target: true}
	var out []Item

	for level := 0; level < depth && len(queue) > 0; level++ {
		var next []string
		for _, p := range queue {
			subOpts := opts
			subOpts.Target = p
			subOpts.Limit = 100
			items, err := ForProfile(subOpts)
			if err != nil {
				return nil, err
			}
			for _, it := range items {
				key := it.TargetKind + ":" + it.Target
				if seen[key] {
					continue
				}
				seen[key] = true
				out = append(out, it)
				if it.TargetKind == "profile" && level+1 < depth {
					next = append(next, it.Target)
				}
			}
		}
		queue = next
	}
	if len(out) > limit {
		out = out[:limit]
	}
	return out, nil
}

func sortItems(items []Item) {
	sort.Slice(items, func(i, j int) bool {
		if items[i].Score != items[j].Score {
			return items[i].Score > items[j].Score
		}
		if items[i].TargetKind != items[j].TargetKind {
			return items[i].TargetKind < items[j].TargetKind
		}
		return items[i].Target < items[j].Target
	})
}
