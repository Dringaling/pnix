#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Keep the hook guides, templates and user guides in sync.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "hook docs: both developer guides exist" {
	[ -f "$REAL_ROOT/docs/hooks-guide.en.md" ]
	[ -f "$REAL_ROOT/docs/hooks-guide.vi.md" ]
}

@test "hook docs: guides list every lifecycle hook" {
	local hook
	for hook in pre_install post_install pre_remove post_remove pre_upgrade post_upgrade final_cleanup; do
		grep -q "$hook" "$REAL_ROOT/docs/hooks-guide.en.md"
		grep -q "$hook" "$REAL_ROOT/docs/hooks-guide.vi.md"
	done
}

@test "hook docs: guides document the switches and API" {
	grep -q 'HOOKS_DISABLE' "$REAL_ROOT/docs/hooks-guide.en.md"
	grep -q 'HOOKS_DISABLE' "$REAL_ROOT/docs/hooks-guide.vi.md"
	grep -q 'pnix_hook_confirm' "$REAL_ROOT/docs/hooks-guide.en.md"
	grep -q 'CONFIG_PATHS' "$REAL_ROOT/docs/hooks-guide.en.md"
	grep -q 'CONFIG_PATHS' "$REAL_ROOT/docs/hooks-guide.vi.md"
	grep -q 'final_cleanup' "$REAL_ROOT/docs/hooks-guide.en.md"
}

@test "hook docs: the conf template documents metadata fields" {
	local tpl="$PNIX_ROOT/templates/void/pnix-profile.conf.template"
	grep -q 'HOOKS_DISABLE' "$tpl"
	grep -q 'CONFIG_PATHS' "$tpl"
	grep -q 'NOTES' "$tpl"
	grep -q 'REMOVE_CONFIG_PROMPT' "$tpl"
}

@test "hook docs: the hooks template lists every hook" {
	local tpl="$PNIX_ROOT/templates/void/pnix-profile-hooks.sh.template"
	local hook
	for hook in pre_install post_install pre_remove post_remove pre_upgrade post_upgrade final_cleanup; do
		grep -q "$hook" "$tpl"
	done
}

@test "hook docs: the user guides mention the new switches" {
	grep -q 'HOOKS_DISABLE' "$REAL_ROOT/docs/user-guide.en.md"
	grep -q 'HOOKS_DISABLE' "$REAL_ROOT/docs/user-guide.vi.md"
	grep -q 'hooks-guide.en.md' "$REAL_ROOT/docs/user-guide.en.md"
	grep -q 'hooks-guide.vi.md' "$REAL_ROOT/docs/user-guide.vi.md"
}
