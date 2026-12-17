// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package entry

import (
	"testing"

	"pnix-core/internal/config"
)

func TestSyncStateString(t *testing.T) {
	cases := []struct {
		state SyncState
		want  string
	}{
		{SyncState(0), ""},
		{SyncStateNone, ""},
		{SyncStateUpToDate, "up-to-date"},
		{SyncStateLocalChanged, "local-changed"},
		{SyncStateUpstreamChanged, "upstream-changed"},
		{SyncStateBothChanged, "both-changed"},
		{SyncStateRemoved, "removed"},
		{SyncStateUnknown, "unknown"},
		{SyncStateLocalOnly, "local-only"},
	}
	for _, tc := range cases {
		if got := tc.state.String(); got != tc.want {
			t.Errorf("SyncState(%d).String() = %q, want %q", tc.state, got, tc.want)
		}
	}
}

func TestEntryApplyPriorities(t *testing.T) {
	cfg := config.Default()

	eEmpty := Entry{
		Scope:   "profile",
		Name:    "vim",
		Sources: []string{"cached", "local"},
	}
	eEmpty.ApplyPriorities(cfg)

	if eEmpty.Source != "local" {
		t.Errorf("Source = %q, want %q", eEmpty.Source, "local")
	}
	if eEmpty.State != "-" {
		t.Errorf("State with empty States = %q, want %q", eEmpty.State, "-")
	}
	if eEmpty.IsInstalled || eEmpty.IsEnabled {
		t.Errorf("expected IsInstalled=false and IsEnabled=false, got %v/%v", eEmpty.IsInstalled, eEmpty.IsEnabled)
	}
	if eEmpty.Token != "-" {
		t.Errorf("Token default = %q, want %q", eEmpty.Token, "-")
	}

	eActive := Entry{
		Scope:   "profile",
		Name:    "tmux",
		Sources: []string{"cached"},
		States:  []string{"enabled", "installed"},
	}
	eActive.ApplyPriorities(cfg)
	if eActive.State != "installed" {
		t.Errorf("State = %q, want %q", eActive.State, "installed")
	}
	if !eActive.IsInstalled || !eActive.IsEnabled {
		t.Errorf("expected IsInstalled=true and IsEnabled=true, got %v/%v", eActive.IsInstalled, eActive.IsEnabled)
	}
}
