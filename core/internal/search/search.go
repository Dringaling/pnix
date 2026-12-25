// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package search

import (
	"fmt"
	"slices"
	"sort"
	"strings"

	"pnix-core/internal/catalog"
	"pnix-core/internal/profile"
)

// Weights holds all additive ranking constants so scoring is testable and configurable.
type Weights struct {
	BaseProfile      int
	BaseProfileLocal int
	BaseOfficial     int
	BaseCommunity    int

	NameExact    int
	NamePrefix   int
	NameContains int
	NameFuzzy    int

	HashTagExact  int
	TagsExact     int
	AutoTagsExact int
	TagsContains  int

	DescOverlay int
	Desc        int
	NoteOverlay int
	Note        int
	ScopeRepo   int
	LongDesc    int
	MetaExact   int

	RawTermBonus        int
	ExactDiacriticBonus int
}

// DefaultWeights returns the canonical additive ranking weights.
func DefaultWeights() Weights {
	return Weights{
		BaseProfile:         100,
		BaseProfileLocal:    5,
		BaseOfficial:        20,
		BaseCommunity:       0,
		NameExact:           120,
		NamePrefix:          70,
		NameContains:        45,
		NameFuzzy:           25,
		HashTagExact:        100,
		TagsExact:           60,
		AutoTagsExact:       35,
		TagsContains:        20,
		DescOverlay:         25,
		Desc:                20,
		NoteOverlay:         15,
		Note:                12,
		ScopeRepo:           15,
		LongDesc:            10,
		MetaExact:           5,
		RawTermBonus:        10,
		ExactDiacriticBonus: 50,
	}
}

// GroupBreakdown records per-field scores contributed by one TermGroup.
type GroupBreakdown struct {
	Raw         string
	IsExpanded  bool
	Name        int
	Tags        int
	DescOverlay int
	Desc        int
	NoteOverlay int
	Note        int
	ScopeRepo   int
	LongDesc    int
	MetaExact   int
	RawBonus    int
	Total       int
}

// ScoreBreakdown holds the additive score decomposition for one Result.
type ScoreBreakdown struct {
	BaseScore      int
	LocalBonus     int
	Groups         []GroupBreakdown
	DiacriticBonus int
	Total          int
}

// FormatScoreBreakdown formats a single-line human-readable breakdown for --explain-score.
func FormatScoreBreakdown(r Result) string {
	b := r.Breakdown
	var sb strings.Builder
	id := r.ID
	if id == "" {
		id = r.Source + ":" + r.Name
	}
	fmt.Fprintf(&sb, "%s\ttotal=%d\tbase=%d", id, b.Total, b.BaseScore)
	if b.LocalBonus > 0 {
		fmt.Fprintf(&sb, "(%d+local:%d)", b.BaseScore-b.LocalBonus, b.LocalBonus)
	}
	for i, g := range b.Groups {
		var fields []string
		if g.Name > 0 {
			fields = append(fields, fmt.Sprintf("name=%d", g.Name))
		}
		if g.Tags > 0 {
			fields = append(fields, fmt.Sprintf("tags=%d", g.Tags))
		}
		if g.DescOverlay > 0 {
			fields = append(fields, fmt.Sprintf("desc_overlay=%d", g.DescOverlay))
		}
		if g.Desc > 0 {
			fields = append(fields, fmt.Sprintf("desc=%d", g.Desc))
		}
		if g.NoteOverlay > 0 {
			fields = append(fields, fmt.Sprintf("note_overlay=%d", g.NoteOverlay))
		}
		if g.Note > 0 {
			fields = append(fields, fmt.Sprintf("note=%d", g.Note))
		}
		if g.ScopeRepo > 0 {
			fields = append(fields, fmt.Sprintf("scope_repo=%d", g.ScopeRepo))
		}
		if g.LongDesc > 0 {
			fields = append(fields, fmt.Sprintf("long_desc=%d", g.LongDesc))
		}
		if g.MetaExact > 0 {
			fields = append(fields, fmt.Sprintf("meta=%d", g.MetaExact))
		}
		if g.RawBonus > 0 {
			fields = append(fields, fmt.Sprintf("raw=%d", g.RawBonus))
		}
		fmt.Fprintf(&sb, " g%d(%s):%s(=%d)", i+1, g.Raw, strings.Join(fields, ","), g.Total)
	}
	if b.DiacriticBonus > 0 {
		fmt.Fprintf(&sb, " diacritic=%d", b.DiacriticBonus)
	}
	return sb.String()
}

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
	ID           string // canonical ID: profile:<name>, <distro>:<pkg>, community:<pkg>[:<repo_id>]
	Source       string // profile, catalog, community
	Name         string
	Version      string
	DepsCount    int
	Desc         string
	DescOverlay  string
	Note         string
	NoteOverlay  string
	Tags         string
	ManualTags   []string
	AutoTags     []string
	Installed    string   // for profile: primary source (local/cached/template/unused); for pkg: "-" or repo_id
	Sources      []string // for profile: aggregated directory sources (never includes "enabled")
	IsEnabled    bool     // for profile: true when present in local/profiles/<distro>/
	Extra        string   // for profile: conf path; for catalog: note+profiles; for community: repo_url
	RepoID       string
	RepoURL      string
	BaseScore    int
	Score        int
	Breakdown    ScoreBreakdown
	ProfileIndex int
}

