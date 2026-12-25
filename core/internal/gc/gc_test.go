// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package gc

import (
	"os"
	"path/filepath"
	"reflect"
	"testing"
)

func writeSnapshot(t *testing.T, stateDir, distro, name, origin, preDepProfiles string) {
	t.Helper()
	dir := filepath.Join(stateDir, distro, "installed", name)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatalf("mkdir %s: %v", dir, err)
	}
	conf := "NAME=\"" + name + "\"\nVERSION=\"1.0_1\"\nDESC=\"test\"\nDEPS=\"\"\n"
	if preDepProfiles != "" {
		conf += "PRE_DEP_PROFILES=\"" + preDepProfiles + "\"\n"
	}
	if err := os.WriteFile(filepath.Join(dir, name+".conf"), []byte(conf), 0o644); err != nil {
		t.Fatalf("write conf: %v", err)
	}
	meta := "PKG_NAME=pnix-deadbeef00-" + name + "\nTOKEN=deadbeef00\n"
	if origin != "" {
		meta += "INSTALL_ORIGIN=" + origin + "\n"
	}
	if err := os.WriteFile(filepath.Join(dir, "meta"), []byte(meta), 0o644); err != nil {
		t.Fatalf("write meta: %v", err)
	}
}

func namesOf(items []UnusedPreDep) []string {
	out := make([]string, 0, len(items))
	for _, it := range items {
		out = append(out, it.Name)
	}
	return out
}

func TestScanOneLevelReferenced(t *testing.T) {
	stateDir := t.TempDir()
	writeSnapshot(t, stateDir, "void", "app", "manual", "helper")
	writeSnapshot(t, stateDir, "void", "helper", "pre_dep", "")

	got, err := Scan(ScanOptions{
		Distro:    "void",
		StateDir:  stateDir,
		Installed: []string{"app", "helper"},
	})
	if err != nil {
		t.Fatalf("Scan error: %v", err)
	}
	if len(got) != 0 {
		t.Fatalf("expected 0 unused pre_dep, got %v", namesOf(got))
	}
}

func TestScanOneLevelUnreferenced(t *testing.T) {
	stateDir := t.TempDir()
	writeSnapshot(t, stateDir, "void", "helper", "pre_dep", "")

	got, err := Scan(ScanOptions{
		Distro:    "void",
		StateDir:  stateDir,
		Installed: []string{"helper"},
	})
	if err != nil {
		t.Fatalf("Scan error: %v", err)
	}
	want := []string{"helper"}
	if !reflect.DeepEqual(namesOf(got), want) {
		t.Fatalf("got %v, want %v", namesOf(got), want)
	}
}

func TestScanTwoLevelChain(t *testing.T) {
	t.Run("referenced", func(t *testing.T) {
		stateDir := t.TempDir()
		writeSnapshot(t, stateDir, "void", "app", "manual", "mid")
		writeSnapshot(t, stateDir, "void", "mid", "pre_dep", "leaf")
		writeSnapshot(t, stateDir, "void", "leaf", "pre_dep", "")

		got, err := Scan(ScanOptions{
			Distro:    "void",
			StateDir:  stateDir,
			Installed: []string{"app", "mid", "leaf"},
		})
		if err != nil {
			t.Fatalf("Scan error: %v", err)
		}
		if len(got) != 0 {
			t.Fatalf("expected 0 unused, got %v", namesOf(got))
		}
	})

	t.Run("unreferenced reverse topo order", func(t *testing.T) {
		stateDir := t.TempDir()
		writeSnapshot(t, stateDir, "void", "mid", "pre_dep", "leaf")
		writeSnapshot(t, stateDir, "void", "leaf", "pre_dep", "")

		got, err := Scan(ScanOptions{
			Distro:    "void",
			StateDir:  stateDir,
			Installed: []string{"leaf", "mid"},
		})
		if err != nil {
			t.Fatalf("Scan error: %v", err)
		}
		// mid depends on leaf -> remove mid first, then leaf.
		want := []string{"mid", "leaf"}
		if !reflect.DeepEqual(namesOf(got), want) {
			t.Fatalf("got %v, want %v", namesOf(got), want)
		}
	})
}

