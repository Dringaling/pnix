// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package main

import (
	"bufio"
	"flag"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"slices"
	"strings"

	"pnix-core/internal/catalog"
	"pnix-core/internal/config"
	"pnix-core/internal/entry"
	"pnix-core/internal/format"
	"pnix-core/internal/i18n"
	"pnix-core/internal/preview"
	"pnix-core/internal/profile"
	"pnix-core/internal/recommend"
	"pnix-core/internal/search"
	"pnix-core/internal/views"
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
		fmt.Fprintln(os.Stderr, "usage: pnix-core <query|list|search|pick|preview|recommend> [flags]")
		os.Exit(2)
	}
	cmd := os.Args[1]
	args := os.Args[2:]

	var err error
	switch cmd {
	case "query":
		err = cmdQuery(args)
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

func resolveConfigDir() string {
	xdg := os.Getenv("XDG_CONFIG_HOME")
	if xdg == "" {
		home, _ := os.UserHomeDir()
		xdg = filepath.Join(home, ".config")
	}
	return filepath.Join(xdg, "pnix")
}

func resolvePnixRoot() string {
	if v := os.Getenv("PNIX_ROOT"); v != "" {
		if _, statErr := os.Stat(filepath.Join(v, "views.tsv")); statErr == nil {
			return v
		}
	}
	if exe, err := os.Executable(); err == nil {
		if realExe, symErr := filepath.EvalSymlinks(exe); symErr == nil {
			exe = realExe
		}
		// Binary lives in <pnix-cores>/libexec/pnix-core.
		cand := filepath.Dir(filepath.Dir(exe))
		if _, statErr := os.Stat(filepath.Join(cand, "views.tsv")); statErr == nil {
			return cand
		}
	}
	return os.Getenv("PNIX_ROOT")
}

func loadCoreConfig(pnixRoot string) (config.Config, error) {
	defaultFile := ""
	localFile := ""
	if pnixRoot != "" {
		defaultFile = filepath.Join(pnixRoot, ".pnix.config")
		localFile = filepath.Join(pnixRoot, ".pnix.local.config")
	}
	overrideFile := os.Getenv("PNIX_CONFIG_FILE")
	if overrideFile == "" {
		overrideFile = filepath.Join(resolveConfigDir(), "config")
	}
	return config.Load(config.LoadOptions{
		DefaultFile:  defaultFile,
		LocalFile:    localFile,
		OverrideFile: overrideFile,
	})
}

func loadCoreViews(pnixRoot string) (*views.Config, error) {
	defaultPath := ""
	if pnixRoot != "" {
		defaultPath = filepath.Join(pnixRoot, "views.tsv")
	}
	localPath := filepath.Join(resolveConfigDir(), "views.tsv")
	return views.Load(defaultPath, localPath)
}

func cmdPreview(args []string) error {
	fs := flag.NewFlagSet("preview", flag.ContinueOnError)
	idFlag := fs.String("id", "", "entry payload ID (scope:name[:token[:repo_id]])")
	frontend := fs.String("frontend", "all", "frontend name for views.tsv")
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

	if *idFlag != "" {
		return cmdPreviewByID(*idFlag, *frontend, *distro, entries, cat)
	}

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

func cmdPreviewByID(id, frontend, distro string, profiles []profile.Entry, cat *catalog.Catalog) error {
	pnixRoot := resolvePnixRoot()
	coreCfg, err := loadCoreConfig(pnixRoot)
	if err != nil {
		return err
	}
	vcfg, err := loadCoreViews(pnixRoot)
	if err != nil {
		return err
	}
	fields, err := vcfg.Resolve("fzf_preview", frontend)
	if err != nil {
		return err
	}
	reqKeys := make([]string, 0, len(fields)+2)
	for _, f := range fields {
		reqKeys = append(reqKeys, i18n.FieldKey(f))
	}
	reqKeys = append(reqKeys, "msg.core_bool_yes", "msg.core_bool_no")
	langCat, err := i18n.Load(filepath.Join(pnixRoot, "lang"), coreCfg.Lang, reqKeys)
	if err != nil {
		return err
	}

	scope, name, token, repoID := entry.ParseID(id)
	var e entry.Entry
	found := false

	if scope == "profile" {
		for _, pe := range profiles {
			if pe.Name == name || pe.Profile.Name == name {
				hooksPath := strings.TrimSuffix(pe.Conf, ".conf") + "-hooks.sh"
				snapTok, snapStat := lookupSnapshotInfo(resolveStateDir(), distro, pe.Name)
				effToken := token
				if effToken == "" && snapTok != "" {
					effToken = snapTok
				}
				effSnap := ""
				if snapStat == "valid" || snapStat == "corrupt" {
					effSnap = snapStat
				}
				e = entry.Entry{
					ID:        id,
					Scope:     "profile",
					Name:      pe.Name,
					Sources:   slices.Clone(pe.Sources),
					Token:     effToken,
					Snapshot:  effSnap,
					Desc:      pe.Profile.Desc,
					LongDesc:  pe.Profile.LongDesc,
					Tags:      strings.Fields(pe.Profile.Tags),
					Version:   pe.Profile.Version,
					ConfPath:  pe.Conf,
					HooksPath: hooksPath,
				}
				if snapStat == "valid" || snapTok != "" {
					e.States = append(e.States, "installed")
				}
				if pe.IsEnabled {
					e.States = append(e.States, "enabled")
				}
				e.ApplyPriorities(coreCfg)
				if err := preview.LoadDetails(&e); err != nil {
					return err
				}
				found = true
				break
			}
		}
	} else if cat != nil {
		if scope == "community" {
			for _, cp := range cat.Community {
				if cp.Package == name && (repoID == "" || strings.EqualFold(cp.RepoID, repoID)) {
					e = entry.Entry{
						ID:       id,
						Scope:    "community",
						Name:     cp.Package,
						Desc:     cp.Desc,
						LongDesc: cp.LongDesc,
						Tags:     strings.Fields(cp.Tags),
						Version:  "-",
						RepoID:   cp.RepoID,
						RepoURL:  cp.RepoURL,
					}
					e.ApplyPriorities(coreCfg)
					found = true
					break
				}
			}
		} else {
			for _, pk := range cat.Packages {
				if pk.Package == name {
					e = entry.Entry{
						ID:      id,
						Scope:   distro,
						Name:    pk.Package,
						Desc:    pk.Desc,
						Tags:    strings.Fields(pk.Tags),
						Version: "-",
						Notes:   pk.Note,
					}
					e.ApplyPriorities(coreCfg)
					found = true
					break
				}
			}
		}
	}

	if !found {
		return fmt.Errorf("entry not found: %s", id)
	}
	return preview.RenderEntry(os.Stdout, e, fields, langCat)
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

type installedInfo struct {
	State    string
	Token    string
	Snapshot string
}

func resolveStateDir() string {
	if v := os.Getenv("PNIX_STATE_DIR"); v != "" {
		return v
	}
	xdg := os.Getenv("XDG_STATE_HOME")
	if xdg == "" {
		home, _ := os.UserHomeDir()
		xdg = filepath.Join(home, ".local", "state")
	}
	return filepath.Join(xdg, "pnix")
}

func lookupSnapshotInfo(stateDir, distro, name string) (token, snapshot string) {
	if stateDir == "" || distro == "" || name == "" {
		return "", ""
	}
	metaPath := filepath.Join(stateDir, distro, "installed", name, "meta")
	data, err := os.ReadFile(metaPath)
	if err != nil {
		if os.IsNotExist(err) {
			return "", "missing"
		}
		return "", "corrupt"
	}
	var tok, hash string
	for _, line := range strings.Split(string(data), "\n") {
		line = strings.TrimSpace(line)
		if strings.HasPrefix(line, "TOKEN=") {
			tok = strings.TrimSpace(strings.TrimPrefix(line, "TOKEN="))
		} else if strings.HasPrefix(line, "SNAPSHOT_HASH=") {
			hash = strings.TrimSpace(strings.TrimPrefix(line, "SNAPSHOT_HASH="))
		}
	}
	if hash == "" {
		return tok, "corrupt"
	}
	return tok, "valid"
}

func readInstalledLines(r io.Reader) (map[string]installedInfo, error) {
	out := make(map[string]installedInfo)
	sc := bufio.NewScanner(r)
	for sc.Scan() {
		raw := strings.TrimRight(sc.Text(), "\r\n")
		if strings.TrimSpace(raw) == "" {
			continue
		}
		parts := strings.Split(raw, "\t")
		name := strings.TrimSpace(parts[0])
		if name == "" {
			continue
		}
		info := installedInfo{State: "installed"}
		if len(parts) >= 2 && strings.TrimSpace(parts[1]) != "" && strings.TrimSpace(parts[1]) != "-" {
			info.State = strings.TrimSpace(parts[1])
		}
		if len(parts) >= 3 && strings.TrimSpace(parts[2]) != "" && strings.TrimSpace(parts[2]) != "-" {
			info.Token = strings.TrimSpace(parts[2])
		}
		if len(parts) >= 4 && strings.TrimSpace(parts[3]) != "" && strings.TrimSpace(parts[3]) != "-" {
			info.Snapshot = strings.TrimSpace(parts[3])
		}
		if _, exists := out[name]; !exists {
			out[name] = info
		}
	}
	if err := sc.Err(); err != nil {
		return nil, fmt.Errorf("read installed lines: %w", err)
	}
	return out, nil
}

func readNameLines(r io.Reader) (map[string]bool, []string, error) {
	seen := make(map[string]bool)
	var order []string
	sc := bufio.NewScanner(r)
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if line == "" {
			continue
		}
		if idx := strings.IndexByte(line, '\t'); idx >= 0 {
			line = strings.TrimSpace(line[:idx])
		}
		if line == "" || seen[line] {
			continue
		}
		seen[line] = true
		order = append(order, line)
	}
	if err := sc.Err(); err != nil {
		return nil, nil, fmt.Errorf("read candidate lines: %w", err)
	}
	return seen, order, nil
}

func validateQueryFlags(distro, scope, source, state string, hasBackendData bool) error {
	switch scope {
	case "profile", distro, "community", "all":
	default:
		return fmt.Errorf("invalid --scope %q (expected profile|%s|community|all)", scope, distro)
	}
	switch source {
	case "local", "cached", "template", "unused", "available", "all":
	default:
		return fmt.Errorf("invalid --source %q (expected local|cached|template|unused|available|all)", source)
	}
	switch state {
	case "legacy-token", "old-token", "installed", "enabled", "all":
	default:
		return fmt.Errorf("invalid --state %q (expected legacy-token|old-token|installed|enabled|all)", state)
	}
	if (state == "installed" || state == "old-token" || state == "legacy-token") && !hasBackendData {
		return fmt.Errorf("--state %s requires --installed-stdin, --installed-file, or --candidates-file", state)
	}
	return nil
}

func cmdQuery(args []string) error {
	return cmdQueryTo(args, os.Stdout)
}

func cmdQueryTo(args []string, out io.Writer) error {
	fs := flag.NewFlagSet("query", flag.ContinueOnError)
	distro := fs.String("distro", envOr("PNIX_DISTRO", "void"), "distro name")
	scope := fs.String("scope", "all", "profile|<distro>|community|all")
	sourceFilter := fs.String("source", "available", "local|cached|template|unused|available|all")
	stateFilter := fs.String("state", "all", "legacy-token|old-token|installed|enabled|all")
	frontend := fs.String("frontend", "", "frontend name for views.tsv (e.g. list, search)")
	mode := fs.String("mode", "", "view mode (fzf_list|plain)")
	columnsFlag := fs.String("columns", "", "comma-separated columns (overrides views.tsv)")
	width := fs.Int("width", 120, "terminal width for table rendering")
	outFormat := fs.String("format", "table", "table|fzf|tsv")
	query := fs.String("query", "", "search query")
	repoFilter := fs.String("repo", "", "community repo_id filter")
	installedStdin := fs.Bool("installed-stdin", false, "read installed profile info from stdin")
	installedFile := fs.String("installed-file", "", "read installed profile info from file")
	candidatesStdin := fs.Bool("candidates-stdin", false, "restrict candidates to names from stdin")
	candidatesFile := fs.String("candidates-file", "", "restrict candidates to names from file")
	expandTerms := fs.Bool("expand-terms", false, "print expanded English keywords from keyword-map.tsv and exit")
	explain := fs.Bool("explain", false, "print normalized query and expanded English terms and exit")
	noMap := fs.Bool("no-map", false, "disable keyword-map.tsv expansion")
	if err := fs.Parse(args); err != nil {
		return err
	}

	if *expandTerms || *explain {
		profilesRoot := resolveProfilesRoot()
		var terms []string
		if !*noMap && *query != "" {
			km := loadKeywordMap(profilesRoot)
			terms = km.Expand(*query)
		}
		if *expandTerms {
			for _, t := range terms {
				fmt.Fprintln(out, t)
			}
			return nil
		}
		pnixRoot := resolvePnixRoot()
		coreCfg, err := loadCoreConfig(pnixRoot)
		if err != nil {
			return err
		}
		reqKeys := []string{
			"msg.keyword_explain_query",
			"msg.keyword_explain_normalized",
			"msg.keyword_explain_english",
		}
		langCat, err := i18n.Load(filepath.Join(pnixRoot, "lang"), coreCfg.Lang, reqKeys)
		if err != nil {
			return err
		}
		qFmt, err := langCat.Get("msg.keyword_explain_query")
		if err != nil {
			return err
		}
		normFmt, err := langCat.Get("msg.keyword_explain_normalized")
		if err != nil {
			return err
		}
		enFmt, err := langCat.Get("msg.keyword_explain_english")
		if err != nil {
			return err
		}
		norm := catalog.Normalize(*query)
		enVal := "-"
		if len(terms) > 0 {
			enVal = strings.Join(terms, ",")
		}
		fmt.Fprintf(out, qFmt+"\n", *query)
		fmt.Fprintf(out, normFmt+"\n", norm)
		fmt.Fprintf(out, enFmt+"\n", enVal)
		return nil
	}

	hasBackendData := *installedStdin || *installedFile != "" || *candidatesStdin || *candidatesFile != ""
	if err := validateQueryFlags(*distro, *scope, *sourceFilter, *stateFilter, hasBackendData); err != nil {
		return err
	}

	pnixRoot := resolvePnixRoot()
	coreCfg, err := loadCoreConfig(pnixRoot)
	if err != nil {
		return err
	}

	profilesRoot := resolveProfilesRoot()
	localRoot := resolveLocalRoot()

	discoverSource := *sourceFilter
	if *stateFilter == "installed" && discoverSource == "available" {
		discoverSource = "all"
	}
	entries, err := profile.Discover(profile.DiscoverOptions{
		Distro:       *distro,
		ProfilesRoot: profilesRoot,
		LocalRoot:    localRoot,
		SourceFilter: discoverSource,
		IncludeAll:   false,
	})
	if err != nil {
		return fmt.Errorf("discover profiles: %w", err)
	}

	if *stateFilter == "enabled" {
		var enabledOnly []profile.Entry
		for _, e := range entries {
			if e.IsEnabled {
				enabledOnly = append(enabledOnly, e)
			}
		}
		entries = enabledOnly
	}

	var installedMap map[string]installedInfo
	if *installedFile != "" {
		f, openErr := os.Open(*installedFile)
		if openErr != nil {
			return fmt.Errorf("open installed file %s: %w", *installedFile, openErr)
		}
		installedMap, err = readInstalledLines(f)
		_ = f.Close()
		if err != nil {
			return err
		}
	} else if *installedStdin {
		installedMap, err = readInstalledLines(os.Stdin)
		if err != nil {
			return err
		}
	}

	var candSet map[string]bool
	var candOrder []string
	if *candidatesFile != "" {
		f, openErr := os.Open(*candidatesFile)
		if openErr != nil {
			return fmt.Errorf("open candidates file %s: %w", *candidatesFile, openErr)
		}
		candSet, candOrder, err = readNameLines(f)
		_ = f.Close()
		if err != nil {
			return err
		}
	} else if *candidatesStdin {
		candSet, candOrder, err = readNameLines(os.Stdin)
		if err != nil {
			return err
		}
	}

	if candSet != nil {
		byName := make(map[string]profile.Entry, len(entries))
		for _, e := range entries {
			if _, exists := byName[e.Name]; !exists {
				byName[e.Name] = e
			}
		}
		var restricted []profile.Entry
		for _, name := range candOrder {
			if e, ok := byName[name]; ok {
				restricted = append(restricted, e)
			} else {
				restricted = append(restricted, profile.Entry{
					Name:    name,
					Profile: profile.Profile{Name: name},
				})
			}
		}
		entries = restricted
	}

	if (*stateFilter == "installed" || *stateFilter == "old-token" || *stateFilter == "legacy-token") && installedMap != nil {
		var filtered []profile.Entry
		for _, e := range entries {
			if info, ok := installedMap[e.Name]; ok {
				if *stateFilter == "installed" || info.State == *stateFilter {
					filtered = append(filtered, e)
				}
			}
		}
		entries = filtered
	}

	var cat *catalog.Catalog
	if *scope != "profile" {
		cat, err = catalog.Load(profilesRoot, *distro, os.Getenv("PNIX_CATALOG_FILE"))
		if err != nil {
			return fmt.Errorf("load catalog: %w", err)
		}
	}
	var km *catalog.KeywordMap
	if !*noMap {
		km = loadKeywordMap(profilesRoot)
	}

	results := search.Run(search.Options{
		Query:      *query,
		Distro:     *distro,
		Scope:      *scope,
		RepoFilter: *repoFilter,
		Profiles:   entries,
		Catalog:    cat,
		KeywordMap: km,
	})

	if *outFormat == "tsv" {
		for _, r := range results {
			fmt.Fprintf(out, "%s\t%s\t%s\t%s\t%s\t%s\n", r.Source, r.Name, r.Desc, r.Tags, r.Installed, r.Extra)
		}
		return nil
	}

	var cols []string
	if *columnsFlag != "" {
		for _, c := range strings.FieldsFunc(*columnsFlag, func(r rune) bool {
			return r == ',' || r == ' ' || r == '\t'
		}) {
			if c = strings.TrimSpace(c); c != "" {
				if !views.IsValidField(c) {
					return fmt.Errorf("unknown column field %q", c)
				}
				cols = append(cols, c)
			}
		}
	} else {
		vcfg, vErr := loadCoreViews(pnixRoot)
		if vErr != nil {
			return vErr
		}
		viewMode := *mode
		if viewMode == "" {
			if *outFormat == "fzf" {
				viewMode = "fzf_list"
			} else {
				viewMode = "plain"
			}
		}
		fe := *frontend
		if fe == "" {
			fe = "all"
		}
		cols, err = vcfg.Resolve(viewMode, fe)
		if err != nil {
			return err
		}
	}

	reqKeys := make([]string, 0, len(cols)+2)
	for _, c := range cols {
		reqKeys = append(reqKeys, i18n.FieldKey(c))
	}
	reqKeys = append(reqKeys, "msg.core_bool_yes", "msg.core_bool_no")
	langCat, lErr := i18n.Load(filepath.Join(pnixRoot, "lang"), coreCfg.Lang, reqKeys)
	if lErr != nil {
		return lErr
	}
	headers := make([]string, len(cols))
	for i, c := range cols {
		h, gErr := langCat.Get(i18n.FieldKey(c))
		if gErr != nil {
			return gErr
		}
		headers[i] = h
	}
	boolYes, err := langCat.Get("msg.core_bool_yes")
	if err != nil {
		return err
	}
	boolNo, err := langCat.Get("msg.core_bool_no")
	if err != nil {
		return err
	}

	envToken := os.Getenv("PNIX_TOKEN")
	stateDir := resolveStateDir()

	rows := make([]format.TableRow, 0, len(results))
	for _, r := range results {
		var states []string
		rowToken := "-"
		rowSnap := "-"
		if installedMap != nil {
			if info, ok := installedMap[r.Name]; ok {
				if info.State != "" {
					states = append(states, info.State)
				} else {
					states = append(states, "installed")
				}
				snapTok, snapStat := lookupSnapshotInfo(stateDir, *distro, r.Name)
				if info.Token != "" {
					rowToken = info.Token
				} else if snapTok != "" {
					rowToken = snapTok
				} else if envToken != "" {
					rowToken = envToken
				}
				if info.Snapshot != "" {
					rowSnap = info.Snapshot
				} else if snapStat != "" {
					rowSnap = snapStat
				}
			}
		}
		if r.Source == "profile" && r.IsEnabled {
			states = append(states, "enabled")
		}
		entryScope := r.Source
		if entryScope == "catalog" {
			entryScope = *distro
		}
		var sources []string
		if r.Source == "profile" {
			sources = slices.Clone(r.Sources)
		}
		e := entry.Entry{
			Scope:    entryScope,
			Name:     r.Name,
			Sources:  sources,
			States:   states,
			Token:    rowToken,
			Snapshot: rowSnap,
			Desc:     r.Desc,
			Tags:     strings.Fields(r.Tags),
			Version:  r.Version,
			RepoID:   r.RepoID,
			RepoURL:  r.RepoURL,
		}
		e.ApplyPriorities(coreCfg)
		if e.Version == "" {
			e.Version = "-"
		}
		if e.RepoID == "" {
			e.RepoID = "-"
		}
		if e.Desc == "" {
			e.Desc = "-"
		}

		cells := make([]string, len(cols))
		for i, col := range cols {
			switch strings.ToLower(col) {
			case "deps":
				if r.Source == "profile" {
					cells[i] = fmt.Sprintf("%d", r.DepsCount)
				} else {
					cells[i] = "-"
				}
			default:
				fv, fErr := views.ExtractField(e, col)
				if fErr != nil {
					cells[i] = "-"
				} else {
					switch fv.Kind {
					case views.KindString:
						if fv.Str == "" {
							cells[i] = "-"
						} else {
							cells[i] = fv.Str
						}
					case views.KindBool:
						if fv.Bool {
							cells[i] = boolYes
						} else {
							cells[i] = boolNo
						}
					case views.KindSlice:
						if len(fv.Slice) == 0 {
							cells[i] = "-"
						} else {
							cells[i] = strings.Join(fv.Slice, ",")
						}
					}
				}
			}
		}
		payload := entryScope + ":" + r.Name
		if r.Source == "profile" {
			payload = "profile:" + r.Name
		}
		if r.RepoID != "" {
			payload += ":" + r.RepoID
		}
		rows = append(rows, format.TableRow{
			Payload: payload,
			Cells:   cells,
		})
	}

	return format.RenderTable(out, format.TableOptions{
		Columns: cols,
		Headers: headers,
		Width:   *width,
		Format:  *outFormat,
		Rows:    rows,
	})
}