// ProfileMeta holds runtime metadata for a profile entry matched via exact search.
type ProfileMeta struct {
	Sources   []string
	States    []string
	SyncState string
}

// Options configures a unified search query.
type Options struct {
	Query       string
	Distro      string
	Scope       string // all, profile, <distro>, community
	RepoFilter  string
	Profiles    []profile.Entry
	ProfileMeta []ProfileMeta
	Catalog     *catalog.Catalog
	KeywordMap  *catalog.KeywordMap
	DescOverlay catalog.DescOverlay
	Weights     *Weights // optional; defaults to DefaultWeights() when nil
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
	manualTags  []string
	autoTags    []string
	isPackage   bool
	scope       string
	repoID      string
	desc        string
	descOverlay string
	note        string
	noteOverlay string
	longDesc    string
	sources     []string
	states      []string
	syncState   string
	baseScore   int
	localBonus  int
}

// MaxProfileTags is the hard cap on len(ManualTags) + len(AutoTags) for profiles.
const MaxProfileTags = 12

// buildPkgTagIndex builds a package-name -> tags lookup map from official and community catalogs.
func buildPkgTagIndex(cat *catalog.Catalog) map[string][]string {
	if cat == nil {
		return nil
	}
	idx := make(map[string][]string, len(cat.Packages)+len(cat.Community))
	for _, p := range cat.Packages {
		if len(p.Tags) > 0 {
			idx[p.Package] = p.Tags
		}
	}
	for _, p := range cat.Community {
		if len(p.Tags) == 0 {
			continue
		}
		if _, exists := idx[p.Package]; !exists {
			idx[p.Package] = p.Tags
		}
	}
	return idx
}

// ComputeAutoTags derives runtime auto_tags for a profile from its DEPS, excluding manualTags,
// ordered by frequency descending (tie-broken alphabetically) and capped so
// len(manualTags) + len(autoTags) <= maxTotal.
func ComputeAutoTags(manualTags, deps []string, pkgTags map[string][]string, maxTotal int) []string {
	if len(deps) == 0 || len(pkgTags) == 0 {
		return nil
	}
	if maxTotal <= 0 {
		maxTotal = MaxProfileTags
	}
	rem := maxTotal - len(manualTags)
	if rem <= 0 {
		return nil
	}
	manualSet := make(map[string]bool, len(manualTags))
	for _, tg := range manualTags {
		manualSet[strings.ToLower(strings.TrimSpace(tg))] = true
	}
	freq := make(map[string]int)
	for _, dep := range deps {
		bare := dep
		if i := strings.IndexAny(bare, "<>="); i >= 0 {
			bare = bare[:i]
		}
		tags, ok := pkgTags[bare]
		if !ok {
			continue
		}
		seenPkg := make(map[string]bool, len(tags))
		for _, rawTag := range tags {
			tg := strings.ToLower(strings.TrimSpace(rawTag))
			if tg == "" || manualSet[tg] || seenPkg[tg] {
				continue
			}
			seenPkg[tg] = true
			freq[tg]++
		}
	}
	if len(freq) == 0 {
		return nil
	}
	type tagFreq struct {
		tag   string
		count int
	}
	list := make([]tagFreq, 0, len(freq))
	for tg, c := range freq {
		list = append(list, tagFreq{tag: tg, count: c})
	}
	sort.Slice(list, func(i, j int) bool {
		if list[i].count != list[j].count {
			return list[i].count > list[j].count
		}
		return list[i].tag < list[j].tag
	})
	if len(list) > rem {
		list = list[:rem]
	}
	out := make([]string, len(list))
	for i, it := range list {
		out[i] = it.tag
	}
	return out
}

