// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package i18n

import (
	"bufio"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// Catalog holds localized key|value strings loaded from lang/<lang>/log/*.log.
type Catalog struct {
	lang   string
	enDir  string
	values map[string]string
}

// Load reads lang/en/log/*.log (required) and overlays lang/<lang>/log/*.log (optional).
// Fails fast if lang/en/log is missing or any required key is missing in English.
func Load(langRoot, lang string, requiredKeys []string) (*Catalog, error) {
	enDir := filepath.Join(langRoot, "en", "log")
	values := make(map[string]string)

	enFiles, err := filepath.Glob(filepath.Join(enDir, "*.log"))
	if err != nil {
		return nil, fmt.Errorf("glob english i18n %s: %w", enDir, err)
	}
	if len(enFiles) == 0 {
		return nil, fmt.Errorf("missing english i18n catalog in %s", enDir)
	}
	for _, f := range enFiles {
		if err := parseLogFile(f, values); err != nil {
			return nil, err
		}
	}

	if lang != "" && lang != "en" {
		langDir := filepath.Join(langRoot, lang, "log")
		if langFiles, globErr := filepath.Glob(filepath.Join(langDir, "*.log")); globErr == nil {
			for _, f := range langFiles {
				if err := parseLogFile(f, values); err != nil {
					return nil, err
				}
			}
		}
	}

	for _, key := range requiredKeys {
		if _, ok := values[key]; !ok {
			return nil, fmt.Errorf("missing required i18n key %q in %s", key, enDir)
		}
	}

	return &Catalog{
		lang:   lang,
		enDir:  enDir,
		values: values,
	}, nil
}

// Get returns the localized value for key or an error if missing.
func (c *Catalog) Get(key string) (string, error) {
	if c == nil {
		return "", fmt.Errorf("i18n catalog not loaded for key %q", key)
	}
	v, ok := c.values[key]
	if !ok {
		return "", fmt.Errorf("missing i18n key %q in %s", key, c.enDir)
	}
	return v, nil
}

// FieldKey maps a views.tsv field name to its i18n message key.
func FieldKey(field string) string {
	norm := strings.ReplaceAll(strings.ToLower(strings.TrimSpace(field)), "-", "_")
	return "msg.core_field_" + norm
}

func parseLogFile(path string, dst map[string]string) error {
	f, err := os.Open(path)
	if err != nil {
		return fmt.Errorf("open i18n file %s: %w", path, err)
	}
	defer f.Close()

	sc := bufio.NewScanner(f)
	for sc.Scan() {
		line := strings.TrimRight(sc.Text(), "\r")
		trimmed := strings.TrimSpace(line)
		if trimmed == "" || strings.HasPrefix(trimmed, "#") {
			continue
		}
		sep := strings.IndexByte(line, '|')
		if sep <= 0 {
			continue
		}
		key := strings.TrimSpace(line[:sep])
		val := line[sep+1:]
		if key != "" {
			dst[key] = val
		}
	}
	if err := sc.Err(); err != nil {
		return fmt.Errorf("read i18n file %s: %w", path, err)
	}
	return nil
}
