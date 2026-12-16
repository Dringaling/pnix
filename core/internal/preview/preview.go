// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package preview

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	"pnix-core/internal/catalog"
	"pnix-core/internal/profile"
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
	var foundComm *catalog.CommunityPkg
	var foundCat *catalog.CatalogPkg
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
		if foundComm.Desc != "" && foundComm.Desc != "-" {
			fmt.Fprintf(&b, "Desc: %s\n", foundComm.Desc)
		}
		if foundComm.LongDesc != "" && foundComm.LongDesc != "-" {
			fmt.Fprintf(&b, "LongDesc: %s\n", foundComm.LongDesc)
		}
		if foundComm.Tags != "" && foundComm.Tags != "-" {
			fmt.Fprintf(&b, "Tags: %s\n", foundComm.Tags)
		}
		if repoURL != "" {
			fmt.Fprintf(&b, "Repo: %s\n", repoURL)
		}
		ver := fetchDynamicVersion(resolveDriver(opts), foundComm.Package, repoURL)
		fmt.Fprintf(&b, "Version: %s\n", ver)
		return b.String(), nil
	}

	if foundCat != nil {
		fmt.Fprintf(&b, "Source: catalog\n")
		fmt.Fprintf(&b, "Name: %s\n", foundCat.Package)
		if foundCat.Desc != "" {
			fmt.Fprintf(&b, "Desc: %s\n", foundCat.Desc)
		}
		if foundCat.Tags != "" && foundCat.Tags != "-" {
			fmt.Fprintf(&b, "Tags: %s\n", foundCat.Tags)
		}
		if foundCat.Note != "" && foundCat.Note != "-" {
			fmt.Fprintf(&b, "Note: %s\n", foundCat.Note)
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
