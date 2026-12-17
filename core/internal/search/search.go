// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package search

import (
	"sort"
	"strings"

	"pnix-core/internal/catalog"
	"pnix-core/internal/profile"
)

// Result represents one unified search match across profiles, catalog, or community.
type Result struct {
	Source       string // profile, catalog, community
	Name         string
	Version      string
	DepsCount    int
	Desc         string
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
	Query      string
	Distro     string
	Scope      string // all, profile, <distro>, community
	RepoFilter string
	Profiles   []profile.Entry
	Catalog    *catalog.Catalog
	KeywordMap *catalog.KeywordMap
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

func matchTokens(haystack string, tokens []string) bool {
	for _, tok := range tokens {
		if !strings.Contains(haystack, tok) {
			return false
		}
	}
	return true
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

func matchTokensFuzzy(haystack string, tokens []string) bool {
	words := strings.Fields(haystack)
	for _, tok := range tokens {
		if len([]rune(tok)) < 3 {
			return false
		}
		wordMatched := false
		for _, w := range words {
			if subsequenceMatch(w, tok) {
				wordMatched = true
				break
			}
		}
		if !wordMatched {
			return false
		}
	}
	return true
}

func scoreItem(name, tags, keywords, desc, longDesc, extra string, queryRaw string, queryRawTokens []string, queryNorm string, queryTokens []string, expandedTerms []string) (int, bool) {
	if len(queryTokens) == 0 {
		return 1, true
	}
	nameNorm := catalog.Normalize(name)
	tagsNorm := catalog.Normalize(tags + " " + keywords)
	descNorm := catalog.Normalize(desc + " " + longDesc + " " + extra)
	fullHaystack := nameNorm + " " + tagsNorm + " " + descNorm

	fullRaw := strings.ToLower(name + " " + tags + " " + keywords + " " + desc + " " + longDesc + " " + extra)
	hasDiacritics := queryRaw != "" && queryRaw != queryNorm
	diacriticExact := hasDiacritics && len(queryRawTokens) > 0 && matchTokens(fullRaw, queryRawTokens)

	matched := matchTokens(fullHaystack, queryTokens)
	matchedViaExpand := false
	matchedViaFuzzyName := false
	matchedViaFuzzyTags := false

	if !matched && len(expandedTerms) > 0 {
		for _, term := range expandedTerms {
			etoks := strings.Fields(catalog.Normalize(term))
			if len(etoks) > 0 && matchTokens(fullHaystack, etoks) {
				matched = true
				matchedViaExpand = true
				break
			}
		}
	}
	// Subsequence fuzzy match runs ONLY on short columns (name, tags), never on desc/long_desc.
	if !matched {
		if matchTokensFuzzy(nameNorm, queryTokens) {
			matched = true
			matchedViaFuzzyName = true
		} else if matchTokensFuzzy(tagsNorm, queryTokens) {
			matched = true
			matchedViaFuzzyTags = true
		}
	}
	if !matched {
		return 0, false
	}

	// Ranking within each group: name > tags/keyword > fuzzy name > desc/long_desc.
	score := 100
	if matchedViaFuzzyName {
		score = 150
	} else if matchedViaFuzzyTags {
		score = 120
	} else if !matchedViaExpand {
		if nameNorm == queryNorm {
			score = 400
		} else if strings.HasPrefix(nameNorm, queryNorm) {
			score = 300
		} else if matchTokens(nameNorm, queryTokens) {
			score = 250
		} else if matchTokens(tagsNorm, queryTokens) {
			score = 200
		}
	} else {
		// Check expanded terms against name/tags/desc.
		for _, term := range expandedTerms {
			tn := catalog.Normalize(term)
			if nameNorm == tn {
				if score < 380 {
					score = 380
				}
			} else if strings.HasPrefix(nameNorm, tn) {
				if score < 280 {
					score = 280
				}
			} else if strings.Contains(tagsNorm, tn) {
				if score < 180 {
					score = 180
				}
			}
		}
	}
	if diacriticExact {
		score += 50
	}
	return score, true
}

// Run executes unified search and ranking.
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
	queryRaw := strings.ToLower(strings.TrimSpace(opts.Query))
	queryRawTokens := strings.Fields(queryRaw)
	queryNorm := catalog.Normalize(opts.Query)
	queryTokens := strings.Fields(queryNorm)
	var expanded []string
	if opts.KeywordMap != nil && opts.Query != "" {
		expanded = opts.KeywordMap.Expand(opts.Query)
	}

	var results []Result

	if (scope == "all" || scope == "profiles" || scope == "profile") && opts.RepoFilter == "" {
		for idx, e := range opts.Profiles {
			depsStr := strings.Join(e.Profile.Deps, " ")
			score, ok := scoreItem(e.Name, e.Profile.Tags, "", e.Profile.Desc, e.Profile.LongDesc, depsStr, queryRaw, queryRawTokens, queryNorm, queryTokens, expanded)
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
			tagsSpace := strings.Join(p.Tags, " ")
			tagsCSV := strings.Join(p.Tags, ",")
			score, ok := scoreItem(p.Package, tagsSpace, p.RepoID, p.Desc, p.LongDesc, p.RepoURL, queryRaw, queryRawTokens, queryNorm, queryTokens, expanded)
			if !ok {
				continue
			}
			extra := p.RepoURL
			results = append(results, Result{
				Source:       "catalog",
				Name:         p.Package,
				Desc:         p.Desc,
				Tags:         tagsCSV,
				Installed:    "-",
				Extra:        strings.TrimSpace(extra),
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
			tagsSpace := strings.Join(p.Tags, " ")
			tagsCSV := strings.Join(p.Tags, ",")
			score, ok := scoreItem(p.Package, tagsSpace, p.RepoID, p.Desc, p.LongDesc, p.RepoURL, queryRaw, queryRawTokens, queryNorm, queryTokens, expanded)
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
				Tags:         tagsCSV,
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
