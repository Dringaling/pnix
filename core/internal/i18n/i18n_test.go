// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package i18n

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestI18nLoadAndFallbackToEnglish(t *testing.T) {
	langRoot := t.TempDir()
	enDir := filepath.Join(langRoot, "en", "log")
	viDir := filepath.Join(langRoot, "vi", "log")
	if err := os.MkdirAll(enDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(viDir, 0o755); err != nil {
		t.Fatal(err)
	}

	if err := os.WriteFile(filepath.Join(enDir, "core.log"), []byte("msg.col_state|STATE\nmsg.col_name|NAME\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(viDir, "core.log"), []byte("msg.col_state|TRẠNG THÁI\n"), 0o644); err != nil {
		t.Fatal(err)
	}

	cat, err := Load(langRoot, "vi", []string{"msg.col_state", "msg.col_name"})
	if err != nil {
		t.Fatalf("Load() error = %v", err)
	}
	if got, err := cat.Get("msg.col_state"); err != nil || got != "TRẠNG THÁI" {
		t.Errorf("Get(msg.col_state) = %q, %v; want TRẠNG THÁI", got, err)
	}
	if got, err := cat.Get("msg.col_name"); err != nil || got != "NAME" {
		t.Errorf("Get(msg.col_name) fallback = %q, %v; want NAME", got, err)
	}
}

func TestI18nFailFastMissingEnglish(t *testing.T) {
	langRoot := t.TempDir()
	if _, err := Load(langRoot, "vi", []string{"msg.col_state"}); err == nil {
		t.Fatal("expected error when lang/en/log is missing, got nil")
	}

	enDir := filepath.Join(langRoot, "en", "log")
	if err := os.MkdirAll(enDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(enDir, "core.log"), []byte("msg.col_state|STATE\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	_, err := Load(langRoot, "en", []string{"msg.col_state", "msg.missing_key"})
	if err == nil {
		t.Fatal("expected error for missing required key in en, got nil")
	}
	if !strings.Contains(err.Error(), "msg.missing_key") {
		t.Errorf("error %q should mention missing key", err.Error())
	}
}