func normalizeMetaValues(sources, states []string, syncState string) []string {
	out := make([]string, 0, len(sources)+len(states)+1)
	add := func(raw string) {
		v := strings.TrimSpace(raw)
		if v == "" || v == "-" {
			return
		}
		if f := catalog.FoldVI(v); f != "" && f != "-" {
			out = append(out, f)
		}
	}
	for _, s := range sources {
		add(s)
	}
	for _, s := range states {
		add(s)
	}
	add(syncState)
	return out
}

func scoreItem(item searchableItem, groups []TermGroup, queryRawTokens []string, hasDiacritics bool, w Weights) (int, ScoreBreakdown, bool) {
	bd := ScoreBreakdown{
		BaseScore:  item.baseScore,
		LocalBonus: item.localBonus,
		Total:      item.baseScore,
	}
	if len(groups) == 0 {
		return bd.Total, bd, true
	}

	nameF := catalog.FoldVI(item.name)
	manualTagsF := make([]string, 0, len(item.manualTags))
	for _, tg := range item.manualTags {
		if f := catalog.FoldVI(tg); f != "" {
			manualTagsF = append(manualTagsF, f)
		}
	}
	autoTagsF := make([]string, 0, len(item.autoTags))
	for _, tg := range item.autoTags {
		if f := catalog.FoldVI(tg); f != "" {
			autoTagsF = append(autoTagsF, f)
		}
	}
	allTagsF := make([]string, 0, len(manualTagsF)+len(autoTagsF))
	allTagsF = append(allTagsF, manualTagsF...)
	allTagsF = append(allTagsF, autoTagsF...)
	scopeF := catalog.FoldVI(item.scope)
	repoIDF := catalog.FoldVI(item.repoID)
	descF := catalog.FoldVI(item.desc)
	descOverlayF := catalog.FoldVI(item.descOverlay)
	noteF := catalog.FoldVI(item.note)
	noteOverlayF := catalog.FoldVI(item.noteOverlay)
	longDescF := catalog.FoldVI(item.longDesc)
	metaF := normalizeMetaValues(item.sources, item.states, item.syncState)

	totalScore := item.baseScore
	bd.Groups = make([]GroupBreakdown, 0, len(groups))

	for _, g := range groups {
		gb := GroupBreakdown{
			Raw:        g.Raw,
			IsExpanded: g.IsExpanded,
		}
		groupMatched := false

		for _, term := range g.Terms {
			if term.Value == "" {
				continue
			}
			if term.TagOnly {
				// #tag: exact tag element match only (never substring, never fuzzy, never other fields).
				hashScore := w.HashTagExact
				if hashScore <= 0 {
					hashScore = w.TagsExact
				}
				for _, tg := range manualTagsF {
					if tg == term.Value {
						groupMatched = true
						if gb.Tags < hashScore {
							gb.Tags = hashScore
						}
						break
					}
				}
				autoTagScore := w.AutoTagsExact
				if item.isPackage {
					// Packages carry their curated tags in AutoTags; keep #tag invariant (100).
					autoTagScore = hashScore
				}
				for _, tg := range autoTagsF {
					if tg == term.Value {
						groupMatched = true
						if gb.Tags < autoTagScore {
							gb.Tags = autoTagScore
						}
						break
					}
				}
				continue
			}

			allowFuzzy := !g.IsExpanded && len([]rune(term.Value)) >= 3

			// 1. name (max once per group)
			switch {
			case nameF == term.Value:
				groupMatched = true
				if gb.Name < w.NameExact {
					gb.Name = w.NameExact
				}
			case strings.HasPrefix(nameF, term.Value):
				groupMatched = true
				if gb.Name < w.NamePrefix {
					gb.Name = w.NamePrefix
				}
			case strings.Contains(nameF, term.Value):
				groupMatched = true
				if gb.Name < w.NameContains {
					gb.Name = w.NameContains
				}
			case allowFuzzy && subsequenceMatch(nameF, term.Value):
				groupMatched = true
				if gb.Name < w.NameFuzzy {
					gb.Name = w.NameFuzzy
				}
			}

			// 2. tags (max once per group; manual_tags weighted higher than profile auto_tags)
			for _, tg := range manualTagsF {
				switch {
				case tg == term.Value:
					groupMatched = true
					if gb.Tags < w.TagsExact {
						gb.Tags = w.TagsExact
					}
				case strings.Contains(tg, term.Value):
					groupMatched = true
					if gb.Tags < w.TagsContains {
						gb.Tags = w.TagsContains
					}
				case allowFuzzy && subsequenceMatch(tg, term.Value):
					groupMatched = true
					if gb.Tags < w.TagsContains {
						gb.Tags = w.TagsContains
					}
				}
			}
			autoScore := w.AutoTagsExact
			if item.isPackage {
				autoScore = w.TagsExact
			}
			for _, tg := range autoTagsF {
				switch {
				case tg == term.Value:
					groupMatched = true
					if gb.Tags < autoScore {
						gb.Tags = autoScore
					}
				case strings.Contains(tg, term.Value):
					groupMatched = true
					if gb.Tags < w.TagsContains {
						gb.Tags = w.TagsContains
					}
				case allowFuzzy && subsequenceMatch(tg, term.Value):
					groupMatched = true
					if gb.Tags < w.TagsContains {
						gb.Tags = w.TagsContains
					}
				}
			}

			// 3. desc_overlay (contains only, never fuzzy)
			if descOverlayF != "" && strings.Contains(descOverlayF, term.Value) {
				groupMatched = true
				if gb.DescOverlay < w.DescOverlay {
					gb.DescOverlay = w.DescOverlay
				}
			}

			// 4. desc (contains only, never fuzzy)
			if descF != "" && strings.Contains(descF, term.Value) {
				groupMatched = true
				if gb.Desc < w.Desc {
					gb.Desc = w.Desc
				}
			}

			// 4b. note_overlay (contains only, never fuzzy)
			if noteOverlayF != "" && strings.Contains(noteOverlayF, term.Value) {
				groupMatched = true
				if gb.NoteOverlay < w.NoteOverlay {
					gb.NoteOverlay = w.NoteOverlay
				}
			}

			// 4c. note (contains only, never fuzzy)
			if noteF != "" && strings.Contains(noteF, term.Value) {
				groupMatched = true
				if gb.Note < w.Note {
					gb.Note = w.Note
				}
			}

			// 5. scope / repo_id (contains only, never fuzzy)
			if (scopeF != "" && strings.Contains(scopeF, term.Value)) ||
				(repoIDF != "" && strings.Contains(repoIDF, term.Value)) {
				groupMatched = true
				if gb.ScopeRepo < w.ScopeRepo {
					gb.ScopeRepo = w.ScopeRepo
				}
			}

			// 6. long_desc (contains only, never fuzzy)
			if longDescF != "" && strings.Contains(longDescF, term.Value) {
				groupMatched = true
				if gb.LongDesc < w.LongDesc {
					gb.LongDesc = w.LongDesc
				}
			}

			// 7. metadata (sources, states, sync_state): exact element match only, case-insensitive, never contains/fuzzy.
			if term.Value != "-" {
				for _, mv := range metaF {
					if mv == term.Value {
						groupMatched = true
						if gb.MetaExact < w.MetaExact {
							gb.MetaExact = w.MetaExact
						}
						break
					}
				}
			}
		}

		if !groupMatched {
			return 0, ScoreBreakdown{}, false
		}
		if !g.IsExpanded {
			gb.RawBonus = w.RawTermBonus
		}
		gb.Total = gb.Name + gb.Tags + gb.DescOverlay + gb.Desc + gb.NoteOverlay + gb.Note + gb.ScopeRepo + gb.LongDesc + gb.MetaExact + gb.RawBonus
		totalScore += gb.Total
		bd.Groups = append(bd.Groups, gb)
	}

	if hasDiacritics && len(queryRawTokens) > 0 && w.ExactDiacriticBonus > 0 {
		rawAll := strings.ToLower(item.name + " " + strings.Join(allTagsF, " ") + " " + item.desc + " " + item.descOverlay + " " + item.note + " " + item.noteOverlay + " " + item.longDesc)
		if matchAllTokens(rawAll, queryRawTokens) {
			bd.DiacriticBonus = w.ExactDiacriticBonus
			totalScore += w.ExactDiacriticBonus
		}
	}

	bd.Total = totalScore
	return totalScore, bd, true
}

