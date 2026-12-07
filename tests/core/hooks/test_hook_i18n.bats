#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Per-profile hook catalogues and language fallback.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/hook.sh
	source "$PNIX_ROOT/utils/hook.sh"
	export PNIX_UI=plain
	export PROFILE_DIR="$PNIX_ROOT/cached_profiles/void/myapp"
	export PNIX_CONF_FILE="$PROFILE_DIR/myapp.conf"
	mkdir -p "$PROFILE_DIR"
	printf 'NAME=myapp\nVERSION="1.0"\nDESC="test"\nDEPS=""\nTAGS="pnix"\n' >"$PNIX_CONF_FILE"
	printf 'post_install() { :; }\n' >"$PROFILE_DIR/myapp-hooks.sh"
}

teardown() {
	pnix_test_assert_clean_repo
}

catalog() {
	printf '%s\n' "$2" >"$PROFILE_DIR/myapp-hooks.$1.log"
}

@test "hook i18n: default is used without a catalogue" {
	[ "$(pnix_hook_msg hook.test 'Hello')" = "Hello" ]
	[ "$(pnix_hook_msg hook.test 'Saved %s' /tmp/x)" = "Saved /tmp/x" ]
}

@test "hook i18n: Vietnamese catalogue is selected" {
	catalog vi 'hook.test|Xin chào %s'
	PNIX_HOOK_LANG=vi
	[ "$(pnix_hook_msg hook.test 'Hello %s' world)" = "Xin chào world" ]
}

@test "hook i18n: a missing Vietnamese key falls back to English" {
	catalog en 'hook.test|Hello'
	catalog vi 'hook.other|Khác'
	PNIX_HOOK_LANG=vi
	[ "$(pnix_hook_msg hook.test 'Default')" = "Hello" ]
}

@test "hook i18n: a missing key falls back to the default" {
	PNIX_HOOK_LANG=vi
	[ "$(pnix_hook_msg hook.missing 'Default')" = "Default" ]
}

@test "hook i18n: PNIX_HOOK_LANG falls back to PNIX_LANG" {
	catalog vi 'hook.test|Xin chào'
	unset PNIX_HOOK_LANG
	PNIX_LANG=vi
	[ "$(pnix_hook_msg hook.test 'Hello')" = "Xin chào" ]
}

@test "hook i18n: the core catalogue is not used" {
	PNIX_HOOK_LANG=vi
	[ "$(pnix_hook_msg msg.skipped_profile 'Default')" = "Default" ]
}

@test "hook i18n: malformed lines and comments are ignored" {
	catalog vi $'# comment\nhook.test|Xin chào\nbad line\nhook.bad key|x\n'
	PNIX_HOOK_LANG=vi
	[ "$(pnix_hook_msg hook.test 'Hello')" = "Xin chào" ]
	[ "$(pnix_hook_msg hook.bad 'Default')" = "Default" ]
}

@test "hook i18n: text may contain a pipe" {
	catalog vi 'hook.test|a|b'
	PNIX_HOOK_LANG=vi
	[ "$(pnix_hook_msg hook.test 'Default')" = "a|b" ]
}

@test "hook i18n: the last duplicate key wins" {
	catalog vi $'hook.test|first\nhook.test|second'
	PNIX_HOOK_LANG=vi
	[ "$(pnix_hook_msg hook.test 'Default')" = "second" ]
}

@test "hook i18n: another profile catalogue is not loaded" {
	catalog vi 'hook.test|Xin chào'
	PNIX_HOOK_LANG=vi
	[ "$(pnix_hook_msg hook.test 'Hello')" = "Xin chào" ]
	local other="$PNIX_ROOT/cached_profiles/void/other"
	mkdir -p "$other"
	printf 'NAME=other\n' >"$other/other.conf"
	pnix_hook_catalog_load "$other/other.conf"
	[ "$(pnix_hook_msg hook.test 'Hello')" = "Hello" ]
}

@test "hook i18n: a hook reads the profile catalogue" {
	catalog vi 'hook.hello|Xin chào %s'
	cat >"$PROFILE_DIR/myapp-hooks.sh" <<'HOOK'
post_install() { pnix_hook_msg hook.hello 'Hello %s' "$NAME" >"$BATS_TEST_TMPDIR/out"; }
HOOK
	PNIX_HOOK_LANG=vi
	NAME=myapp
	pnix_load_conf_hooks "$PNIX_CONF_FILE"
	pnix_hook_run post_install install fresh
	[ "$(cat "$BATS_TEST_TMPDIR/out")" = "Xin chào myapp" ]
}

@test "hook i18n: EN and VI placeholders stay in sync" {
	catalog en 'hook.test|Hello %s'
	catalog vi 'hook.test|Xin chào %s'
	local en vi
	en="$(sed -n 's/^hook\.test|//p' "$PROFILE_DIR/myapp-hooks.en.log")"
	vi="$(sed -n 's/^hook\.test|//p' "$PROFILE_DIR/myapp-hooks.vi.log")"
	[ "$(grep -o '%s' <<<"$en" | wc -l)" -eq "$(grep -o '%s' <<<"$vi" | wc -l)" ]
}
