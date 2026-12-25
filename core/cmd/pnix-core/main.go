// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package main

import (
	"bufio"
	"errors"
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
	"pnix-core/internal/gc"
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

func loadKeywordMap(profilesRoot string) (*catalog.KeywordMap, error) {
	path := os.Getenv("PNIX_KEYWORD_MAP_FILE")
	if path == "" && profilesRoot != "" {
		path = filepath.Join(profilesRoot, "catalog", "keyword-map.tsv")
	}
	km, err := catalog.LoadKeywordMap(path)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return &catalog.KeywordMap{}, nil
		}
		return nil, err
	}
	return km, nil
}

func splitTags(raw string) []string {
	parts := strings.FieldsFunc(raw, func(r rune) bool {
		return r == ',' || r == ' ' || r == '\t'
	})
	var out []string
	for _, p := range parts {
		if p != "" && p != "-" {
			out = append(out, p)
		}
	}
	return out
}

func dispatch(cmd string, args []string) (int, error) {
	switch cmd {
	case "query":
		return 0, cmdQuery(args)
	case "preview":
		return 0, cmdPreview(args)
	case "recommend":
		return 0, cmdRecommend(args)
	case "gc-scan":
		return 0, cmdGCScan(args)
	case "field":
		return cmdField(args)
	default:
		return 2, fmt.Errorf("pnix-core: unknown subcommand %q", cmd)
	}
}