func compareNameAsc(a, b string) int {
	al, bl := strings.ToLower(a), strings.ToLower(b)
	if al != bl {
		if al < bl {
			return -1
		}
		return 1
	}
	if a != b {
		if a < b {
			return -1
		}
		return 1
	}
	return 0
}

// Run executes unified search and additive ranking across 7 fields using AND-of-OR + #tag filtering.
func Run(opts Options) []Result {
	scope := opts.Scope
	if scope == "" {
		scope = "all"
	}
	distro := opts.Distro
	if distro == "" {
		distro = "void"
	}
	w := DefaultWeights()
	if opts.Weights != nil {
		w = *opts.Weights
	}
	wantOfficial := scope == "all" || scope == distro || scope == "catalog"
	wantCommunity := scope == "all" || scope == "community" || scope == "catalog"

	groups := ParseQuery(opts.Query, opts.KeywordMap)
	queryRawLower := strings.ToLower(strings.TrimSpace(opts.Query))
	queryRawTokens := strings.Fields(queryRawLower)
	hasDiacritics := queryRawLower != "" && queryRawLower != catalog.FoldVI(queryRawLower)

	var results []Result
	pkgTagIndex := buildPkgTagIndex(opts.Catalog)

	if (scope == "all" || scope == "profiles" || scope == "profile") && opts.RepoFilter == "" {
		for idx, e := range opts.Profiles {
			descOv := opts.DescOverlay.Get("profile", e.Name)
			localBonus := 0
			if e.Source == "local" || slices.Contains(e.Sources, "local") {
				localBonus = w.BaseProfileLocal
			}
			baseScore := w.BaseProfile + localBonus
			var metaSources, metaStates []string
			var metaSync string
			if idx < len(opts.ProfileMeta) {
				metaSources = opts.ProfileMeta[idx].Sources
				metaStates = opts.ProfileMeta[idx].States
				metaSync = opts.ProfileMeta[idx].SyncState
			}
			if len(metaSources) == 0 {
				metaSources = e.Sources
			}
			manualTags := splitTagSlice(e.Profile.Tags)
			autoTags := ComputeAutoTags(manualTags, e.Profile.Deps, pkgTagIndex, MaxProfileTags)
			combinedTags := make([]string, 0, len(manualTags)+len(autoTags))
			combinedTags = append(combinedTags, manualTags...)
			combinedTags = append(combinedTags, autoTags...)
			item := searchableItem{
				name:        e.Name,
				manualTags:  manualTags,
				autoTags:    autoTags,
				scope:       "profile",
				repoID:      "",
				desc:        e.Profile.Desc,
				descOverlay: descOv,
				longDesc:    e.Profile.LongDesc,
				sources:     metaSources,
				states:      metaStates,
				syncState:   metaSync,
				baseScore:   baseScore,
				localBonus:  localBonus,
			}
			score, bd, ok := scoreItem(item, groups, queryRawTokens, hasDiacritics, w)
			if !ok {
				continue
			}
			depsCount := len(e.Profile.Deps)
			if depsCount == 0 && e.Profile.DepsCount > 0 {
				depsCount = e.Profile.DepsCount
			}
			results = append(results, Result{
				ID:           "profile:" + e.Name,
				Source:       "profile",
				Name:         e.Name,
				Version:      e.Profile.Version,
				DepsCount:    depsCount,
				Desc:         e.Profile.Desc,
				DescOverlay:  descOv,
				Tags:         strings.Join(combinedTags, ","),
				ManualTags:   manualTags,
				AutoTags:     autoTags,
				Installed:    e.Source,
				Sources:      e.Sources,
				IsEnabled:    e.IsEnabled,
				Extra:        e.Conf,
				BaseScore:    baseScore,
				Score:        score,
				Breakdown:    bd,
				ProfileIndex: idx,
			})
		}
	}

	if opts.Catalog != nil && wantOfficial && opts.RepoFilter == "" {
		for _, p := range opts.Catalog.Packages {
			ov := opts.DescOverlay.Lookup(distro, distro, p.RepoID, p.Package)
			baseScore := w.BaseOfficial
			item := searchableItem{
				name:        p.Package,
				autoTags:    p.Tags,
				isPackage:   true,
				scope:       distro,
				repoID:      p.RepoID,
				desc:        p.Desc,
				descOverlay: ov.DescOverlay,
				note:        p.Note,
				noteOverlay: ov.NoteOverlay,
				longDesc:    p.LongDesc,
				baseScore:   baseScore,
			}
			score, bd, ok := scoreItem(item, groups, queryRawTokens, hasDiacritics, w)
			if !ok {
				continue
			}
			results = append(results, Result{
				ID:           distro + ":" + p.Package,
				Source:       "catalog",
				Name:         p.Package,
				Desc:         p.Desc,
				DescOverlay:  ov.DescOverlay,
				Note:         p.Note,
				NoteOverlay:  ov.NoteOverlay,
				Tags:         strings.Join(p.Tags, ","),
				AutoTags:     slices.Clone(p.Tags),
				Installed:    "-",
				Extra:        strings.TrimSpace(p.RepoURL),
				RepoID:       p.RepoID,
				RepoURL:      p.RepoURL,
				BaseScore:    baseScore,
				Score:        score,
				Breakdown:    bd,
				ProfileIndex: -1,
			})
		}
	}

	if opts.Catalog != nil && wantCommunity {
		for _, p := range opts.Catalog.Community {
			if opts.RepoFilter != "" && !strings.EqualFold(p.RepoID, opts.RepoFilter) {
				continue
			}
			ov := opts.DescOverlay.Lookup(distro, "community", p.RepoID, p.Package)
			baseScore := w.BaseCommunity
			item := searchableItem{
				name:        p.Package,
				autoTags:    p.Tags,
				isPackage:   true,
				scope:       "community",
				repoID:      p.RepoID,
				desc:        p.Desc,
				descOverlay: ov.DescOverlay,
				note:        p.Note,
				noteOverlay: ov.NoteOverlay,
				longDesc:    p.LongDesc,
				baseScore:   baseScore,
			}
			score, bd, ok := scoreItem(item, groups, queryRawTokens, hasDiacritics, w)
			if !ok {
				continue
			}
			extra := p.RepoID
			if p.RepoURL != "" {
				extra = p.RepoID + " " + p.RepoURL
			}
			id := "community:" + p.Package
			if p.RepoID != "" {
				id += ":" + p.RepoID
			}
			results = append(results, Result{
				ID:           id,
				Source:       "community",
				Name:         p.Package,
				Desc:         p.Desc,
				DescOverlay:  ov.DescOverlay,
				Note:         p.Note,
				NoteOverlay:  ov.NoteOverlay,
				Tags:         strings.Join(p.Tags, ","),
				Installed:    p.RepoID,
				Extra:        extra,
				RepoID:       p.RepoID,
				RepoURL:      p.RepoURL,
				BaseScore:    baseScore,
				Score:        score,
				Breakdown:    bd,
				ProfileIndex: -1,
			})
		}
	}

	emptyQuery := len(groups) == 0
	sort.SliceStable(results, func(i, j int) bool {
		ri, rj := results[i], results[j]
		if emptyQuery {
			if ri.BaseScore != rj.BaseScore {
				return ri.BaseScore > rj.BaseScore
			}
			if cmp := compareNameAsc(ri.Name, rj.Name); cmp != 0 {
				return cmp < 0
			}
			return ri.ID < rj.ID
		}
		if ri.Score != rj.Score {
			return ri.Score > rj.Score
		}
		if ri.BaseScore != rj.BaseScore {
			return ri.BaseScore > rj.BaseScore
		}
		if len(ri.Name) != len(rj.Name) {
			return len(ri.Name) < len(rj.Name)
		}
		if cmp := compareNameAsc(ri.Name, rj.Name); cmp != 0 {
			return cmp < 0
		}
		return ri.ID < rj.ID
	})

	return results
}
