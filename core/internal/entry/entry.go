// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package entry

import (
	"slices"
	"strings"

	"pnix-core/internal/config"
)

// SyncState represents the upstream/local synchronization status of a profile.
type SyncState uint8

const (
	SyncStateNone SyncState = iota
	SyncStateUpToDate
	SyncStateLocalChanged
	SyncStateUpstreamChanged
	SyncStateBothChanged
	SyncStateRemoved
	SyncStateUnknown
	SyncStateLocalOnly
)

// String returns the canonical text representation of SyncState, or "" for SyncStateNone (0).
func (s SyncState) String() string {
	switch s {
	case SyncStateNone:
		return ""
	case SyncStateUpToDate:
		return "up-to-date"
	case SyncStateLocalChanged:
		return "local-changed"
	case SyncStateUpstreamChanged:
		return "upstream-changed"
	case SyncStateBothChanged:
		return "both-changed"
	case SyncStateRemoved:
		return "removed"
	case SyncStateUnknown:
		return "unknown"
	case SyncStateLocalOnly:
		return "local-only"
	default:
		return ""
	}
}

// ParseSyncState maps a canonical sync-state label back to SyncState.
func ParseSyncState(s string) SyncState {
	switch strings.TrimSpace(s) {
	case "up-to-date":
		return SyncStateUpToDate
	case "local-changed":
		return SyncStateLocalChanged
	case "upstream-changed":
		return SyncStateUpstreamChanged
	case "both-changed":
		return SyncStateBothChanged
	case "removed":
		return SyncStateRemoved
	case "unknown":
		return SyncStateUnknown
	case "local-only":
		return SyncStateLocalOnly
	default:
		return SyncStateNone
	}
}

// Entry is the unified data model shared by all pnix frontends.
type Entry struct {
	// Group 1: Identity & Source
	ID      string
	Scope   string
	Name    string
	Sources []string
	Source  string

	// Group 2: State
	States      []string
	State       string
	IsInstalled bool
	IsEnabled   bool
	Token       string
	Snapshot    string
	SyncState   SyncState

	// Group 3: Description & Search
	Desc            string
	DescOverlay     string
	Note            string
	NoteOverlay     string
	Guide           string
	GuideOverlay    string
	LongDesc        string
	LongDescOverlay string
	Tags            []string
	ManualTags      []string
	AutoTags        []string
	Version         string
	RepoID          string
	RepoURL         string

	// Group 4: Technical Details (Lazy Load)
	Deps           []string
	PreDeps        []string
	PreDepProfiles []string
	SrcDeps        []string
	VupDeps        []string
	Repos          []string
	Hooks          []string
	Warning        string
	Notes          string
	ConfPath       string
	HooksPath      string
	ConfDetails    string
	HooksDetails   string
}

// ApplyPriorities computes top Source, top State, IsInstalled, IsEnabled, and default placeholders.
func (e *Entry) ApplyPriorities(cfg config.Config) {
	e.Source = cfg.TopSource(e.Sources)
	if e.Source == "" {
		e.Source = "-"
	}
	e.State = cfg.TopState(e.States)
	if e.State == "" {
		e.State = "-"
	}
	e.IsInstalled = slices.Contains(e.States, "installed") ||
		slices.Contains(e.States, "old-token") ||
		slices.Contains(e.States, "legacy-token")
	e.IsEnabled = slices.Contains(e.States, "enabled")
	if e.Token == "" {
		e.Token = "-"
	}
	if e.Snapshot == "" {
		e.Snapshot = "-"
	}
	if e.ID == "" && e.Scope != "" && e.Name != "" {
		e.ID = FormatID(e.Scope, e.Name, e.Token, e.RepoID)
	}
}

// FormatID builds the canonical payload ID: scope:name[:token[:repo_id]].
func FormatID(scope, name, token, repoID string) string {
	id := scope + ":" + name
	hasToken := token != "" && token != "-"
	hasRepo := repoID != "" && repoID != "-"
	if hasToken {
		id += ":" + token
		if hasRepo {
			id += ":" + repoID
		}
	} else if hasRepo {
		id += ":" + repoID
	}
	return id
}

// ParseID splits a payload ID into scope, name, token, and repoID.
func ParseID(id string) (scope, name, token, repoID string) {
	parts := strings.Split(id, ":")
	if len(parts) >= 1 {
		scope = parts[0]
	}
	if len(parts) >= 2 {
		name = parts[1]
	}
	if len(parts) == 3 {
		if scope == "community" {
			repoID = parts[2]
		} else {
			token = parts[2]
		}
	} else if len(parts) >= 4 {
		token = parts[2]
		repoID = parts[3]
	}
	return scope, name, token, repoID
}
