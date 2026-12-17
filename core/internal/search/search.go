// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package search

import (
	"fmt"
	"sort"
	"strings"

	"pnix-core/internal/catalog"
	"pnix-core/internal/profile"
)

// Term is one OR candidate inside a TermGroup.
type Term struct {
	Value   string // folded lowercase value (without leading '#')
	TagOnly bool   // true when prefixed with '#' (exact tag element match only)
}

// TermGroup is one AND group containing one or more OR Terms.
type TermGroup struct {
	Raw        string // original phrase or token that produced this group
	Terms      []Term
	IsExpanded bool // true when produced by keyword-map.tsv; false for raw user tokens
}

// Result represents one unified search match across profiles, catalog, or community.
type Result struct {
	Source       string // profile, catalog, community
	Name         string
	Version      string
	DepsCount    int
	Desc         string
	DescOverlay  string
	Tags         string
	Installed    string   // for profile: primary source (local/cached/template/unused); for pkg: "-" or repo_id
	Sources      []string // for profile: aggregated directory sources (never includes "enabled")
	IsEnabled    bool     // for profile: true when present in local/profiles/<distro>/
	Extra        string   // for profile: conf path; for catalog: note+profiles; for community: repo_url
	RepoID       string
	RepoURL      string
	Score        int
	ProfileIndex int
}

// Options configures a unified search query.
type Options struct {
	Query       string
	Distro      string
	Scope       string // all, profile, <distro>, community
	RepoFilter  string
	Profiles    []profile.Entry
	Catalog     *catalog.Catalog
	KeywordMap  *catalog.KeywordMap
	DescOverlay catalog.DescOverlay
}

func parseExpandExpression(rawPhrase, expand string) []TermGroup {
	andParts := strings.Split(expand, "+")
	groups := make([]TermGroup, 0, len(andParts))
	for _, part := range andParts {
		orParts := strings.Split(part, ",")
		terms := make([]Term, 0, len(orParts))
		for _, cand := range orParts {
			cand = strings.TrimSpace(cand)
			if cand == "" {
				continue
			}
			cand = catalog.FoldVI(cand)
			tagOnly := false
			if len(cand) > 1 && cand[0] == '#' {
				tagOnly = true
				cand = strings.TrimSpace(cand[1:])
			}
			if cand == "" {
				continue
			}
			terms = append(terms, Term{Value: cand, TagOnly: tagOnly})
		}
		if len(terms) > 0 {
			groups = append(groups, TermGroup{
				Raw:        rawPhrase,
				Terms:      terms,
				IsExpanded: true,
			})
		}
	}
	return groups
}

// ParseQuery folds rawQuery via FoldVI, splits on whitespace, and applies longest-phrase
// matching (3->2->1 words, or up to km.MaxPhraseWords()) against keyword-map.tsv.
// '+' produces AND TermGroups, ',' produces OR Terms (IsExpanded=true), '#' sets TagOnly=true.
// Unmatched tokens become single-term raw TermGroups (IsExpanded=false).
func ParseQuery(rawQuery string, km *catalog.KeywordMap) []TermGroup {
	folded := catalog.FoldVI(rawQuery)
	tokens := strings.Fields(folded)
	if len(tokens) == 0 {
		return nil
	}

	maxWords := 0
	if km != nil {
		maxWords = km.MaxPhraseWords()
	}

	groups := make([]TermGroup, 0, len(tokens))
	for i := 0; i < len(tokens); {
		matched := false
		if maxWords > 0 {
			limit := maxWords
			if rem := len(tokens) - i; rem < limit {
				limit = rem
			}
			for n := limit; n >= 1; n-- {
				phrase := strings.Join(tokens[i:i+n], " ")
				if expand, ok := km.Lookup(phrase); ok {
					groups = append(groups, parseExpandExpression(phrase, expand)...)
					i += n
					matched = true
					break
				}
			}
		}
		if matched {
			continue
		}
		tok := tokens[i]
		tagOnly := false
		val := tok
		if len(tok) > 1 && tok[0] == '#' {
			tagOnly = true
			val = tok[1:]
		}
		groups = append(groups, TermGroup{
			Raw:        tok,
			Terms:      []Term{{Value: val, TagOnly: tagOnly}},
			IsExpanded: false,
		})
		i++
	}
	return groups
}