func TestScanSharedPreDep(t *testing.T) {
	t.Run("still referenced by manual", func(t *testing.T) {
		stateDir := t.TempDir()
		writeSnapshot(t, stateDir, "void", "app1", "manual", "shared")
		writeSnapshot(t, stateDir, "void", "orphan", "pre_dep", "shared")
		writeSnapshot(t, stateDir, "void", "shared", "pre_dep", "")

		got, err := Scan(ScanOptions{
			Distro:    "void",
			StateDir:  stateDir,
			Installed: []string{"app1", "orphan", "shared"},
		})
		if err != nil {
			t.Fatalf("Scan error: %v", err)
		}
		want := []string{"orphan"}
		if !reflect.DeepEqual(namesOf(got), want) {
			t.Fatalf("got %v, want %v", namesOf(got), want)
		}
	})

	t.Run("all parents unreferenced", func(t *testing.T) {
		stateDir := t.TempDir()
		writeSnapshot(t, stateDir, "void", "orphan1", "pre_dep", "shared")
		writeSnapshot(t, stateDir, "void", "orphan2", "pre_dep", "shared")
		writeSnapshot(t, stateDir, "void", "shared", "pre_dep", "")

		got, err := Scan(ScanOptions{
			Distro:    "void",
			StateDir:  stateDir,
			Installed: []string{"shared", "orphan2", "orphan1"},
		})
		if err != nil {
			t.Fatalf("Scan error: %v", err)
		}
		names := namesOf(got)
		if len(names) != 3 {
			t.Fatalf("expected 3 unused, got %v", names)
		}
		// shared must come last (after both orphan1 and orphan2).
		if names[2] != "shared" {
			t.Fatalf("expected shared last, got %v", names)
		}
	})
}

func TestScanCycles(t *testing.T) {
	t.Run("unreachable cycle", func(t *testing.T) {
		stateDir := t.TempDir()
		writeSnapshot(t, stateDir, "void", "a", "pre_dep", "b")
		writeSnapshot(t, stateDir, "void", "b", "pre_dep", "a")

		got, err := Scan(ScanOptions{
			Distro:    "void",
			StateDir:  stateDir,
			Installed: []string{"b", "a"},
		})
		if err != nil {
			t.Fatalf("Scan error: %v", err)
		}
		names := namesOf(got)
		if len(names) != 2 {
			t.Fatalf("expected 2 unused in cycle, got %v", names)
		}
	})

	t.Run("cycle reachable from manual", func(t *testing.T) {
		stateDir := t.TempDir()
		writeSnapshot(t, stateDir, "void", "root", "manual", "a")
		writeSnapshot(t, stateDir, "void", "a", "pre_dep", "b")
		writeSnapshot(t, stateDir, "void", "b", "pre_dep", "a")

		got, err := Scan(ScanOptions{
			Distro:    "void",
			StateDir:  stateDir,
			Installed: []string{"root", "a", "b"},
		})
		if err != nil {
			t.Fatalf("Scan error: %v", err)
		}
		if len(got) != 0 {
			t.Fatalf("expected 0 unused, got %v", namesOf(got))
		}
	})
}

func TestScanMissingOriginDefaultsToManual(t *testing.T) {
	stateDir := t.TempDir()
	// Legacy snapshot without INSTALL_ORIGIN line.
	writeSnapshot(t, stateDir, "void", "legacy", "", "child")
	writeSnapshot(t, stateDir, "void", "child", "pre_dep", "")

	got, err := Scan(ScanOptions{
		Distro:    "void",
		StateDir:  stateDir,
		Installed: []string{"legacy", "child"},
	})
	if err != nil {
		t.Fatalf("Scan error: %v", err)
	}
	if len(got) != 0 {
		t.Fatalf("expected legacy (default manual) and its child to be preserved, got %v", namesOf(got))
	}
}

func writeSnapshotExtra(t *testing.T, stateDir, distro, name, origin, preDepProfiles, srcDeps, vupDeps string) {
	t.Helper()
	dir := filepath.Join(stateDir, distro, "installed", name)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatalf("mkdir %s: %v", dir, err)
	}
	conf := "NAME=\"" + name + "\"\nVERSION=\"1.0_1\"\nDESC=\"test\"\nDEPS=\"\"\n"
	if preDepProfiles != "" {
		conf += "PRE_DEP_PROFILES=\"" + preDepProfiles + "\"\n"
	}
	if srcDeps != "" {
		conf += "SRC_DEPS=\"" + srcDeps + "\"\n"
	}
	if vupDeps != "" {
		conf += "VUP_DEPS=\"" + vupDeps + "\"\n"
	}
	if err := os.WriteFile(filepath.Join(dir, name+".conf"), []byte(conf), 0o644); err != nil {
		t.Fatalf("write conf: %v", err)
	}
	meta := "PKG_NAME=pnix-deadbeef00-" + name + "\nTOKEN=deadbeef00\n"
	if origin != "" {
		meta += "INSTALL_ORIGIN=" + origin + "\n"
	}
	if err := os.WriteFile(filepath.Join(dir, "meta"), []byte(meta), 0o644); err != nil {
		t.Fatalf("write meta: %v", err)
	}
}

