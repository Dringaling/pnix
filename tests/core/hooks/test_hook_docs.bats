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

@test "hook docs: both developer guides and hooks sub-references exist" {
	[ -f "$REAL_ROOT/docs/hooks-guide.en.md" ]
	[ -f "$REAL_ROOT/docs/hooks-guide.vi.md" ]
	local doc
	for doc in lifecycle-and-errors api-ui-prompts api-ui-output i18n-and-lang; do
		[ -f "$REAL_ROOT/docs/hooks/${doc}.en.md" ]
		[ -f "$REAL_ROOT/docs/hooks/${doc}.vi.md" ]
	done
}

@test "hook docs: guides list all 8 lifecycle hooks including prune" {
	local hook
	for hook in pre_install post_install pre_remove post_remove pre_upgrade prune post_upgrade final_cleanup; do
		grep -q "$hook" "$REAL_ROOT/docs/hooks-guide.en.md"
		grep -q "$hook" "$REAL_ROOT/docs/hooks-guide.vi.md"
		grep -q "$hook" "$REAL_ROOT/docs/hooks/lifecycle-and-errors.en.md"
		grep -q "$hook" "$REAL_ROOT/docs/hooks/lifecycle-and-errors.vi.md"
	done
}

@test "hook docs: 100% of public pnix_hook_* APIs, PNIX_HOOK_LANG, and error rules are documented in EN and VI" {
	local fn
	for fn in \
		pnix_hook_banner pnix_hook_ok pnix_hook_err \
		pnix_hook_confirm pnix_hook_ask pnix_hook_menu pnix_hook_pick \
		pnix_hook_spin pnix_hook_info pnix_hook_warn pnix_hook_error \
		pnix_hook_interactive pnix_hook_assume_yes pnix_hook_assume_no \
		pnix_hook_lang pnix_hook_catalog_load pnix_hook_msg; do
		grep -rq "$fn" "$REAL_ROOT/docs/hooks-guide.en.md" "$REAL_ROOT/docs/hooks/"*.en.md
		grep -rq "$fn" "$REAL_ROOT/docs/hooks-guide.vi.md" "$REAL_ROOT/docs/hooks/"*.vi.md
	done
	grep -rq 'PNIX_HOOK_LANG' "$REAL_ROOT/docs/hooks/i18n-and-lang.en.md"
	grep -rq 'PNIX_HOOK_LANG' "$REAL_ROOT/docs/hooks/i18n-and-lang.vi.md"
	grep -rq 'PNIX_HOOK_RESULT' "$REAL_ROOT/docs/hooks/lifecycle-and-errors.en.md"
	grep -rq 'PNIX_HOOK_RESULT' "$REAL_ROOT/docs/hooks/lifecycle-and-errors.vi.md"
	grep -rq 'sudo' "$REAL_ROOT/docs/hooks/api-ui-output.en.md"
	grep -rq 'sudo' "$REAL_ROOT/docs/hooks/api-ui-output.vi.md"
}

@test "hook docs: all relative links from hooks-guide.{en,vi}.md resolve to existing files" {
	local guide link
	for guide in "$REAL_ROOT/docs/hooks-guide.en.md" "$REAL_ROOT/docs/hooks-guide.vi.md"; do
		while IFS= read -r link; do
			[ -n "$link" ] || continue
			[ -f "$REAL_ROOT/docs/$link" ]
		done < <(grep -oE 'hooks/[a-z0-9.-]+\.md' "$guide" | sort -u)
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
