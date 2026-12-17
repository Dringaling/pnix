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
		Source:    "local",
		State:     "-",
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
msg.core_field_deps|DEPS
msg.core_field_hooks|HOOKS
msg.core_field_warning|WARNING
msg.core_field_vup_deps|VUP DEPS
`
	if err := os.WriteFile(filepath.Join(enDir, "core.log"), []byte(logContent), 0o644); err != nil {
		t.Fatal(err)
	}
	cat, err := i18n.Load(langRoot, "en", []string{"msg.core_field_name", "msg.core_field_deps", "msg.core_field_hooks", "msg.core_field_warning", "msg.core_field_vup_deps"})
	if err != nil {
		t.Fatalf("i18n.Load() error = %v", err)
	}

	var buf bytes.Buffer
	fields := []string{"name", "deps", "hooks", "warning", "vup_deps"}
	if err := RenderEntry(&buf, e, fields, cat); err != nil {
		t.Fatalf("RenderEntry() error = %v", err)
	}
	out := buf.String()
	if !strings.Contains(out, "DEPS (3):") {
		t.Errorf("output missing DEPS (3):\n%s", out)
	}
	if !strings.Contains(out, "HOOKS (2):") {
		t.Errorf("output missing HOOKS (2):\n%s", out)
	}
	if strings.Contains(out, "WARNING") {
		t.Errorf("empty warning field should be hidden:\n%s", out)
	}
}
