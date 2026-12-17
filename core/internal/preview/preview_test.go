// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package preview

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"pnix-core/internal/entry"
	"pnix-core/internal/i18n"
)

func TestLoadDetailsAndRenderEntry(t *testing.T) {
	dir := t.TempDir()
	confPath := filepath.Join(dir, "demo.conf")
	hooksPath := filepath.Join(dir, "demo-hooks.sh")

	confContent := `NAME="demo"
VERSION="1.0"
DESC="Demo profile"
DEPS="git curl jq"
VUP_DEPS="extra-pkg"
`
	hooksContent := `# comment
# post_install() {
#   echo "commented out"
# }

pre_install() {
  # only comment
}

post_install() {
  echo "running post_install"
}

post_remove() {
  rm -f /tmp/demo
}
`
	if err := os.WriteFile(confPath, []byte(confContent), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(hooksPath, []byte(hooksContent), 0o644); err != nil {
		t.Fatal(err)
	}

	e := entry.Entry{
		ID:        "profile:demo",
		Scope:     "profile",
		Name:      "demo",
		Sources:   []string{"local", "cached"},
		Source:    "local",
		States:    []string{"installed", "enabled"},
		State:     "installed",
		Desc:      "Demo profile",
		ConfPath:  confPath,
		HooksPath: hooksPath,
	}
	// Before LoadDetails (query phase), Group 4 must remain empty.
	if len(e.Hooks) != 0 || e.ConfDetails != "" || e.HooksDetails != "" {
		t.Fatal("Group 4 fields must be empty before LoadDetails")
	}

	if err := LoadDetails(&e); err != nil {
		t.Fatalf("LoadDetails() error = %v", err)
	}
	if len(e.Hooks) != 2 || e.Hooks[0] != "post_install" || e.Hooks[1] != "post_remove" {
		t.Errorf("Hooks = %v, want [post_install post_remove]", e.Hooks)
	}
	if len(e.Deps) != 3 {
		t.Errorf("Deps = %v, want 3 items", e.Deps)
	}

	langRoot := t.TempDir()
	enDir := filepath.Join(langRoot, "en", "log")
	if err := os.MkdirAll(enDir, 0o755); err != nil {
		t.Fatal(err)
	}
	logContent := `msg.core_field_name|NAME
msg.core_field_sources|SOURCES
msg.core_field_states|STATES
msg.core_field_deps|DEPS
msg.core_field_hooks|HOOKS
msg.core_field_warning|WARNING
msg.core_field_vup_deps|VUP DEPS
msg.core_field_conf_details|CONF DETAILS
msg.core_field_hooks_details|HOOKS DETAILS
`
	if err := os.WriteFile(filepath.Join(enDir, "core.log"), []byte(logContent), 0o644); err != nil {
		t.Fatal(err)
	}
	reqKeys := []string{
		"msg.core_field_name",
		"msg.core_field_sources",
		"msg.core_field_states",
		"msg.core_field_deps",
		"msg.core_field_hooks",
		"msg.core_field_warning",
		"msg.core_field_vup_deps",
		"msg.core_field_conf_details",
		"msg.core_field_hooks_details",
	}
	cat, err := i18n.Load(langRoot, "en", reqKeys)
	if err != nil {
		t.Fatalf("i18n.Load() error = %v", err)
	}

	var buf bytes.Buffer
	fields := []string{"name", "sources", "states", "deps", "hooks", "warning", "vup_deps", "conf_details", "hooks_details"}
	if err := RenderEntry(&buf, e, fields, cat); err != nil {
		t.Fatalf("RenderEntry() error = %v", err)
	}
	out := buf.String()
	for _, want := range []string{
		"SOURCES (2): local, cached",
		"STATES (2): installed, enabled",
		"DEPS (3): git, curl, jq",
		"HOOKS (2): post_install, post_remove",
		"CONF DETAILS:\nNAME=\"demo\"",
		"HOOKS DETAILS:\n# comment",
	} {
		if !strings.Contains(out, want) {
			t.Errorf("output missing %q:\n%s", want, out)
		}
	}
	if strings.Contains(out, "WARNING") {
		t.Errorf("empty warning field should be hidden:\n%s", out)
	}
}

func TestRenderEntryDescOverlayOrderAndI18n(t *testing.T) {
	pnixRoot, err := filepath.Abs(filepath.Join("..", "..", ".."))
	if err != nil {
		t.Fatal(err)
	}
	langRoot := filepath.Join(pnixRoot, "lang")
	fields := []string{"name", "desc_overlay", "desc"}
	reqKeys := []string{
		"msg.core_field_name",
		"msg.core_field_desc_overlay",
		"msg.core_field_desc",
	}

	eWithOverlay := entry.Entry{
		Name:        "libreoffice",
		Desc:        "Productivity suite compatible with Microsoft Office",
		DescOverlay: "Bộ văn phòng đầy đủ, tương thích Word/Excel",
	}

	// Vietnamese preview: desc_overlay rendered before desc.
	viCat, err := i18n.Load(langRoot, "vi", reqKeys)
	if err != nil {
		t.Fatalf("i18n.Load(vi) error = %v", err)
	}
	var viBuf bytes.Buffer
	if err := RenderEntry(&viBuf, eWithOverlay, fields, viCat); err != nil {
		t.Fatalf("RenderEntry(vi) error = %v", err)
	}
	viOut := viBuf.String()
	idxOv := strings.Index(viOut, eWithOverlay.DescOverlay)
	idxDesc := strings.Index(viOut, eWithOverlay.Desc)
	if idxOv < 0 || idxDesc < 0 || idxOv >= idxDesc {
		t.Errorf("expected desc_overlay before desc in VI preview:\n%s", viOut)
	}

	// English preview with empty desc_overlay: hidden automatically.
	enCat, err := i18n.Load(langRoot, "en", reqKeys)
	if err != nil {
		t.Fatalf("i18n.Load(en) error = %v", err)
	}
	eNoOverlay := entry.Entry{
		Name: "libreoffice",
		Desc: "Productivity suite compatible with Microsoft Office",
	}
	var enBuf bytes.Buffer
	if err := RenderEntry(&enBuf, eNoOverlay, fields, enCat); err != nil {
		t.Fatalf("RenderEntry(en) error = %v", err)
	}
	enOut := enBuf.String()
	enOvLabel, _ := enCat.Get("msg.core_field_desc_overlay")
	if strings.Contains(enOut, enOvLabel) {
		t.Errorf("empty desc_overlay should be hidden in EN preview:\n%s", enOut)
	}
	if !strings.Contains(enOut, eNoOverlay.Desc) {
		t.Errorf("desc missing from EN preview:\n%s", enOut)
	}
}