func main() {
	if len(os.Args) < 2 {
		fmt.Fprintln(os.Stderr, "usage: pnix-core <query|preview|recommend|gc-scan|field> [flags]")
		os.Exit(2)
	}
	cmd := os.Args[1]
	args := os.Args[2:]

	code, err := dispatch(cmd, args)
	if err != nil {
		if code == 2 {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(2)
		}
		fmt.Fprintf(os.Stderr, "pnix-core %s: %v\n", cmd, err)
		os.Exit(1)
	}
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

type multiStringFlag []string

func (m *multiStringFlag) String() string {
	return strings.Join(*m, ",")
}

func (m *multiStringFlag) Set(v string) error {
	*m = append(*m, v)
	return nil
}

func fieldNeedsLazyDetails(field string) bool {
	switch strings.ToLower(strings.TrimSpace(field)) {
	case "deps", "pre_deps", "pre_dep_profiles", "src_deps", "vup_deps", "repos", "hooks", "warning", "notes", "conf_details", "hooks_details":
		return true
	default:
		return false
	}
}

var fieldNewlineReplacer = strings.NewReplacer("\r\n", " ", "\n", " ", "\r", " ")

func formatFieldValue(fv views.FieldValue) string {
	var s string
	switch fv.Kind {
	case views.KindBool:
		if fv.Bool {
			s = "true"
		} else {
			s = "false"
		}
	case views.KindSlice:
		s = strings.Join(fv.Slice, ",")
	default:
		s = fv.Str
	}
	return fieldNewlineReplacer.Replace(s)
}

func cmdField(args []string) (int, error) {
	return cmdFieldTo(args, os.Stdin, os.Stdout)
}

func cmdFieldTo(args []string, in io.Reader, out io.Writer) (int, error) {
	fs := flag.NewFlagSet("field", flag.ContinueOnError)
	var ids multiStringFlag
	fs.Var(&ids, "id", "entry payload ID (may be repeated)")
	distro := fs.String("distro", envOr("PNIX_DISTRO", "void"), "distro name")
	installedFile := fs.String("installed-file", "", "read installed profile info from file")
	quiet := fs.Bool("quiet", false, "suppress non-essential warnings")
	skipEmpty := fs.Bool("skip-empty", false, "omit empty output lines (does not preserve 1:1 input line index mapping)")
	if err := fs.Parse(args); err != nil {
		return 2, err
	}
	_ = quiet
	rest := fs.Args()
	if len(rest) != 1 || strings.TrimSpace(rest[0]) == "" {
		return 2, fmt.Errorf("usage: pnix-core field --distro <distro> [--id <payload>]... [--installed-file <path>] [--quiet] [--skip-empty] <field>")
	}
	fieldName := strings.TrimSpace(rest[0])
	if !views.IsValidField(fieldName) {
		return 1, fmt.Errorf("unknown field %q", fieldName)
	}

	payloads := make([]string, 0, len(ids))
	for _, raw := range ids {
		if p := strings.TrimSpace(raw); p != "" {
			payloads = append(payloads, p)
		}
	}
	if len(payloads) == 0 {
		sc := bufio.NewScanner(in)
		for sc.Scan() {
			if p := strings.TrimSpace(sc.Text()); p != "" {
				payloads = append(payloads, p)
			}
		}
		if err := sc.Err(); err != nil {
			return 1, fmt.Errorf("read payloads from stdin: %w", err)
		}
	}
	if len(payloads) == 0 {
		return 0, nil
	}

	var instRecords []installedRecord
	if *installedFile != "" {
		f, openErr := os.Open(*installedFile)
		if openErr != nil {
			return 1, fmt.Errorf("open installed file %s: %w", *installedFile, openErr)
		}
		var err error
		instRecords, err = readInstalledRecords(f)
		_ = f.Close()
		if err != nil {
			return 1, err
		}
	}

	pnixRoot := resolvePnixRoot()
	coreCfg, err := loadCoreConfig(pnixRoot)
	if err != nil {
		return 1, err
	}
	profilesRoot := resolveProfilesRoot()
	localRoot := resolveLocalRoot()
	entries, err := profile.Discover(profile.DiscoverOptions{
		Distro:       *distro,
		ProfilesRoot: profilesRoot,
		LocalRoot:    localRoot,
		SourceFilter: "all",
		IncludeAll:   false,
	})
	if err != nil {
		return 1, err
	}
	cat, err := catalog.Load(profilesRoot, *distro, os.Getenv("PNIX_CATALOG_FILE"))
	if err != nil {
		return 1, err
	}
	descOverlay, err := catalog.LoadDescOverlay(profilesRoot, coreCfg.Lang, *distro)
	if err != nil {
		return 1, err
	}
	profOverride, err := profile.LoadProfilesOverride(profilesRoot, *distro)
	if err != nil {
		return 1, err
	}
	profOverlay, err := profile.LoadProfilesOverlay(profilesRoot, coreCfg.Lang, *distro)
	if err != nil {
		return 1, err
	}

	needDetails := fieldNeedsLazyDetails(fieldName)
	var outLines []string
	for _, id := range payloads {
		e, ok, rerr := resolveFieldEntry(id, *distro, coreCfg, entries, cat, instRecords, descOverlay, profOverride, profOverlay, needDetails)
		if rerr != nil {
			return 1, rerr
		}
		if !ok {
			return 1, fmt.Errorf("entry not found: %s", id)
		}
		fv, ferr := views.ExtractField(e, fieldName)
		if ferr != nil {
			return 1, ferr
		}
		val := formatFieldValue(fv)
		if *skipEmpty && val == "" {
			continue
		}
		outLines = append(outLines, val)
	}
	for _, line := range outLines {
		fmt.Fprintln(out, line)
	}
	return 0, nil
}

func resolveFieldEntry(
	id, distro string,
	coreCfg config.Config,
	profiles []profile.Entry,
	cat *catalog.Catalog,
	instRecords []installedRecord,
	descOverlay catalog.DescOverlay,
	profOverride map[string]profile.ProfileOverride,
	profOverlay map[string]profile.ProfileOverlay,
	needDetails bool,
) (entry.Entry, bool, error) {
	scope, name, token, repoID := entry.ParseID(id)
	if name == "" {
		return entry.Entry{}, false, nil
	}

	switch scope {
	case "profile":
		var matchedRec *installedRecord
		for i := range instRecords {
			rec := &instRecords[i]
			if isOtherUserState(rec.State) || rec.Name != name {
				continue
			}
			if token != "" && token != "-" {
				if rec.Token == token {
					matchedRec = rec
					break
				}
			} else if rec.State == "installed" {
				matchedRec = rec
				break
			}
		}
		var matchedConf *profile.Entry
		for i := range profiles {
			if profiles[i].Name == name || profiles[i].Profile.Name == name {
				matchedConf = &profiles[i]
				break
			}
		}
		if matchedConf == nil {
			return entry.Entry{}, false, nil
		}
		hooksPath := strings.TrimSuffix(matchedConf.Conf, ".conf") + "-hooks.sh"
		effToken := token
		if effToken == "" && matchedRec != nil {
			effToken = matchedRec.Token
		}
		var states []string
		effSnap := ""
		if matchedRec != nil {
			states = append(states, installedRecordStates(*matchedRec)...)
			snapTok, snapStat := lookupSnapshotForToken(resolveStateDir(), distro, matchedConf.Name, effToken)
			if effToken == "" && snapTok != "" {
				effToken = snapTok
			}
			effSnap = snapStat
		}
		if matchedConf.IsEnabled && (matchedRec == nil || !isTokenVariantState(matchedRec.State)) {
			states = append(states, "enabled")
		}
		effDesc := matchedConf.Profile.Desc
		effGuide := matchedConf.Profile.Guide
		effLongDesc := matchedConf.Profile.LongDesc
		if ov, ok := profOverride[matchedConf.Name]; ok {
			if ov.DescOverride != "" {
				effDesc = ov.DescOverride
			}
			if ov.GuideOverride != "" {
				effGuide = ov.GuideOverride
			}
			if ov.LongDescOverride != "" {
				effLongDesc = ov.LongDescOverride
			}
		}
		pov := profOverlay[matchedConf.Name]
		e := entry.Entry{
			ID:              id,
			Scope:           "profile",
			Name:            matchedConf.Name,
			Sources:         slices.Clone(matchedConf.Sources),
			States:          states,
			Token:           effToken,
			Snapshot:        effSnap,
			Desc:            effDesc,
			DescOverlay:     pov.DescOverlay,
			Guide:           effGuide,
			GuideOverlay:    pov.GuideOverlay,
			LongDesc:        effLongDesc,
			LongDescOverlay: pov.LongDescOverlay,
			Tags:            splitTags(matchedConf.Profile.Tags),
			Version:         matchedConf.Profile.Version,
			ConfPath:        matchedConf.Conf,
			HooksPath:       hooksPath,
		}
		e.ApplyPriorities(coreCfg)
		if needDetails {
			if err := preview.LoadDetails(&e); err != nil {
				return entry.Entry{}, false, err
			}
		}
		return e, true, nil

	case "community":
		if cat == nil {
			return entry.Entry{}, false, nil
		}
		for _, cp := range cat.Community {
			if cp.Package == name && (repoID == "" || strings.EqualFold(cp.RepoID, repoID)) {
				ov := descOverlay.Lookup(distro, "community", cp.RepoID, cp.Package)
				repoURL := cp.RepoURL
				if repoInfo, ok := cat.Repos[cp.RepoID]; ok && strings.TrimSpace(repoInfo.URL) != "" {
					repoURL = strings.TrimSpace(repoInfo.URL)
				}
				e := entry.Entry{
					ID:          id,
					Scope:       "community",
					Name:        cp.Package,
					Desc:        cp.Desc,
					DescOverlay: ov.DescOverlay,
					Note:        cp.Note,
					NoteOverlay: ov.NoteOverlay,
					LongDesc:    cp.LongDesc,
					Tags:        slices.Clone(cp.Tags),
					Version:     "-",
					RepoID:      cp.RepoID,
					RepoURL:     repoURL,
				}
				e.ApplyPriorities(coreCfg)
				return e, true, nil
			}
		}
		return entry.Entry{}, false, nil

	default:
		if cat == nil || (scope != distro && scope != "catalog") {
			return entry.Entry{}, false, nil
		}
		for _, pk := range cat.Packages {
			if pk.Package == name {
				ov := descOverlay.Lookup(distro, distro, pk.RepoID, pk.Package)
				e := entry.Entry{
					ID:          id,
					Scope:       distro,
					Name:        pk.Package,
					Desc:        pk.Desc,
					DescOverlay: ov.DescOverlay,
					Note:        pk.Note,
					NoteOverlay: ov.NoteOverlay,
					LongDesc:    pk.LongDesc,
					Tags:        slices.Clone(pk.Tags),
					Version:     "-",
					RepoID:      pk.RepoID,
					RepoURL:     pk.RepoURL,
				}
				e.ApplyPriorities(coreCfg)
				return e, true, nil
			}
		}
		return entry.Entry{}, false, nil
	}
}

func cmdPreview(args []string) error {
	return cmdPreviewTo(args, os.Stdout)
}

func cmdPreviewTo(args []string, out io.Writer) error {
	fs := flag.NewFlagSet("preview", flag.ContinueOnError)
	idFlag := fs.String("id", "", "entry payload ID (scope:name[:token[:repo_id]])")
	frontend := fs.String("frontend", "all", "frontend name for views.tsv")
	kind := fs.String("kind", "profile", "profile|package")
	target := fs.String("target", "", "profile or package name")
	repoURL := fs.String("repo-url", "", "community repo URL")
	cfg := fs.String("config", "", "pnix.fzf.conf path")
	distro := fs.String("distro", envOr("PNIX_DISTRO", "void"), "distro name")
	installedFile := fs.String("installed-file", "", "read installed profile info from file")
	syncStateFile := fs.String("sync-state-file", "", "read profile sync-state mapping from file")
	if err := fs.Parse(args); err != nil {
		return err
	}

	var instRecords []installedRecord
	if *installedFile != "" {
		f, openErr := os.Open(*installedFile)
		if openErr != nil {
			return fmt.Errorf("open installed file %s: %w", *installedFile, openErr)
		}
		var err error
		instRecords, err = readInstalledRecords(f)
		_ = f.Close()
		if err != nil {
			return err
		}
	}
	var syncMap map[string]string
	if *syncStateFile != "" {
		f, openErr := os.Open(*syncStateFile)
		if openErr != nil {
			return fmt.Errorf("open sync-state file %s: %w", *syncStateFile, openErr)
		}
		var err error
		syncMap, err = readSyncStateLines(f)
		_ = f.Close()
		if err != nil {
			return err
		}
	}

	if *idFlag != "" {
		scope, _, _, _ := entry.ParseID(*idFlag)
		// For other:<name>:<token>:<uid>, never open .conf or touch $PNIX_STATE_DIR.
		if scope == "other" {
			return cmdPreviewByID(*idFlag, *frontend, *distro, nil, nil, instRecords, syncMap, out)
		}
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
		return cmdPreviewByID(*idFlag, *frontend, *distro, entries, cat, instRecords, syncMap, out)
	}

	rendered, err := preview.Render(preview.Options{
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
	fmt.Fprint(out, rendered)
	return nil
}

func cmdPreviewByID(id, frontend, distro string, profiles []profile.Entry, cat *catalog.Catalog, instRecords []installedRecord, syncMap map[string]string, out io.Writer) error {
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
	reqKeys := make([]string, 0, len(fields)+4)
	for _, f := range fields {
		reqKeys = append(reqKeys, i18n.FieldKey(f))
	}
	reqKeys = append(reqKeys,
		"msg.core_bool_yes",
		"msg.core_bool_no",
		"msg.core_preview_orphan_warning",
		"msg.core_preview_other_user_note",
	)
	langCat, err := i18n.Load(filepath.Join(pnixRoot, "lang"), coreCfg.Lang, reqKeys)
	if err != nil {
		return err
	}

	scope, name, token, repoID := entry.ParseID(id)
	var descOverlay catalog.DescOverlay
	var profOverride map[string]profile.ProfileOverride
	var profOverlay map[string]profile.ProfileOverlay
	if scope != "other" {
		pRoot := resolveProfilesRoot()
		descOverlay, err = catalog.LoadDescOverlay(pRoot, coreCfg.Lang, distro)
		if err != nil {
			return err
		}
		if scope == "profile" {
			profOverride, err = profile.LoadProfilesOverride(pRoot, distro)
			if err != nil {
				return err
			}
			profOverlay, err = profile.LoadProfilesOverlay(pRoot, coreCfg.Lang, distro)
			if err != nil {
				return err
			}
		}
	}
	var e entry.Entry
	found := false

	switch scope {
	case "other":
		ownerUID := repoID
		stateStr := "other-user"
		if ownerUID != "" && ownerUID != "-" {
			stateStr = "other-user:uid(" + ownerUID + ")"
		}
		for _, rec := range instRecords {
			if !isOtherUserState(rec.State) || rec.Name != name {
				continue
			}
			tokMatch := token == "" || token == "-" || rec.Token == token
			uidMatch := ownerUID == "" || ownerUID == "-" || rec.OwnerUID == ownerUID
			if tokMatch && uidMatch {
				stateStr = rec.State
				if token == "" || token == "-" {
					token = rec.Token
				}
				break
			}
		}
		note, _ := langCat.Get("msg.core_preview_other_user_note")
		e = entry.Entry{
			ID:       id,
			Scope:    "profile",
			Name:     name,
			States:   []string{stateStr},
			Token:    token,
			Snapshot: "-",
			Notes:    note,
		}
		e.ApplyPriorities(coreCfg)
		found = true

	case "profile":
		// Match installed record (ignoring other-user:* entries).
		var matchedRec *installedRecord
		for i := range instRecords {
			rec := &instRecords[i]
			if isOtherUserState(rec.State) || rec.Name != name {
				continue
			}
			if token != "" && token != "-" {
				if rec.Token == token {
					matchedRec = rec
					break
				}
			} else if rec.State == "installed" {
				matchedRec = rec
				break
			}
		}

		var matchedConf *profile.Entry
		for i := range profiles {
			if profiles[i].Name == name || profiles[i].Profile.Name == name {
				matchedConf = &profiles[i]
				break
			}
		}

		if matchedConf != nil {
			hooksPath := strings.TrimSuffix(matchedConf.Conf, ".conf") + "-hooks.sh"
			effToken := token
			if effToken == "" && matchedRec != nil {
				effToken = matchedRec.Token
			}
			var states []string
			effSnap := ""
			if matchedRec != nil {
				states = append(states, installedRecordStates(*matchedRec)...)
				snapTok, snapStat := lookupSnapshotForToken(resolveStateDir(), distro, matchedConf.Name, effToken)
				if effToken == "" && snapTok != "" {
					effToken = snapTok
				}
				effSnap = snapStat
			} else if token != "" && token != "-" {
				states = append(states, "installed")
				_, snapStat := lookupSnapshotForToken(resolveStateDir(), distro, matchedConf.Name, effToken)
				effSnap = snapStat
			} else if len(instRecords) == 0 {
				// No installed-file provided: fall back to state dir lookup for bare profile:<name>.
				snapTok, snapStat := lookupSnapshotForToken(resolveStateDir(), distro, matchedConf.Name, "")
				if snapStat == "valid" || snapStat == "corrupt" {
					effToken = snapTok
					effSnap = snapStat
					states = append(states, "installed")
				}
			}
			if matchedConf.IsEnabled && (matchedRec == nil || !isTokenVariantState(matchedRec.State)) {
				states = append(states, "enabled")
			}
			effDesc := matchedConf.Profile.Desc
			effGuide := matchedConf.Profile.Guide
			effLongDesc := matchedConf.Profile.LongDesc
			if ov, ok := profOverride[matchedConf.Name]; ok {
				if ov.DescOverride != "" {
					effDesc = ov.DescOverride
				}
				if ov.GuideOverride != "" {
					effGuide = ov.GuideOverride
				}
				if ov.LongDescOverride != "" {
					effLongDesc = ov.LongDescOverride
				}
			}
			pov := profOverlay[matchedConf.Name]
			e = entry.Entry{
				ID:              id,
				Scope:           "profile",
				Name:            matchedConf.Name,
				Sources:         slices.Clone(matchedConf.Sources),
				States:          states,
				Token:           effToken,
				Snapshot:        effSnap,
				Desc:            effDesc,
				DescOverlay:     pov.DescOverlay,
				Guide:           effGuide,
				GuideOverlay:    pov.GuideOverlay,
				LongDesc:        effLongDesc,
				LongDescOverlay: pov.LongDescOverlay,
				Tags:            splitTags(matchedConf.Profile.Tags),
				Version:         matchedConf.Profile.Version,
				ConfPath:        matchedConf.Conf,
				HooksPath:       hooksPath,
			}
			if syncMap != nil {
				e.SyncState = entry.ParseSyncState(syncMap[matchedConf.Name])
			}
			e.ApplyPriorities(coreCfg)
			if err := preview.LoadDetails(&e); err != nil {
				return err
			}
			found = true
		} else if matchedRec != nil || (token != "" && token != "-") {
			// Orphan installed profile (A/F/B/E with missing .conf): exit 0 with metadata + warning.
			effToken := token
			var states []string
			if matchedRec != nil {
				states = installedRecordStates(*matchedRec)
				if effToken == "" {
					effToken = matchedRec.Token
				}
			} else {
				states = []string{"installed"}
			}
			snapTok, snapStat := lookupSnapshotForToken(resolveStateDir(), distro, name, effToken)
			if effToken == "" && snapTok != "" {
				effToken = snapTok
			}
			warnMsg, _ := langCat.Get("msg.core_preview_orphan_warning")
			e = entry.Entry{
				ID:       id,
				Scope:    "profile",
				Name:     name,
				Sources:  []string{"orphan"},
				States:   states,
				Token:    effToken,
				Snapshot: snapStat,
				Warning:  warnMsg,
			}
			if syncMap != nil {
				e.SyncState = entry.ParseSyncState(syncMap[name])
			}
			e.ApplyPriorities(coreCfg)
			found = true
		}

	default:
		if cat != nil {
			if scope == "community" {
				for _, cp := range cat.Community {
					if cp.Package == name && (repoID == "" || strings.EqualFold(cp.RepoID, repoID)) {
						ov := descOverlay.Lookup(distro, "community", cp.RepoID, cp.Package)
						e = entry.Entry{
							ID:          id,
							Scope:       "community",
							Name:        cp.Package,
							Desc:        cp.Desc,
							DescOverlay: ov.DescOverlay,
							Note:        cp.Note,
							NoteOverlay: ov.NoteOverlay,
							LongDesc:    cp.LongDesc,
							Tags:        slices.Clone(cp.Tags),
							Version:     "-",
							RepoID:      cp.RepoID,
							RepoURL:     cp.RepoURL,
						}
						e.ApplyPriorities(coreCfg)
						found = true
						break
					}
				}
			} else {
				for _, pk := range cat.Packages {
					if pk.Package == name {
						ov := descOverlay.Lookup(distro, distro, pk.RepoID, pk.Package)
						e = entry.Entry{
							ID:          id,
							Scope:       distro,
							Name:        pk.Package,
							Desc:        pk.Desc,
							DescOverlay: ov.DescOverlay,
							Note:        pk.Note,
							NoteOverlay: ov.NoteOverlay,
							LongDesc:    pk.LongDesc,
							Tags:        slices.Clone(pk.Tags),
							Version:     "-",
							RepoID:      pk.RepoID,
							RepoURL:     pk.RepoURL,
						}
						e.ApplyPriorities(coreCfg)
						found = true
						break
					}
				}
			}
		}
	}

	if !found {
		return fmt.Errorf("entry not found: %s", id)
	}
	return preview.RenderEntry(out, e, fields, langCat)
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
		recFile = filepath.Join(profilesRoot, "catalog", *distro, *distro+"-recommend.tsv")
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

type installedRecord struct {
	Name     string
	State    string
	Token    string
	OwnerUID string
}

type profileRow struct {
	entry        profile.Entry
	hasInstalled bool
	rec          installedRecord
	isOther      bool
}

func isOtherUserState(s string) bool {
	return strings.HasPrefix(s, "other-user:")
}

func isTokenVariantState(s string) bool {
	return s == "old-token" || s == "legacy-token"
}

func installedRecordStates(rec installedRecord) []string {
	st := rec.State
	if st == "" {
		st = "installed"
	}
	if isOtherUserState(st) {
		return []string{st}
	}
	missingMeta := rec.OwnerUID == "" || rec.OwnerUID == "-"
	switch st {
	case "installed":
		if missingMeta {
			return []string{"no-meta", "installed"}
		}
		return []string{"installed"}
	case "legacy-token":
		if missingMeta {
			return []string{"legacy-token", "no-meta", "installed"}
		}
		return []string{"legacy-token", "installed"}
	case "old-token":
		if missingMeta {
			return []string{"old-token", "no-meta", "installed"}
		}
		return []string{"old-token", "installed"}
	default:
		return []string{st}
	}
}

func profileRowStates(rm profileRow) []string {
	if rm.isOther {
		return []string{rm.rec.State}
	}
	var states []string
	if rm.hasInstalled {
		states = append(states, installedRecordStates(rm.rec)...)
	}
	if rm.entry.IsEnabled {
		states = append(states, "enabled")
	}
	return states
}

func formatOtherID(name, token, ownerUID string) string {
	tok := token
	if tok == "" {
		tok = "-"
	}
	uid := ownerUID
	if uid == "" {
		uid = "-"
	}
	return "other:" + name + ":" + tok + ":" + uid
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

func lookupSnapshotForToken(stateDir, distro, name, expectedToken string) (token, snapshot string) {
	if stateDir == "" || distro == "" || name == "" {
		return "", "missing"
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
	if expectedToken != "" && expectedToken != "-" && tok != "" && tok != expectedToken {
		return tok, "missing"
	}
	return tok, "valid"
}

func readInstalledRecords(r io.Reader) ([]installedRecord, error) {
	var out []installedRecord
	sc := bufio.NewScanner(r)
	first := true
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
		state := "installed"
		if len(parts) >= 2 && strings.TrimSpace(parts[1]) != "" && strings.TrimSpace(parts[1]) != "-" {
			state = strings.TrimSpace(parts[1])
		}
		if first {
			first = false
			if name == "name" && state == "state" {
				continue
			}
		}
		rec := installedRecord{
			Name:  name,
			State: state,
		}
		if len(parts) >= 3 && strings.TrimSpace(parts[2]) != "" && strings.TrimSpace(parts[2]) != "-" {
			rec.Token = strings.TrimSpace(parts[2])
		}
		if len(parts) >= 4 && strings.TrimSpace(parts[3]) != "" && strings.TrimSpace(parts[3]) != "-" {
			rec.OwnerUID = strings.TrimSpace(parts[3])
		}
		out = append(out, rec)
	}
	if err := sc.Err(); err != nil {
		return nil, fmt.Errorf("read installed lines: %w", err)
	}
	return out, nil
}

func readSyncStateLines(r io.Reader) (map[string]string, error) {
	out := make(map[string]string)
	sc := bufio.NewScanner(r)
	for sc.Scan() {
		raw := strings.TrimRight(sc.Text(), "\r\n")
		if strings.TrimSpace(raw) == "" {
			continue
		}
		parts := strings.Split(raw, "\t")
		if len(parts) < 2 {
			continue
		}
		name := strings.TrimSpace(parts[0])
		st := strings.TrimSpace(parts[1])
		if name != "" && st != "" {
			out[name] = st
		}
	}
	if err := sc.Err(); err != nil {
		return nil, fmt.Errorf("read sync-state lines: %w", err)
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
	mode := fs.String("mode", "", "view mode (fzf_list|plain|plain_long)")
	columnsFlag := fs.String("columns", "", "comma-separated columns (overrides views.tsv)")
	width := fs.Int("width", 120, "terminal width for table rendering")
	outFormat := fs.String("format", "table", "table|fzf|tsv")
	query := fs.String("query", "", "search query")
	repoFilter := fs.String("repo", "", "community repo_id filter")
	installedStdin := fs.Bool("installed-stdin", false, "read installed profile info from stdin")
	installedFile := fs.String("installed-file", "", "read installed profile info from file")
	candidatesStdin := fs.Bool("candidates-stdin", false, "restrict candidates to names from stdin")
	candidatesFile := fs.String("candidates-file", "", "restrict candidates to names from file")
	syncStateFile := fs.String("sync-state-file", "", "read profile sync-state mapping from file")
	includeOtherUsers := fs.Bool("include-other-users", false, "include other-user entries when --state installed")
	expandTerms := fs.Bool("expand-terms", false, "print expanded English keywords from keyword-map.tsv and exit")
	explain := fs.Bool("explain", false, "print normalized query and expanded English terms and exit")
	explainScore := fs.Bool("explain-score", false, "print additive score breakdown per matching entry and exit")
	noMap := fs.Bool("no-map", false, "disable keyword-map.tsv expansion")
	if err := fs.Parse(args); err != nil {
		return err
	}

	if *expandTerms || *explain {
		profilesRoot := resolveProfilesRoot()
		var km *catalog.KeywordMap
		if !*noMap && *query != "" {
			var err error
			km, err = loadKeywordMap(profilesRoot)
			if err != nil {
				return err
			}
		}
		groups := search.ParseQuery(*query, km)
		terms := search.ExpandedTerms(groups)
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
			"msg.keyword_explain_groups",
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
		groupsFmt, err := langCat.Get("msg.keyword_explain_groups")
		if err != nil {
			return err
		}
		norm := strings.Join(strings.Fields(catalog.FoldVI(*query)), " ")
		enVal := "-"
		if len(terms) > 0 {
			enVal = strings.Join(terms, ",")
		}
		fmt.Fprintf(out, qFmt+"\n", *query)
		fmt.Fprintf(out, normFmt+"\n", norm)
		fmt.Fprintf(out, enFmt+"\n", enVal)
		fmt.Fprintf(out, groupsFmt+"\n", search.FormatGroups(groups))
		if !*explainScore {
			return nil
		}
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

	confEntries, err := profile.Discover(profile.DiscoverOptions{
		Distro:       *distro,
		ProfilesRoot: profilesRoot,
		LocalRoot:    localRoot,
		SourceFilter: *sourceFilter,
		IncludeAll:   false,
	})
	if err != nil {
		return fmt.Errorf("discover profiles: %w", err)
	}

	var instRecords []installedRecord
	hasInstalledRecords := false
	if *installedFile != "" {
		f, openErr := os.Open(*installedFile)
		if openErr != nil {
			return fmt.Errorf("open installed file %s: %w", *installedFile, openErr)
		}
		instRecords, err = readInstalledRecords(f)
		_ = f.Close()
		if err != nil {
			return err
		}
		hasInstalledRecords = true
	} else if *installedStdin {
		instRecords, err = readInstalledRecords(os.Stdin)
		if err != nil {
			return err
		}
		hasInstalledRecords = true
	}

	var syncMap map[string]string
	if *syncStateFile != "" {
		f, openErr := os.Open(*syncStateFile)
		if openErr != nil {
			return fmt.Errorf("open sync-state file %s: %w", *syncStateFile, openErr)
		}
		syncMap, err = readSyncStateLines(f)
		_ = f.Close()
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

	// Build unified 6-case A/F/B/E/C/D profileRows.
	allowExtraInstalledRows := (*sourceFilter == "all" && *stateFilter != "enabled")
	rowsMeta := make([]profileRow, 0, len(confEntries)+len(instRecords))
	confIdxByName := make(map[string]int, len(confEntries))
	for _, ce := range confEntries {
		confIdxByName[ce.Name] = len(rowsMeta)
		rowsMeta = append(rowsMeta, profileRow{entry: ce})
	}

	if hasInstalledRecords {
		for _, rec := range instRecords {
			switch {
			case isOtherUserState(rec.State):
				// Case C / D: ALWAYS a separate row, NEVER merge with .conf, even on token match.
				if !allowExtraInstalledRows {
					continue
				}
				rowsMeta = append(rowsMeta, profileRow{
					entry: profile.Entry{
						Name:    rec.Name,
						Source:  "-",
						Profile: profile.Profile{Name: rec.Name},
					},
					hasInstalled: true,
					rec:          rec,
					isOther:      true,
				})
			case isTokenVariantState(rec.State):
				// Case B / E: ALWAYS a separate row; inherit source/desc from .conf if present, else orphan.
				if !allowExtraInstalledRows {
					continue
				}
				if idx, ok := confIdxByName[rec.Name]; ok {
					base := rowsMeta[idx].entry
					base.IsEnabled = false
					base.Sources = slices.Clone(base.Sources)
					rowsMeta = append(rowsMeta, profileRow{
						entry:        base,
						hasInstalled: true,
						rec:          rec,
					})
				} else {
					rowsMeta = append(rowsMeta, profileRow{
						entry: profile.Entry{
							Name:    rec.Name,
							Source:  "orphan",
							Sources: []string{"orphan"},
							Profile: profile.Profile{Name: rec.Name},
						},
						hasInstalled: true,
						rec:          rec,
					})
				}
			default:
				// Case A / F (state == "installed"): merge directly into .conf if present, else orphan synthetic row.
				if idx, ok := confIdxByName[rec.Name]; ok && !rowsMeta[idx].hasInstalled {
					rowsMeta[idx].hasInstalled = true
					rowsMeta[idx].rec = rec
				} else if allowExtraInstalledRows {
					rowsMeta = append(rowsMeta, profileRow{
						entry: profile.Entry{
							Name:    rec.Name,
							Source:  "orphan",
							Sources: []string{"orphan"},
							Profile: profile.Profile{Name: rec.Name},
						},
						hasInstalled: true,
						rec:          rec,
					})
				}
			}
		}
	}

	if candSet != nil {
		byName := make(map[string][]profileRow, len(rowsMeta))
		for _, rm := range rowsMeta {
			byName[rm.entry.Name] = append(byName[rm.entry.Name], rm)
		}
		var restricted []profileRow
		for _, name := range candOrder {
			if list, ok := byName[name]; ok {
				restricted = append(restricted, list...)
			} else {
				restricted = append(restricted, profileRow{
					entry: profile.Entry{
						Name:    name,
						Profile: profile.Profile{Name: name},
					},
				})
			}
		}
		rowsMeta = restricted
	}

	// Apply orthogonal --state filter.
	switch *stateFilter {
	case "enabled":
		var filtered []profileRow
		for _, rm := range rowsMeta {
			if rm.entry.IsEnabled && !rm.isOther && !isTokenVariantState(rm.rec.State) && rm.entry.Source != "orphan" {
				filtered = append(filtered, rm)
			}
		}
		rowsMeta = filtered
	case "installed":
		if hasInstalledRecords {
			var filtered []profileRow
			for _, rm := range rowsMeta {
				if rm.hasInstalled && (!rm.isOther || *includeOtherUsers) {
					filtered = append(filtered, rm)
				}
			}
			rowsMeta = filtered
		}
	case "old-token", "legacy-token":
		if hasInstalledRecords {
			var filtered []profileRow
			for _, rm := range rowsMeta {
				if rm.hasInstalled && rm.rec.State == *stateFilter {
					filtered = append(filtered, rm)
				}
			}
			rowsMeta = filtered
		}
	}

	profOverride, err := profile.LoadProfilesOverride(profilesRoot, *distro)
	if err != nil {
		return fmt.Errorf("load profiles override: %w", err)
	}
	profOverlay, err := profile.LoadProfilesOverlay(profilesRoot, coreCfg.Lang, *distro)
	if err != nil {
		return fmt.Errorf("load profiles overlay: %w", err)
	}

	entries := make([]profile.Entry, len(rowsMeta))
	profileMeta := make([]search.ProfileMeta, len(rowsMeta))
	for i, rm := range rowsMeta {
		e := rm.entry
		if ov, ok := profOverride[e.Name]; ok {
			if ov.DescOverride != "" {
				e.Profile.Desc = ov.DescOverride
			}
			if ov.GuideOverride != "" {
				e.Profile.Guide = ov.GuideOverride
			}
			if ov.LongDescOverride != "" {
				e.Profile.LongDesc = ov.LongDescOverride
			}
		}
		if rm.hasInstalled {
			if tok := strings.TrimSpace(rm.rec.Token); tok != "" && tok != "-" {
				if e.Profile.Tags != "" {
					e.Profile.Tags = e.Profile.Tags + " " + tok
				} else {
					e.Profile.Tags = tok
				}
			}
		}
		entries[i] = e

		var metaSources []string
		if !rm.isOther {
			metaSources = slices.Clone(rm.entry.Sources)
		}
		var metaSync string
		if !rm.isOther && syncMap != nil {
			metaSync = entry.ParseSyncState(syncMap[rm.entry.Name]).String()
		}
		profileMeta[i] = search.ProfileMeta{
			Sources:   metaSources,
			States:    profileRowStates(rm),
			SyncState: metaSync,
		}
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
		km, err = loadKeywordMap(profilesRoot)
		if err != nil {
			return fmt.Errorf("load keyword map: %w", err)
		}
	}
	descOverlay, err := catalog.LoadDescOverlay(profilesRoot, coreCfg.Lang, *distro)
	if err != nil {
		return fmt.Errorf("load desc overlay: %w", err)
	}

	results := search.Run(search.Options{
		Query:       *query,
		Distro:      *distro,
		Scope:       *scope,
		RepoFilter:  *repoFilter,
		Profiles:    entries,
		ProfileMeta: profileMeta,
		Catalog:     cat,
		KeywordMap:  km,
		DescOverlay: descOverlay,
	})

	if *explainScore {
		for _, r := range results {
			fmt.Fprintln(out, search.FormatScoreBreakdown(r))
		}
		return nil
	}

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
		var sources []string
		rowToken := "-"
		rowSnap := "-"
		confPath := ""
		payload := ""

		entryScope := r.Source
		if entryScope == "catalog" {
			entryScope = *distro
		}

		if r.Source == "profile" && r.ProfileIndex >= 0 && r.ProfileIndex < len(rowsMeta) {
			rm := rowsMeta[r.ProfileIndex]
			states = profileRowStates(rm)
			if rm.isOther {
				// Case C / D: never merge .conf, never touch $PNIX_STATE_DIR.
				if rm.rec.Token != "" {
					rowToken = rm.rec.Token
				}
				rowSnap = "-"
				payload = formatOtherID(r.Name, rm.rec.Token, rm.rec.OwnerUID)
			} else {
				sources = slices.Clone(rm.entry.Sources)
				confPath = rm.entry.Conf
				if rm.hasInstalled {
					tok := rm.rec.Token
					snapTok, snapStat := lookupSnapshotForToken(stateDir, *distro, r.Name, tok)
					if tok == "" && snapTok != "" {
						tok = snapTok
					} else if tok == "" && envToken != "" {
						tok = envToken
					}
					if tok != "" {
						rowToken = tok
					}
					if snapStat != "" {
						rowSnap = snapStat
					}
					payload = entry.FormatID("profile", r.Name, rowToken, "")
				} else {
					payload = "profile:" + r.Name
				}
			}
		} else {
			payload = entryScope + ":" + r.Name
			if r.RepoID != "" {
				payload += ":" + r.RepoID
			}
		}

		e := entry.Entry{
			ID:          payload,
			Scope:       entryScope,
			Name:        r.Name,
			Sources:     sources,
			States:      states,
			Token:       rowToken,
			Snapshot:    rowSnap,
			Desc:        r.Desc,
			DescOverlay: r.DescOverlay,
			Note:        r.Note,
			NoteOverlay: r.NoteOverlay,
			Tags:        splitTags(r.Tags),
			Version:     r.Version,
			RepoID:      r.RepoID,
			RepoURL:     r.RepoURL,
			ConfPath:    confPath,
		}
		if r.Source == "profile" {
			if pov, ok := profOverlay[r.Name]; ok {
				if e.DescOverlay == "" {
					e.DescOverlay = pov.DescOverlay
				}
				e.GuideOverlay = pov.GuideOverlay
				e.LongDescOverlay = pov.LongDescOverlay
			}
		}
		if r.Source == "profile" && syncMap != nil {
			e.SyncState = entry.ParseSyncState(syncMap[r.Name])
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

func cmdGCScan(args []string) error {
	fs := flag.NewFlagSet("gc-scan", flag.ContinueOnError)
	distro := fs.String("distro", envOr("PNIX_DISTRO", "void"), "distro name")
	stateDir := fs.String("state-dir", resolveStateDir(), "pnix state directory")
	installedStdin := fs.Bool("installed-stdin", false, "read installed profile names from stdin")
	outFormat := fs.String("format", "tsv", "output format: tsv|table")
	if err := fs.Parse(args); err != nil {
		return err
	}

	var installed []string
	if *installedStdin {
		sc := bufio.NewScanner(os.Stdin)
		for sc.Scan() {
			if line := strings.TrimSpace(sc.Text()); line != "" {
				installed = append(installed, line)
			}
		}
		if err := sc.Err(); err != nil {
			return err
		}
	}

	items, err := gc.Scan(gc.ScanOptions{
		Distro:    *distro,
		StateDir:  *stateDir,
		Installed: installed,
	})
	if err != nil {
		return err
	}

	switch *outFormat {
	case "table":
		headers := []string{"PROFILE", "ORIGIN", "REFCOUNT"}
		var rows [][]string
		for _, it := range items {
			rows = append(rows, []string{it.Name, it.Origin, fmt.Sprintf("%d", it.RefCount)})
		}
		if len(rows) > 0 {
			fmt.Print(format.AlignTable(headers, rows, true))
		}
	default:
		for _, it := range items {
			fmt.Printf("%s\t%s\t%d\n", it.Name, it.Origin, it.RefCount)
		}
	}
	return nil
}