func TestScanImplicitSrcDeps(t *testing.T) {
	stateDir := t.TempDir()
	writeSnapshotExtra(t, stateDir, "void", "wps-office-src", "manual", "", "wps-office", "")
	writeSnapshot(t, stateDir, "void", "xbps-src-tools", "pre_dep", "")

	got, err := Scan(ScanOptions{Distro: "void", StateDir: stateDir, Installed: []string{"wps-office-src", "xbps-src-tools"}})
	if err != nil {
		t.Fatalf("Scan error: %v", err)
	}
	if len(got) != 0 {
		t.Fatalf("expected 0 unused, got %v", namesOf(got))
	}
}

func TestScanImplicitVupDeps(t *testing.T) {
	stateDir := t.TempDir()
	writeSnapshotExtra(t, stateDir, "void", "obsidian-vup", "manual", "", "", "obsidian")
	writeSnapshot(t, stateDir, "void", "vup-tools", "pre_dep", "")

	got, err := Scan(ScanOptions{Distro: "void", StateDir: stateDir, Installed: []string{"obsidian-vup", "vup-tools"}})
	if err != nil {
		t.Fatalf("Scan error: %v", err)
	}
	if len(got) != 0 {
		t.Fatalf("expected 0 unused, got %v", namesOf(got))
	}
}

func TestScanImplicitDepsSharedAndUnreferenced(t *testing.T) {
	stateDir := t.TempDir()
	writeSnapshot(t, stateDir, "void", "xbps-src-tools", "pre_dep", "")
	writeSnapshot(t, stateDir, "void", "vup-tools", "pre_dep", "")

	got, err := Scan(ScanOptions{Distro: "void", StateDir: stateDir, Installed: []string{"xbps-src-tools", "vup-tools"}})
	if err != nil {
		t.Fatalf("Scan error: %v", err)
	}
	want := []string{"vup-tools", "xbps-src-tools"}
	if !reflect.DeepEqual(namesOf(got), want) {
		t.Fatalf("got %v, want %v", namesOf(got), want)
	}

	writeSnapshotExtra(t, stateDir, "void", "obsidian-vup", "manual", "", "", "obsidian")
	got, err = Scan(ScanOptions{Distro: "void", StateDir: stateDir, Installed: []string{"obsidian-vup", "xbps-src-tools", "vup-tools"}})
	if err != nil {
		t.Fatalf("Scan error: %v", err)
	}
	want = []string{"xbps-src-tools"}
	if !reflect.DeepEqual(namesOf(got), want) {
		t.Fatalf("got %v, want %v", namesOf(got), want)
	}
}

func TestScanImplicitDepsCommentOnly(t *testing.T) {
	stateDir := t.TempDir()
	writeSnapshotExtra(t, stateDir, "void", "app", "manual", "", "# commented-src", "# commented-vup\n   ")
	writeSnapshot(t, stateDir, "void", "xbps-src-tools", "pre_dep", "")
	writeSnapshot(t, stateDir, "void", "vup-tools", "pre_dep", "")

	got, err := Scan(ScanOptions{Distro: "void", StateDir: stateDir, Installed: []string{"app", "xbps-src-tools", "vup-tools"}})
	if err != nil {
		t.Fatalf("Scan error: %v", err)
	}
	want := []string{"vup-tools", "xbps-src-tools"}
	if !reflect.DeepEqual(namesOf(got), want) {
		t.Fatalf("got %v, want %v", namesOf(got), want)
	}
}

func TestScanImplicitDepsNoSelfEdge(t *testing.T) {
	stateDir := t.TempDir()
	writeSnapshotExtra(t, stateDir, "void", "xbps-src-tools", "pre_dep", "", "foo", "")
	writeSnapshotExtra(t, stateDir, "void", "vup-tools", "pre_dep", "", "", "bar")

	got, err := Scan(ScanOptions{Distro: "void", StateDir: stateDir, Installed: []string{"xbps-src-tools", "vup-tools"}})
	if err != nil {
		t.Fatalf("Scan error: %v", err)
	}
	want := []string{"vup-tools", "xbps-src-tools"}
	if !reflect.DeepEqual(namesOf(got), want) {
		t.Fatalf("got %v, want %v", namesOf(got), want)
	}
}

func TestScanImplicitDepsDedupWithExplicit(t *testing.T) {
	stateDir := t.TempDir()
	writeSnapshotExtra(t, stateDir, "void", "app", "manual", "xbps-src-tools", "foo", "")
	writeSnapshot(t, stateDir, "void", "xbps-src-tools", "pre_dep", "")

	got, err := Scan(ScanOptions{Distro: "void", StateDir: stateDir, Installed: []string{"app", "xbps-src-tools"}})
	if err != nil {
		t.Fatalf("Scan error: %v", err)
	}
	if len(got) != 0 {
		t.Fatalf("expected 0 unused, got %v", namesOf(got))
	}
}