// ExpandedTerms returns deduplicated term values produced by keyword-map expansion.
func ExpandedTerms(groups []TermGroup) []string {
	seen := make(map[string]bool)
	var out []string
	for _, g := range groups {
		if !g.IsExpanded {
			continue
		}
		for _, t := range g.Terms {
			if t.Value == "" || seen[t.Value] {
				continue
			}
			seen[t.Value] = true
			out = append(out, t.Value)
		}
	}
	return out
}

// FormatGroups formats parsed TermGroups for --explain output, matching the filter pipeline 1:1.
func FormatGroups(groups []TermGroup) string {
	if len(groups) == 0 {
		return "-"
	}
	parts := make([]string, 0, len(groups))
	for _, g := range groups {
		tstrs := make([]string, 0, len(g.Terms))
		for _, t := range g.Terms {
			if t.TagOnly {
				tstrs = append(tstrs, "#"+t.Value)
			} else {
				tstrs = append(tstrs, t.Value)
			}
		}
		kind := "raw"
		if g.IsExpanded {
			kind = "expanded"
		}
		parts = append(parts, fmt.Sprintf("[%s: %s]", kind, strings.Join(tstrs, ",")))
	}
	return strings.Join(parts, " + ")
}

func sourceOrder(src string) int {
	switch src {
	case "profile":
		return 1
	case "catalog":
		return 2
	case "community":
		return 3
	default:
		return 9
	}
}

func splitTagSlice(raw string) []string {
	parts := strings.FieldsFunc(raw, func(r rune) bool {
		return r == ',' || r == ' ' || r == '\t'
	})
	out := make([]string, 0, len(parts))
	for _, p := range parts {
		if p != "" && p != "-" {
			out = append(out, p)
		}
	}
	return out
}

// subsequenceMatch reports whether needle appears as an ordered subsequence in haystack.
func subsequenceMatch(haystack, needle string) bool {
	if needle == "" {
		return true
	}
	hr := []rune(haystack)
	nr := []rune(needle)
	ni := 0
	for _, r := range hr {
		if r == nr[ni] {
			ni++
			if ni == len(nr) {
				return true
			}
		}
	}
	return false
}

func matchAllTokens(haystack string, tokens []string) bool {
	for _, tok := range tokens {
		if !strings.Contains(haystack, tok) {
			return false
		}
	}
	return true
}

type searchableItem struct {
	name        string
	tags        []string
	scope       string
	repoID      string
	desc        string
	descOverlay string
	longDesc    string
}

