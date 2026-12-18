// SPDX-FileCopyrightText: 2026 Dringaling
// SPDX-License-Identifier: MPL-2.0

package config

import (
	"bufio"
	"fmt"
	"os"
	"strings"
	"unicode"
)

// Config holds parsed priority and language settings for pnix-core.
type Config struct {
	Lang           string
	SourcePriority []string
	StatePriority  []string
}

// LoadOptions specifies config file paths and environment lookup.
type LoadOptions struct {
	DefaultFile  string
	LocalFile    string
	OverrideFile string
	LookupEnv    func(string) (string, bool)
}

// Default returns built-in fallback priority lists matching .pnix.config.
func Default() Config {
	return Config{
		Lang:           "en",
		SourcePriority: []string{"local", "cached", "template", "unused"},
		StatePriority:  []string{"legacy-token", "old-token", "no-meta", "installed", "unregistered", "enabled"},
	}
}

// Load reads .pnix.config, optional .pnix.local.config, optional $PNIX_CONFIG_FILE,
// and environment overrides in increasing precedence order.
func Load(opts LoadOptions) (Config, error) {
	cfg := Default()
	kv := make(map[string]string)

	for _, path := range []string{opts.DefaultFile, opts.LocalFile, opts.OverrideFile} {
		if path == "" {
			continue
		}
		if err := parseKVFile(path, kv); err != nil {
			if os.IsNotExist(err) {
				continue
			}
			return Config{}, fmt.Errorf("read config %s: %w", path, err)
		}
	}

	lookup := opts.LookupEnv
	if lookup == nil {
		lookup = os.LookupEnv
	}
	for _, key := range []string{"PNIX_LANG", "PNIX_SOURCE_PRIORITY", "PNIX_STATE_PRIORITY"} {
		if v, ok := lookup(key); ok && strings.TrimSpace(v) != "" {
			kv[key] = v
		}
	}

	if v := strings.TrimSpace(kv["PNIX_LANG"]); v != "" {
		cfg.Lang = v
	}
	if fields := splitPriorityList(kv["PNIX_SOURCE_PRIORITY"]); len(fields) > 0 {
		cfg.SourcePriority = fields
	}
	if fields := splitPriorityList(kv["PNIX_STATE_PRIORITY"]); len(fields) > 0 {
		cfg.StatePriority = fields
	}
	return cfg, nil
}

func splitPriorityList(raw string) []string {
	return strings.FieldsFunc(raw, func(r rune) bool {
		return r == ',' || unicode.IsSpace(r)
	})
}

func parseKVFile(path string, dst map[string]string) error {
	f, err := os.Open(path)
	if err != nil {
		return err
	}
	defer f.Close()

	sc := bufio.NewScanner(f)
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		eq := strings.IndexByte(line, '=')
		if eq <= 0 {
			continue
		}
		key := strings.TrimSpace(line[:eq])
		val := strings.TrimSpace(line[eq+1:])
		if len(val) >= 2 && ((val[0] == '"' && val[len(val)-1] == '"') || (val[0] == '\'' && val[len(val)-1] == '\'')) {
			val = val[1 : len(val)-1]
		}
		dst[key] = val
	}
	if err := sc.Err(); err != nil {
		return fmt.Errorf("scan %s: %w", path, err)
	}
	return nil
}

// TopSource returns the highest-priority source from sources using index order in SourcePriority.
func (c Config) TopSource(sources []string) string {
	return pickTop(sources, c.SourcePriority, "")
}

// TopState returns the highest-priority state from states using index order in StatePriority.
// Returns "-" when states is empty.
func (c Config) TopState(states []string) string {
	return pickTop(states, c.StatePriority, "-")
}

func pickTop(items, priority []string, emptyVal string) string {
	if len(items) == 0 {
		return emptyVal
	}
	bestIdx := -1
	bestVal := ""
	for _, item := range items {
		item = strings.TrimSpace(item)
		if item == "" {
			continue
		}
		idx := indexOf(priority, item)
		if idx >= 0 && (bestIdx < 0 || idx < bestIdx) {
			bestIdx = idx
			bestVal = item
		}
	}
	if bestVal != "" {
		return bestVal
	}
	for _, item := range items {
		if s := strings.TrimSpace(item); s != "" {
			return s
		}
	}
	return emptyVal
}

func indexOf(list []string, target string) int {
	for i, v := range list {
		if v == target {
			return i
		}
	}
	return -1
}
