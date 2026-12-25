// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package gc

import (
	"bufio"
	"os"
	"path/filepath"
	"sort"
	"strings"

	"pnix-core/internal/profile"
)

// ScanOptions configures read-only pre-dep refcount scanning.
type ScanOptions struct {
	Distro    string
	StateDir  string
	Installed []string
}

// UnusedPreDep represents an installed pre_dep profile unreachable from any manual root.
type UnusedPreDep struct {
	Name     string
	Origin   string
	RefCount int
}

// Scan inspects installed snapshots under <StateDir>/<Distro>/installed/<P>/,
// runs mark-and-sweep from manual roots over PRE_DEP_PROFILES edges, and returns
// unreachable pre_dep profiles in reverse topological order (parents before children).
func Scan(opts ScanOptions) ([]UnusedPreDep, error) {
	distro := opts.Distro
	if distro == "" {
		distro = "void"
	}

	installedSet := make(map[string]bool, len(opts.Installed))
	var installed []string
	for _, raw := range opts.Installed {
		name := strings.TrimSpace(raw)
		if name == "" || installedSet[name] {
			continue
		}
		installedSet[name] = true
		installed = append(installed, name)
	}
	sort.Strings(installed)
	if len(installed) == 0 {
		return nil, nil
	}

	origin := make(map[string]string, len(installed))
	edges := make(map[string][]string, len(installed))

	installedRoot := filepath.Join(opts.StateDir, distro, "installed")
	for _, name := range installed {
		snapDir := filepath.Join(installedRoot, name)
		org := readInstallOrigin(filepath.Join(snapDir, "meta"))
		origin[name] = org

		confPath := filepath.Join(snapDir, name+".conf")
		if p, err := profile.ParseConf(confPath); err == nil {
			seenDep := make(map[string]bool)
			addEdge := func(dep string) {
				if dep == "" || dep == name || !installedSet[dep] || seenDep[dep] {
					return
				}
				seenDep[dep] = true
				edges[name] = append(edges[name], dep)
			}
			if p.PreDepProfiles != "" {
				for _, dep := range parsePreDepList(p.PreDepProfiles) {
					addEdge(dep)
				}
			}
			if len(p.SrcDeps) > 0 && name != "xbps-src-tools" {
				addEdge("xbps-src-tools")
			}
			if len(p.VupDeps) > 0 && name != "vup-tools" {
				addEdge("vup-tools")
			}
		}
	}

	// Mark-and-sweep from all manual roots.
	reachable := make(map[string]bool, len(installed))
	var queue []string
	for _, name := range installed {
		if origin[name] != "pre_dep" {
			reachable[name] = true
			queue = append(queue, name)
		}
	}
	for len(queue) > 0 {
		cur := queue[0]
		queue = queue[1:]
		for _, dep := range edges[cur] {
			if !reachable[dep] {
				reachable[dep] = true
				queue = append(queue, dep)
			}
		}
	}

	// Collect unreachable pre_dep profiles.
	unusedSet := make(map[string]bool)
	for _, name := range installed {
		if origin[name] == "pre_dep" && !reachable[name] {
			unusedSet[name] = true
		}
	}
	if len(unusedSet) == 0 {
		return nil, nil
	}

	// Order unused profiles so parents come before their pre_dep children.
	// In the unused subgraph, edge u -> v means u depends on v, so u has in-degree 0
	// and is removed before v.
	inDegree := make(map[string]int, len(unusedSet))
	for u := range unusedSet {
		inDegree[u] = 0
	}
	for u := range unusedSet {
		for _, v := range edges[u] {
			if unusedSet[v] {
				inDegree[v]++
			}
		}
	}

	var ready []string
	for u, deg := range inDegree {
		if deg == 0 {
			ready = append(ready, u)
		}
	}
	sort.Strings(ready)

	ordered := make([]string, 0, len(unusedSet))
	emitted := make(map[string]bool, len(unusedSet))
	for len(ready) > 0 {
		u := ready[0]
		ready = ready[1:]
		if emitted[u] {
			continue
		}
		emitted[u] = true
		ordered = append(ordered, u)
		for _, v := range edges[u] {
			if !unusedSet[v] || emitted[v] {
				continue
			}
			inDegree[v]--
			if inDegree[v] == 0 {
				ready = append(ready, v)
				sort.Strings(ready)
			}
		}
	}

	// Append any remaining nodes involved in cycles deterministically.
	if len(ordered) < len(unusedSet) {
		var rest []string
		for u := range unusedSet {
			if !emitted[u] {
				rest = append(rest, u)
			}
		}
		sort.Strings(rest)
		ordered = append(ordered, rest...)
	}

	out := make([]UnusedPreDep, 0, len(ordered))
	for _, name := range ordered {
		out = append(out, UnusedPreDep{
			Name:     name,
			Origin:   "pre_dep",
			RefCount: 0,
		})
	}
	return out, nil
}

func readInstallOrigin(metaPath string) string {
	f, err := os.Open(metaPath)
	if err != nil {
		return "manual"
	}
	defer f.Close()

	sc := bufio.NewScanner(f)
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if strings.HasPrefix(line, "INSTALL_ORIGIN=") {
			val := strings.TrimSpace(strings.TrimPrefix(line, "INSTALL_ORIGIN="))
			if val == "pre_dep" {
				return "pre_dep"
			}
			return "manual"
		}
	}
	return "manual"
}

func parsePreDepList(raw string) []string {
	var out []string
	for _, line := range strings.Split(raw, "\n") {
		if idx := strings.IndexByte(line, '#'); idx >= 0 {
			line = line[:idx]
		}
		for _, field := range strings.Fields(line) {
			if field != "" {
				out = append(out, field)
			}
		}
	}
	return out
}
