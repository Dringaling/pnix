// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package views

import (
	"bufio"
	"fmt"
	"os"
	"strings"

	"pnix-core/internal/entry"
)

// FieldKind identifies the value type returned by ExtractField.
type FieldKind uint8

const (
	KindString FieldKind = iota
	KindBool
	KindSlice
)

// FieldValue holds a typed value extracted from an entry.Entry without reflection.
type FieldValue struct {
	Kind  FieldKind
	Str   string
	Bool  bool
	Slice []string
}

// Config stores view definitions keyed by (mode, frontend).
type Config struct {
	rules map[string][]string
}

func ruleKey(mode, frontend string) string {
	return mode + "\x00" + frontend
}

// Load parses defaultPath and overlays localPath (if present), failing fast on unknown fields.
func Load(defaultPath, localPath string) (*Config, error) {
	cfg := &Config{rules: make(map[string][]string)}
	if defaultPath != "" {
		if err := cfg.loadFile(defaultPath); err != nil {
			return nil, err
		}
	}
	if localPath != "" {
		if _, err := os.Stat(localPath); err == nil {
			if err := cfg.loadFile(localPath); err != nil {
				return nil, err
			}
		}
	}
	return cfg, nil
}

func (c *Config) loadFile(path string) error {
	f, err := os.Open(path)
	if err != nil {
		return fmt.Errorf("open views config %s: %w", path, err)
	}
	defer f.Close()

	sc := bufio.NewScanner(f)
	lineNum := 0
	for sc.Scan() {
		lineNum++
		line := strings.TrimSpace(sc.Text())
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		parts := strings.Split(line, "\t")
		if len(parts) < 3 {
			return fmt.Errorf("%s:%d: expected 3 tab-separated columns (mode, frontend, fields)", path, lineNum)
		}
		mode := strings.TrimSpace(parts[0])
		frontend := strings.TrimSpace(parts[1])
		rawFieldSpec := strings.Join(parts[2:], " ")
		rawFields := strings.FieldsFunc(rawFieldSpec, func(r rune) bool {
			return r == ',' || r == ' ' || r == '\t'
		})
		fields := make([]string, 0, len(rawFields))
		for _, rf := range rawFields {
			name := strings.TrimSpace(rf)
			if name == "" {
				continue
			}
			if !IsValidField(name) {
				return fmt.Errorf("%s:%d: unknown view field %q", path, lineNum, name)
			}
			fields = append(fields, name)
		}
		if len(fields) == 0 {
			return fmt.Errorf("%s:%d: empty field list for (%s, %s)", path, lineNum, mode, frontend)
		}
		c.rules[ruleKey(mode, frontend)] = fields
	}
	if err := sc.Err(); err != nil {
		return fmt.Errorf("read views config %s: %w", path, err)
	}
	return nil
}

// Resolve looks up (mode, frontend), normalizing any "pnix-" prefix, and falls back to (mode, "all").
func (c *Config) Resolve(mode, frontend string) ([]string, error) {
	if c == nil {
		return nil, fmt.Errorf("views config not loaded")
	}
	fe := strings.TrimSpace(frontend)
	if fe != "" {
		if fields, ok := c.rules[ruleKey(mode, fe)]; ok {
			return fields, nil
		}
		norm := strings.TrimPrefix(fe, "pnix-")
		if norm != fe {
			if fields, ok := c.rules[ruleKey(mode, norm)]; ok {
				return fields, nil
			}
		}
	}
	if fields, ok := c.rules[ruleKey(mode, "all")]; ok {
		return fields, nil
	}
	return nil, fmt.Errorf("no view rule for mode=%q frontend=%q", mode, frontend)
}

// IsValidField reports whether field is a recognized Entry field name.
func IsValidField(field string) bool {
	_, err := ExtractField(entry.Entry{}, field)
	return err == nil
}