func scoreItem(item searchableItem, groups []TermGroup, queryRawLower string, queryRawTokens []string, hasDiacritics bool) (int, bool) {
	if len(groups) == 0 {
		return 1, true
	}

	nameF := catalog.FoldVI(item.name)
	tagsF := make([]string, 0, len(item.tags))
	for _, tg := range item.tags {
		if f := catalog.FoldVI(tg); f != "" {
			tagsF = append(tagsF, f)
		}
	}
	scopeF := catalog.FoldVI(item.scope)
	repoIDF := catalog.FoldVI(item.repoID)
	descF := catalog.FoldVI(item.desc)
	descOverlayF := catalog.FoldVI(item.descOverlay)
	longDescF := catalog.FoldVI(item.longDesc)

	totalScore := 0
	for _, g := range groups {
		nameScore := 0
		tagsScore := 0
		descOverlayScore := 0
		descScore := 0
		scopeRepoScore := 0
		longDescScore := 0
		groupMatched := false

		for _, term := range g.Terms {
			if term.Value == "" {
				continue
			}
			if term.TagOnly {
				// #tag: exact tag element match only (never substring, never fuzzy, never other fields).
				for _, tg := range tagsF {
					if tg == term.Value {
						groupMatched = true
						if tagsScore < 60 {
							tagsScore = 60
						}
						break
					}
				}
				continue
			}

			allowFuzzy := !g.IsExpanded && len([]rune(term.Value)) >= 3

			// 1. name
			switch {
			case nameF == term.Value:
				groupMatched = true
				if nameScore < 120 {
					nameScore = 120
				}
			case strings.HasPrefix(nameF, term.Value):
				groupMatched = true
				if nameScore < 70 {
					nameScore = 70
				}
			case strings.Contains(nameF, term.Value):
				groupMatched = true
				if nameScore < 45 {
					nameScore = 45
				}
			case allowFuzzy && subsequenceMatch(nameF, term.Value):
				groupMatched = true
				if nameScore < 25 {
					nameScore = 25
				}
			}

			// 2. tags
			for _, tg := range tagsF {
				switch {
				case tg == term.Value:
					groupMatched = true
					if tagsScore < 60 {
						tagsScore = 60
					}
				case strings.Contains(tg, term.Value):
					groupMatched = true
					if tagsScore < 20 {
						tagsScore = 20
					}
				case allowFuzzy && subsequenceMatch(tg, term.Value):
					groupMatched = true
					if tagsScore < 20 {
						tagsScore = 20
					}
				}
			}

			// 3. desc_overlay (contains only, never fuzzy)
			if descOverlayF != "" && strings.Contains(descOverlayF, term.Value) {
				groupMatched = true
				if descOverlayScore < 25 {
					descOverlayScore = 25
				}
			}

			// 4. desc (contains only, never fuzzy)
			if descF != "" && strings.Contains(descF, term.Value) {
				groupMatched = true
				if descScore < 20 {
					descScore = 20
				}
			}

			// 5. scope / repo_id (contains only, never fuzzy)
			if (scopeF != "" && strings.Contains(scopeF, term.Value)) ||
				(repoIDF != "" && strings.Contains(repoIDF, term.Value)) {
				groupMatched = true
				if scopeRepoScore < 15 {
					scopeRepoScore = 15
				}
			}

			// 6. long_desc (contains only, never fuzzy)
			if longDescF != "" && strings.Contains(longDescF, term.Value) {
				groupMatched = true
				if longDescScore < 10 {
					longDescScore = 10
				}
			}
		}

		if !groupMatched {
			return 0, false
		}
		totalScore += nameScore + tagsScore + descOverlayScore + descScore + scopeRepoScore + longDescScore
		if !g.IsExpanded {
			totalScore += 10
		}
	}

	if hasDiacritics && len(queryRawTokens) > 0 {
		rawAll := strings.ToLower(item.name + " " + strings.Join(item.tags, " ") + " " + item.desc + " " + item.descOverlay + " " + item.longDesc)
		if matchAllTokens(rawAll, queryRawTokens) {
			totalScore += 50
		}
	}

	return totalScore, true
}

