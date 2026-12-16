// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package main

import (
	"bufio"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"pnix-core/internal/catalog"
	"pnix-core/internal/format"
	"pnix-core/internal/preview"
	"pnix-core/internal/profile"
	"pnix-core/internal/recommend"
	"pnix-core/internal/search"
)

func envOr(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

func resolveProfilesRoot() string {
	if v := os.Getenv("PNIX_PROFILES_ROOT"); v != "" {
		return v
	}
	pnixRoot := os.Getenv("PNIX_ROOT")
	if pnixRoot == "" {
		return ""
	}
	for _, cand := range []string{
		pnixRoot,
		filepath.Join(pnixRoot, "pnix-profiles"),
		filepath.Join(pnixRoot, "..", "pnix-profiles"),
	} {
		for _, sub := range []string{"cached_profiles", "catalog", "templates"} {
			if st, err := os.Stat(filepath.Join(cand, sub)); err == nil && st.IsDir() {
				return cand
			}
		}
	}
	return pnixRoot
}

func resolveLocalRoot() string {
	if v := os.Getenv("PNIX_LOCAL_PROFILES_ROOT"); v != "" {
		return v
	}
	xdg := os.Getenv("XDG_CONFIG_HOME")
	if xdg == "" {
		home, _ := os.UserHomeDir()
		xdg = filepath.Join(home, ".config")
	}
	return filepath.Join(xdg, "pnix", "local")
}

func loadKeywordMap(profilesRoot string) *catalog.KeywordMap {
	path := os.Getenv("PNIX_KEYWORD_MAP_FILE")
	if path == "" && profilesRoot != "" {
		path = filepath.Join(profilesRoot, "catalog", "keyword-map.tsv")
	}
	km, _ := catalog.LoadKeywordMap(path)
	return km
}

func main() {
	if len(os.Args) < 2 {
		fmt.Fprintln(os.Stderr, "usage: pnix-core <list|search|pick|preview|recommend> [flags]")
		os.Exit(2)
	}
	cmd := os.Args[1]
	args := os.Args[2:]

	var err error
	switch cmd {
	case "list":
		err = cmdList(args)
	case "search":
		err = cmdSearch(args)
	case "pick":
		err = cmdPick(args)
	case "preview":
		err = cmdPreview(args)
	case "recommend":
		err = cmdRecommend(args)
	default:
		fmt.Fprintf(os.Stderr, "pnix-core: unknown subcommand %q\n", cmd)
		os.Exit(2)
	}
	if err != nil {
		fmt.Fprintf(os.Stderr, "pnix-core %s: %v\n", cmd, err)
		os.Exit(1)
	}
}

func cmdList(args []string) error {
	fs := flag.NewFlagSet("list", flag.ContinueOnError)
	distro := fs.String("distro", envOr("PNIX_DISTRO", "void"), "distro name")
	sourceFilter := fs.String("source", "available", "source filter")
	includeAll := fs.Bool("all", false, "include shadowed entries")
	query := fs.String("query", "", "search query")
	outFormat := fs.String("format", "tsv", "output format: tsv|table|fzf")
	if err := fs.Parse(args); err != nil {
		return err
	}

	profilesRoot := resolveProfilesRoot()
	localRoot := resolveLocalRoot()
	entries, err := profile.Discover(profile.DiscoverOptions{
		Distro:       *distro,
		ProfilesRoot: profilesRoot,
		LocalRoot:    localRoot,
		SourceFilter: *sourceFilter,
		IncludeAll:   *includeAll,
	})
	if err != nil {
		return err
	}

	if *query != "" {
		km := loadKeywordMap(profilesRoot)
		results := search.Run(search.Options{
			Query:      *query,
			Scope:      "profiles",
			Profiles:   entries,
			KeywordMap: km,
		})
		byKey := make(map[string]profile.Entry, len(entries))
		for _, e := range entries {
			byKey[e.Source+"\t"+e.Name] = e
		}
		var filtered []profile.Entry
		for _, r := range results {
			if e, ok := byKey[r.Installed+"\t"+r.Name]; ok {
				filtered = append(filtered, e)
			}
		}
		entries = filtered
	}

	switch *outFormat {
	case "tsv":
		for _, e := range entries {
			fmt.Printf("%s\t%s\t%s\t%s\n", e.Source, e.Name, e.Path, e.Conf)
		}
	case "fzf":
		for _, e := range entries {
			fmt.Printf("%s\t%s\t%s\t%s\t%s\n", e.Name, e.Source, e.Profile.Desc, e.Profile.Tags, e.Conf)
		}
	case "table":
		headers := []string{"SOURCE", "NAME", "VERSION", "DEPS", "DESC"}
		var rows [][]string
		for _, e := range entries {
			ver := e.Profile.Version
			if ver == "" {
				ver = "-"
			}
			desc := e.Profile.Desc
			if desc == "" {
				desc = "-"
			}
			rows = append(rows, []string{
				e.Source, e.Name, ver, fmt.Sprintf("%d", len(e.Profile.Deps)), desc,
			})
		}
		fmt.Print(format.AlignTable(headers, rows, true))
	}
	return nil
}

func cmdSearch(args []string) error {
	// Allow positional query before flags (e.g. `pnix-core search "browser" --repo librewolf`).
	var flagArgs, posArgs []string
	for i := 0; i < len(args); i++ {
		if strings.HasPrefix(args[i], "-") {
			flagArgs = append(flagArgs, args[i])
			if !strings.Contains(args[i], "=") && args[i] != "--all" && args[i] != "-all" && i+1 < len(args) {
				i++
				flagArgs = append(flagArgs, args[i])
			}
		} else {
			posArgs = append(posArgs, args[i])
		}
	}
	fs := flag.NewFlagSet("search", flag.ContinueOnError)
	distro := fs.String("distro", envOr("PNIX_DISTRO", "void"), "distro name")
	scope := fs.String("scope", "all", "all|profiles|catalog|community")
	repoFilter := fs.String("repo", "", "community repo_id filter")
	includeAll := fs.Bool("all", false, "include shadowed profiles")
	outFormat := fs.String("format", "tsv", "tsv|table|fzf")
	queryFlag := fs.String("query", "", "query string")
	if err := fs.Parse(flagArgs); err != nil {
		return err
	}

	query := *queryFlag
	if query == "" && len(posArgs) > 0 {
		query = strings.Join(posArgs, " ")
	}

	profilesRoot := resolveProfilesRoot()
	localRoot := resolveLocalRoot()
	entries, err := profile.Discover(profile.DiscoverOptions{
		Distro:       *distro,
		ProfilesRoot: profilesRoot,
		LocalRoot:    localRoot,
		SourceFilter: "available",
		IncludeAll:   *includeAll,
	})
	if err != nil {
		return err
	}
	cat, err := catalog.Load(profilesRoot, *distro, os.Getenv("PNIX_CATALOG_FILE"))
	if err != nil {
		return err
	}
	km := loadKeywordMap(profilesRoot)

	results := search.Run(search.Options{
		Query:      query,
		Scope:      *scope,
		RepoFilter: *repoFilter,
		Profiles:   entries,
		Catalog:    cat,
		KeywordMap: km,
	})

	switch *outFormat {
	case "tsv":
		for _, r := range results {
			fmt.Printf("%s\t%s\t%s\t%s\t%s\t%s\n", r.Source, r.Name, r.Desc, r.Tags, r.Installed, r.Extra)
		}
	case "fzf":
		for _, r := range results {
			fmt.Printf("[%s]\t%s\t%s\t%s\t%s\t%s\n", r.Source, r.Name, r.Desc, r.Tags, r.Installed, r.Extra)
		}
	case "table":
		headers := []string{"SOURCE", "NAME", "DESC", "TAGS", "STATUS"}
		var rows [][]string
		for _, r := range results {
			rows = append(rows, []string{r.Source, r.Name, r.Desc, r.Tags, r.Installed})
		}
		fmt.Print(format.AlignTable(headers, rows, true))
	}
	return nil
}

func cmdPick(args []string) error {
	fs := flag.NewFlagSet("pick", flag.ContinueOnError)
	distro := fs.String("distro", envOr("PNIX_DISTRO", "void"), "distro name")
	sourceFilter := fs.String("source", "enabled", "enabled|available|all|local|cached")
	query := fs.String("query", "", "search query")
	outFormat := fs.String("format", "fzf", "fzf|tsv")
	if err := fs.Parse(args); err != nil {
		return err
	}

	profilesRoot := resolveProfilesRoot()
	localRoot := resolveLocalRoot()
	entries, err := profile.Discover(profile.DiscoverOptions{
		Distro:       *distro,
		ProfilesRoot: profilesRoot,
		LocalRoot:    localRoot,
		SourceFilter: *sourceFilter,
		IncludeAll:   false,
	})
	if err != nil {
		return err
	}

	km := loadKeywordMap(profilesRoot)
	if *query != "" {
		results := search.Run(search.Options{
			Query:      *query,
			Scope:      "profiles",
			Profiles:   entries,
			KeywordMap: km,
		})
		byKey := make(map[string]profile.Entry, len(entries))
		for _, e := range entries {
			byKey[e.Source+"\t"+e.Name] = e
		}
		var filtered []profile.Entry
		for _, r := range results {
			if e, ok := byKey[r.Installed+"\t"+r.Name]; ok {
				filtered = append(filtered, e)
			}
		}
		entries = filtered
	}

	for _, e := range entries {
		if *outFormat == "fzf" {
			// Columns 1..2 visible (name, source); column 3 hidden searchable tags+desc
			fmt.Printf("%s\t%s\t%s %s\n", e.Name, e.Source, e.Profile.Tags, e.Profile.Desc)
		} else {
			fmt.Printf("%s\t%s\t%s\t%s\n", e.Source, e.Name, e.Path, e.Conf)
		}
	}
	return nil
}

func cmdPreview(args []string) error {
	fs := flag.NewFlagSet("preview", flag.ContinueOnError)
	kind := fs.String("kind", "profile", "profile|package")
	target := fs.String("target", "", "profile or package name")
	repoURL := fs.String("repo-url", "", "community repo URL")
	cfg := fs.String("config", "", "pnix.fzf.conf path")
	distro := fs.String("distro", envOr("PNIX_DISTRO", "void"), "distro name")
	if err := fs.Parse(args); err != nil {
		return err
	}

	profilesRoot := resolveProfilesRoot()
	localRoot := resolveLocalRoot()
	entries, _ := profile.Discover(profile.DiscoverOptions{
		Distro:       *distro,
		ProfilesRoot: profilesRoot,
		LocalRoot:    localRoot,
		SourceFilter: "all",
		IncludeAll:   false,
	})
	cat, _ := catalog.Load(profilesRoot, *distro, os.Getenv("PNIX_CATALOG_FILE"))

	out, err := preview.Render(preview.Options{
		Kind:       *kind,
		Target:     *target,
		RepoURL:    *repoURL,
		ConfigFile: *cfg,
		PnixRoot:   os.Getenv("PNIX_ROOT"),
		Backend:    envOr("PNIX_BACKEND", "xbps"),
		Profiles:   entries,
		Catalog:    cat,
	})
	if err != nil {
		return err
	}
	fmt.Print(out)
	return nil
}

func cmdRecommend(args []string) error {
	fs := flag.NewFlagSet("recommend", flag.ContinueOnError)
	target := fs.String("target", "", "source profile name")
	distro := fs.String("distro", envOr("PNIX_DISTRO", "void"), "distro name")
	limit := fs.Int("limit", 5, "max results")
	depth := fs.Int("depth", 1, "chain depth (1 or 2)")
	kind := fs.String("kind", "all", "all|profile|package")
	includeInstalled := fs.Bool("include-installed", false, "include already installed")
	noFallback := fs.Bool("no-fallback", false, "disable similarity fallback")
	installedFile := fs.String("installed-file", "", "file with installed package names")
	token := fs.String("token", os.Getenv("PNIX_TOKEN"), "pnix token")
	outFormat := fs.String("format", "tsv", "tsv")
	if err := fs.Parse(args); err != nil {
		return err
	}

	profilesRoot := resolveProfilesRoot()
	localRoot := resolveLocalRoot()
	entries, err := profile.Discover(profile.DiscoverOptions{
		Distro:       *distro,
		ProfilesRoot: profilesRoot,
		LocalRoot:    localRoot,
		SourceFilter: "available",
		IncludeAll:   false,
	})
	if err != nil {
		return err
	}
	cat, err := catalog.Load(profilesRoot, *distro, os.Getenv("PNIX_CATALOG_FILE"))
	if err != nil {
		return err
	}
	recFile := os.Getenv("PNIX_RECOMMEND_FILE")
	if recFile == "" && profilesRoot != "" {
		recFile = filepath.Join(profilesRoot, "catalog", "recommend.tsv")
	}
	var rules []recommend.Rule
	if recFile != "" {
		if _, statErr := os.Stat(recFile); statErr == nil {
			rules, err = recommend.LoadRules(recFile)
			if err != nil {
				return err
			}
		}
	}

	instSet := make(map[string]bool)
	if *installedFile != "" {
		if f, err := os.Open(*installedFile); err == nil {
			sc := bufio.NewScanner(f)
			for sc.Scan() {
				if line := strings.TrimSpace(sc.Text()); line != "" {
					instSet[line] = true
				}
			}
			f.Close()
		}
	}

	items, err := recommend.Chain(recommend.Options{
		Target:           *target,
		Limit:            *limit,
		Depth:            *depth,
		Kind:             *kind,
		IncludeInstalled: *includeInstalled,
		NoFallback:       *noFallback,
		InstalledSet:     instSet,
		Token:            *token,
		Profiles:         entries,
		Catalog:          cat,
		Rules:            rules,
	})
	if err != nil {
		return err
	}
	_ = outFormat
	for _, it := range items {
		fmt.Printf("%s\t%s\t%d\t%s\t%s\t%s\n", it.TargetKind, it.Target, it.Score, it.ReasonKey, it.Origin, it.Desc)
	}
	return nil
}
