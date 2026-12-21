// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package preview

import (
	"context"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	"pnix-core/internal/catalog"
	"pnix-core/internal/entry"
	"pnix-core/internal/i18n"
	"pnix-core/internal/profile"
	"pnix-core/internal/views"
)

// Options configures preview rendering.
type Options struct {
	Kind         string // profile or package
	Target       string
	RepoURL      string
	ConfigFile   string
	PnixRoot     string
	Backend      string
	SearchDriver string // optional override (PNIX_SEARCH_DRIVER)
	Profiles     []profile.Entry
	Catalog      *catalog.Catalog
}

func resolveDriver(opts Options) string {
	if opts.SearchDriver != "" {
		return opts.SearchDriver
	}
	if env := os.Getenv("PNIX_SEARCH_DRIVER"); env != "" {
		return env
	}
	if opts.PnixRoot != "" && opts.Backend != "" {
		cand := filepath.Join(opts.PnixRoot, "drivers", opts.Backend, opts.Backend+"ix-search.sh")
		if _, err := os.Stat(cand); err == nil {
			return cand
		}
	}
	return ""
}

func fetchDynamicVersion(driver, pkg, repoURL string) string {
	if driver == "" || pkg == "" {
		return "(unavailable)"
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()

	args := []string{"--version", pkg}
	if repoURL != "" {
		args = append(args, "--repo", repoURL)
	}
	cmd := exec.CommandContext(ctx, driver, args...)
	out, err := cmd.Output()
	if err != nil {
		return "(unavailable)"
	}
	ver := strings.TrimSpace(string(out))
	if ver == "" {
		return "(unavailable)"
	}
	return ver
}

// Render produces a human-readable preview block for a profile or package.
func Render(opts Options) (string, error) {
	var b strings.Builder

	if opts.Kind == "profile" {
		for _, e := range opts.Profiles {
			if e.Name == opts.Target || e.Profile.Name == opts.Target {
				fmt.Fprintf(&b, "Source: %s\n", e.Source)
				fmt.Fprintf(&b, "Name: %s\n", e.Name)
				if e.Profile.Version != "" {
					fmt.Fprintf(&b, "Version: %s\n", e.Profile.Version)
				}
				if e.Profile.Desc != "" {
					fmt.Fprintf(&b, "Desc: %s\n", e.Profile.Desc)
				}
				if e.Profile.Tags != "" {
					fmt.Fprintf(&b, "Tags: %s\n", e.Profile.Tags)
				}
				if len(e.Profile.Deps) > 0 {
					fmt.Fprintf(&b, "Deps: %s\n", strings.Join(e.Profile.Deps, ", "))
				}
				if e.Profile.Warning != "" {
					fmt.Fprintf(&b, "Warning: %s\n", e.Profile.Warning)
				}
				fmt.Fprintf(&b, "Path: %s\n", e.Conf)
				return b.String(), nil
			}
		}
		return "", fmt.Errorf("profile not found: %s", opts.Target)
	}

	// Package preview: check community catalog first, then official catalog.
	var foundComm *catalog.PkgRow
	var foundCat *catalog.PkgRow
	if opts.Catalog != nil {
		for i := range opts.Catalog.Community {
			if opts.Catalog.Community[i].Package == opts.Target {
				foundComm = &opts.Catalog.Community[i]
				break
			}
		}
		for i := range opts.Catalog.Packages {
			if opts.Catalog.Packages[i].Package == opts.Target {
				foundCat = &opts.Catalog.Packages[i]
				break
			}
		}
	}

	repoURL := opts.RepoURL
	if foundComm != nil {
		if repoURL == "" {
			repoURL = foundComm.RepoURL
		}
		fmt.Fprintf(&b, "Source: community (%s)\n", foundComm.RepoID)
		fmt.Fprintf(&b, "Name: %s\n", foundComm.Package)
		if foundComm.Desc != "" {
			fmt.Fprintf(&b, "Desc: %s\n", foundComm.Desc)
		}
		if foundComm.LongDesc != "" {
			fmt.Fprintf(&b, "LongDesc: %s\n", foundComm.LongDesc)
		}
		if len(foundComm.Tags) > 0 {
			fmt.Fprintf(&b, "Tags: %s\n", strings.Join(foundComm.Tags, ","))
		}
		if repoURL != "" {
			fmt.Fprintf(&b, "Repo: %s\n", repoURL)
		}
		ver := fetchDynamicVersion(resolveDriver(opts), foundComm.Package, repoURL)
		fmt.Fprintf(&b, "Version: %s\n", ver)
		return b.String(), nil
	}

	if foundCat != nil {
		if repoURL == "" {
			repoURL = foundCat.RepoURL
		}
		fmt.Fprintf(&b, "Source: catalog\n")
		fmt.Fprintf(&b, "Name: %s\n", foundCat.Package)
		if foundCat.Desc != "" {
			fmt.Fprintf(&b, "Desc: %s\n", foundCat.Desc)
		}
		if foundCat.LongDesc != "" {
			fmt.Fprintf(&b, "LongDesc: %s\n", foundCat.LongDesc)
		}
		if len(foundCat.Tags) > 0 {
			fmt.Fprintf(&b, "Tags: %s\n", strings.Join(foundCat.Tags, ","))
		}
		if repoURL != "" {
			ver := fetchDynamicVersion(resolveDriver(opts), foundCat.Package, repoURL)
			fmt.Fprintf(&b, "Version: %s\n", ver)
		}
		return b.String(), nil
	}

	// Fallback for repo-only package
	fmt.Fprintf(&b, "Source: repo\n")
	fmt.Fprintf(&b, "Name: %s\n", opts.Target)
	if repoURL != "" {
		fmt.Fprintf(&b, "Repo: %s\n", repoURL)
	}
	ver := fetchDynamicVersion(resolveDriver(opts), opts.Target, repoURL)
	fmt.Fprintf(&b, "Version: %s\n", ver)
	return b.String(), nil
}

// LoadDetails lazily populates Group 4 technical details for a single Entry.
func LoadDetails(e *entry.Entry) error {
	if e == nil {
		return fmt.Errorf("nil entry")
	}
	if e.ConfPath != "" {
		raw, err := os.ReadFile(e.ConfPath)
		if err != nil {
			return fmt.Errorf("read conf %s: %w", e.ConfPath, err)
		}
		e.ConfDetails = string(raw)
		if p, parseErr := profile.ParseConf(e.ConfPath); parseErr == nil {
			if e.Version == "" {
				e.Version = p.Version
			}
			if e.Desc == "" {
				e.Desc = p.Desc
			}
			if e.Guide == "" {
				e.Guide = p.Guide
			}
			if e.LongDesc == "" {
				e.LongDesc = p.LongDesc
			}
			if len(e.Tags) == 0 && p.Tags != "" {
				e.Tags = strings.Fields(p.Tags)
			}
			if len(e.Deps) == 0 {
				e.Deps = p.Deps
			}
			if len(e.PreDeps) == 0 {
				e.PreDeps = p.PreDeps
			}
			if len(e.PreDepProfiles) == 0 && p.PreDepProfiles != "" {
				e.PreDepProfiles = strings.Fields(p.PreDepProfiles)
			}
			if len(e.SrcDeps) == 0 {
				e.SrcDeps = p.SrcDeps
			}
			if len(e.VupDeps) == 0 && p.RawFields["VUP_DEPS"] != "" {
				e.VupDeps = strings.Fields(p.RawFields["VUP_DEPS"])
			}
			if len(e.Repos) == 0 && p.Repos != "" {
				e.Repos = strings.Fields(p.Repos)
			}
			if e.Warning == "" {
				e.Warning = p.Warning
			}
			if e.Notes == "" && p.RawFields["NOTES"] != "" {
				e.Notes = strings.TrimSpace(p.RawFields["NOTES"])
			}
		}
	}
	if e.HooksPath != "" {
		raw, err := os.ReadFile(e.HooksPath)
		if err != nil {
			if os.IsNotExist(err) {
				e.HooksPath = ""
			} else {
				return fmt.Errorf("read hooks %s: %w", e.HooksPath, err)
			}
		} else {
			e.HooksDetails = string(raw)
			e.Hooks = ParseActiveHooks(e.HooksDetails)
		}
	}
	return nil
}

// ParseActiveHooks extracts shell function names that have at least one non-comment executable line.
func ParseActiveHooks(content string) []string {
	var hooks []string
	lines := strings.Split(content, "\n")

	inFunc := false
	funcName := ""
	braceDepth := 0
	hasBody := false

	for _, rawLine := range lines {
		line := strings.TrimSpace(rawLine)
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		if !inFunc {
			name, opens, rest := parseFuncHeader(line)
			if name == "" {
				continue
			}
			inFunc = true
			funcName = name
			braceDepth = opens
			hasBody = false
			if rest != "" && rest != "{" && rest != "}" && rest != ":" {
				hasBody = true
			}
			if braceDepth == 0 {
				if hasBody {
					hooks = append(hooks, funcName)
				}
				inFunc = false
				funcName = ""
			}
			continue
		}

		// Strip trailing inline comment for simple body detection.
		clean := line
		if idx := strings.Index(clean, " #"); idx >= 0 {
			clean = strings.TrimSpace(clean[:idx])
		}
		opens := strings.Count(clean, "{")
		closes := strings.Count(clean, "}")
		braceDepth += opens - closes

		bodyCheck := strings.TrimSpace(strings.Trim(clean, "{}"))
		if bodyCheck != "" && bodyCheck != ":" {
			hasBody = true
		}
		if braceDepth <= 0 {
			if hasBody {
				hooks = append(hooks, funcName)
			}
			inFunc = false
			funcName = ""
			braceDepth = 0
		}
	}
	return hooks
}

func parseFuncHeader(line string) (name string, braceDelta int, rest string) {
	s := line
	if strings.HasPrefix(s, "function ") {
		s = strings.TrimSpace(strings.TrimPrefix(s, "function "))
	}
	idx := strings.Index(s, "()")
	if idx <= 0 {
		return "", 0, ""
	}
	cand := strings.TrimSpace(s[:idx])
	for i := 0; i < len(cand); i++ {
		c := cand[i]
		if !((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_') {
			return "", 0, ""
		}
	}
	after := strings.TrimSpace(s[idx+2:])
	opens := strings.Count(after, "{")
	closes := strings.Count(after, "}")
	trimmedRest := strings.TrimSpace(strings.Trim(after, "{}"))
	return cand, opens - closes, trimmedRest
}

// RenderEntry renders a single Entry according to views.tsv fields and i18n labels.
// Empty strings and empty slices are hidden; non-empty slices show their count on the label.
func RenderEntry(w io.Writer, e entry.Entry, fields []string, cat *i18n.Catalog) error {
	for _, field := range fields {
		val, err := views.ExtractField(e, field)
		if err != nil {
			return fmt.Errorf("extract preview field %q: %w", field, err)
		}
		label, err := cat.Get(i18n.FieldKey(field))
		if err != nil {
			return err
		}
		switch val.Kind {
		case views.KindString:
			if val.Str == "" {
				continue
			}
			if strings.Contains(val.Str, "\n") {
				if _, err := fmt.Fprintf(w, "%s:\n%s\n", label, strings.TrimRight(val.Str, "\n")); err != nil {
					return fmt.Errorf("write preview field %q: %w", field, err)
				}
			} else {
				if _, err := fmt.Fprintf(w, "%s: %s\n", label, val.Str); err != nil {
					return fmt.Errorf("write preview field %q: %w", field, err)
				}
			}
		case views.KindBool:
			boolKey := "msg.core_bool_no"
			if val.Bool {
				boolKey = "msg.core_bool_yes"
			}
			boolLabel, err := cat.Get(boolKey)
			if err != nil {
				return err
			}
			if _, err := fmt.Fprintf(w, "%s: %s\n", label, boolLabel); err != nil {
				return fmt.Errorf("write preview field %q: %w", field, err)
			}
		case views.KindSlice:
			if len(val.Slice) == 0 {
				continue
			}
			if _, err := fmt.Fprintf(w, "%s (%d): %s\n", label, len(val.Slice), strings.Join(val.Slice, ", ")); err != nil {
				return fmt.Errorf("write preview field %q: %w", field, err)
			}
		}
	}
	return nil
}