// Run executes unified search and ranking across 7 fields using AND-of-OR + #tag filtering.
func Run(opts Options) []Result {
	scope := opts.Scope
	if scope == "" {
		scope = "all"
	}
	distro := opts.Distro
	if distro == "" {
		distro = "void"
	}
	wantOfficial := scope == "all" || scope == distro || scope == "catalog"
	wantCommunity := scope == "all" || scope == "community" || scope == "catalog"

	groups := ParseQuery(opts.Query, opts.KeywordMap)
	queryRawLower := strings.ToLower(strings.TrimSpace(opts.Query))
	queryRawTokens := strings.Fields(queryRawLower)
	hasDiacritics := queryRawLower != "" && queryRawLower != catalog.FoldVI(queryRawLower)

	var results []Result

	if (scope == "all" || scope == "profiles" || scope == "profile") && opts.RepoFilter == "" {
		for idx, e := range opts.Profiles {
			descOv := opts.DescOverlay.Get("profile", e.Name)
			item := searchableItem{
				name:        e.Name,
				tags:        splitTagSlice(e.Profile.Tags),
				scope:       "profile",
				repoID:      "",
				desc:        e.Profile.Desc,
				descOverlay: descOv,
				longDesc:    e.Profile.LongDesc,
			}
			score, ok := scoreItem(item, groups, queryRawLower, queryRawTokens, hasDiacritics)
			if !ok {
				continue
			}
			depsCount := len(e.Profile.Deps)
			if depsCount == 0 && e.Profile.DepsCount > 0 {
				depsCount = e.Profile.DepsCount
			}
			results = append(results, Result{
				Source:       "profile",
				Name:         e.Name,
				Version:      e.Profile.Version,
				DepsCount:    depsCount,
				Desc:         e.Profile.Desc,
				DescOverlay:  descOv,
				Tags:         e.Profile.Tags,
				Installed:    e.Source,
				Sources:      e.Sources,
				IsEnabled:    e.IsEnabled,
				Extra:        e.Conf,
				Score:        score,
				ProfileIndex: idx,
			})
		}
	}

	if opts.Catalog != nil && wantOfficial && opts.RepoFilter == "" {
		for _, p := range opts.Catalog.Packages {
			descOv := opts.DescOverlay.Get(distro, p.Package)
			item := searchableItem{
				name:        p.Package,
				tags:        p.Tags,
				scope:       distro,
				repoID:      p.RepoID,
				desc:        p.Desc,
				descOverlay: descOv,
				longDesc:    p.LongDesc,
			}
			score, ok := scoreItem(item, groups, queryRawLower, queryRawTokens, hasDiacritics)
			if !ok {
				continue
			}
			results = append(results, Result{
				Source:       "catalog",
				Name:         p.Package,
				Desc:         p.Desc,
				DescOverlay:  descOv,
				Tags:         strings.Join(p.Tags, ","),
				Installed:    "-",
				Extra:        strings.TrimSpace(p.RepoURL),
				RepoID:       p.RepoID,
				RepoURL:      p.RepoURL,
				Score:        score,
				ProfileIndex: -1,
			})
		}
	}

	if opts.Catalog != nil && wantCommunity {
		for _, p := range opts.Catalog.Community {
			if opts.RepoFilter != "" && !strings.EqualFold(p.RepoID, opts.RepoFilter) {
				continue
			}
			descOv := opts.DescOverlay.Get("community", p.Package)
			item := searchableItem{
				name:        p.Package,
				tags:        p.Tags,
				scope:       "community",
				repoID:      p.RepoID,
				desc:        p.Desc,
				descOverlay: descOv,
				longDesc:    p.LongDesc,
			}
			score, ok := scoreItem(item, groups, queryRawLower, queryRawTokens, hasDiacritics)
			if !ok {
				continue
			}
			extra := p.RepoID
			if p.RepoURL != "" {
				extra = p.RepoID + " " + p.RepoURL
			}
			results = append(results, Result{
				Source:       "community",
				Name:         p.Package,
				Desc:         p.Desc,
				DescOverlay:  descOv,
				Tags:         strings.Join(p.Tags, ","),
				Installed:    p.RepoID,
				Extra:        extra,
				RepoID:       p.RepoID,
				RepoURL:      p.RepoURL,
				Score:        score,
				ProfileIndex: -1,
			})
		}
	}

	sort.SliceStable(results, func(i, j int) bool {
		// pnix profiles always rank above raw catalog/community packages.
		pi := results[i].Source == "profile"
		pj := results[j].Source == "profile"
		if pi != pj {
			return pi
		}
		if results[i].Score != results[j].Score {
			return results[i].Score > results[j].Score
		}
		si, sj := sourceOrder(results[i].Source), sourceOrder(results[j].Source)
		if si != sj {
			return si < sj
		}
		return strings.ToLower(results[i].Name) < strings.ToLower(results[j].Name)
	})

	return results
}