// ExtractField maps a views.tsv field name to an entry.Entry value via a single switch (no reflect).
func ExtractField(e entry.Entry, field string) (FieldValue, error) {
	switch strings.ToLower(strings.TrimSpace(field)) {
	case "id":
		return FieldValue{Kind: KindString, Str: e.ID}, nil
	case "scope":
		return FieldValue{Kind: KindString, Str: e.Scope}, nil
	case "name":
		return FieldValue{Kind: KindString, Str: e.Name}, nil
	case "sources":
		return FieldValue{Kind: KindSlice, Slice: e.Sources}, nil
	case "source":
		return FieldValue{Kind: KindString, Str: e.Source}, nil
	case "states":
		return FieldValue{Kind: KindSlice, Slice: e.States}, nil
	case "state", "status":
		return FieldValue{Kind: KindString, Str: e.State}, nil
	case "is_installed":
		return FieldValue{Kind: KindBool, Bool: e.IsInstalled}, nil
	case "is_enabled":
		return FieldValue{Kind: KindBool, Bool: e.IsEnabled}, nil
	case "token":
		return FieldValue{Kind: KindString, Str: e.Token}, nil
	case "snapshot":
		return FieldValue{Kind: KindString, Str: e.Snapshot}, nil
	case "sync-state", "sync_state":
		return FieldValue{Kind: KindString, Str: e.SyncState.String()}, nil
	case "desc":
		return FieldValue{Kind: KindString, Str: e.Desc}, nil
	case "desc_overlay":
		return FieldValue{Kind: KindString, Str: e.DescOverlay}, nil
	case "note":
		return FieldValue{Kind: KindString, Str: e.Note}, nil
	case "note_overlay":
		return FieldValue{Kind: KindString, Str: e.NoteOverlay}, nil
	case "guide":
		return FieldValue{Kind: KindString, Str: e.Guide}, nil
	case "guide_overlay":
		return FieldValue{Kind: KindString, Str: e.GuideOverlay}, nil
	case "long_desc":
		return FieldValue{Kind: KindString, Str: e.LongDesc}, nil
	case "long_desc_overlay":
		return FieldValue{Kind: KindString, Str: e.LongDescOverlay}, nil
	case "tags":
		return FieldValue{Kind: KindSlice, Slice: e.Tags}, nil
	case "version":
		return FieldValue{Kind: KindString, Str: e.Version}, nil
	case "repo", "repo_id":
		return FieldValue{Kind: KindString, Str: e.RepoID}, nil
	case "repo_url":
		return FieldValue{Kind: KindString, Str: e.RepoURL}, nil
	case "deps":
		return FieldValue{Kind: KindSlice, Slice: e.Deps}, nil
	case "pre_deps":
		return FieldValue{Kind: KindSlice, Slice: e.PreDeps}, nil
	case "pre_dep_profiles":
		return FieldValue{Kind: KindSlice, Slice: e.PreDepProfiles}, nil
	case "src_deps":
		return FieldValue{Kind: KindSlice, Slice: e.SrcDeps}, nil
	case "vup_deps":
		return FieldValue{Kind: KindSlice, Slice: e.VupDeps}, nil
	case "repos":
		return FieldValue{Kind: KindSlice, Slice: e.Repos}, nil
	case "hooks":
		return FieldValue{Kind: KindSlice, Slice: e.Hooks}, nil
	case "warning":
		return FieldValue{Kind: KindString, Str: e.Warning}, nil
	case "notes":
		return FieldValue{Kind: KindString, Str: e.Notes}, nil
	case "conf_path":
		return FieldValue{Kind: KindString, Str: e.ConfPath}, nil
	case "hooks_path":
		return FieldValue{Kind: KindString, Str: e.HooksPath}, nil
	case "conf_details":
		return FieldValue{Kind: KindString, Str: e.ConfDetails}, nil
	case "hooks_details":
		return FieldValue{Kind: KindString, Str: e.HooksDetails}, nil
	default:
		return FieldValue{}, fmt.Errorf("unknown field %q", field)
	}
}
