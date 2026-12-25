#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# HOOKS_DISABLE gating, detection and detail output.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	export PNIX_UI=plain
}

teardown() {
	pnix_test_assert_clean_repo
}

make_conf() {
	local path="$1" extra="${2:-}"
	mkdir -p "$(dirname "$path")"
	cat >"$path" <<EOF
NAME=myapp
VERSION="1.0"
DESC="test profile"
DEPS=""
TAGS="pnix"
$extra
EOF
}

make_hooks() {
	local path="$1" extra="${2:-}"
	cat >"$path" <<EOF
post_install() { touch "\$BATS_TEST_TMPDIR/post_install_ran"; }
post_remove() { touch "\$BATS_TEST_TMPDIR/post_remove_ran"; }
$extra
EOF
}

install_profile() {
	make_conf "$WORK/myapp.conf" "${1:-}"
	make_hooks "$WORK/myapp-hooks.sh" "${2:-}"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
}

@test "hook fields: defined hooks run by default" {
	install_profile
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/post_install_ran" ]
}

@test "hook fields: HOOKS_DISABLE skips a hook and warns" {
	install_profile 'HOOKS_DISABLE="post_install"'
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/post_install_ran" ]
	[[ "$output" == *"disabled by HOOKS_DISABLE"* ]]
}

@test "hook fields: names are case-insensitive" {
	install_profile 'HOOKS_DISABLE="POST_INSTALL"'
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/post_install_ran" ]
}

@test "hook fields: parentheses are accepted" {
	install_profile 'HOOKS_DISABLE="post_install()"'
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/post_install_ran" ]
}

@test "hook fields: multiple names work across lines" {
	install_profile $'HOOKS_DISABLE="post_install\npost_remove"'
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/post_install_ran" ]
}

@test "hook fields: unknown names warn and do not block known names" {
	install_profile 'HOOKS_DISABLE="foo post_install"'
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/post_install_ran" ]
	[[ "$output" == *"Unknown hook 'foo'"* ]]
}

@test "hook fields: HOOKS=false wins over an empty list" {
	install_profile $'HOOKS=false\nHOOKS_DISABLE=""'
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/post_install_ran" ]
	[[ "$output" == *"Hooks disabled (HOOKS=false)"* ]]
}

@test "hook fields: --no-hooks wins over the list" {
	make_conf "$WORK/myapp.conf" 'HOOKS_DISABLE="pre_remove"'
	make_hooks "$WORK/myapp-hooks.sh"
	run "$PNIX_ROOT/bin/pnix-install.sh" --no-hooks "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/post_install_ran" ]
	[[ "$output" == *"Hooks disabled (--no-hooks)"* ]]
}

@test "hook fields: a hooks file cannot change gating" {
	make_conf "$WORK/myapp.conf"
	make_hooks "$WORK/myapp-hooks.sh" 'HOOKS_DISABLE="post_install"'
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/post_install_ran" ]
}

@test "hook fields: inline detection covers every hook" {
	local hook
	for hook in pre_install post_install pre_remove post_remove pre_upgrade post_upgrade final_cleanup; do
		printf '%s() { :; }\n' "$hook" >"$WORK/inline.conf"
		run pnix_conf_has_inline_hooks "$WORK/inline.conf"
		[ "$status" -eq 0 ]
	done
}

@test "hook fields: hooks-file detection covers every hook" {
	local hook conf hooks
	mkdir -p "$WORK/prof"
	conf="$WORK/prof/app.conf"
	printf 'NAME=app\n' >"$conf"
	hooks="$WORK/prof/app-hooks.sh"
	for hook in pre_install post_install pre_remove post_remove pre_upgrade post_upgrade final_cleanup; do
		printf '%s() { :; }\n' "$hook" >"$hooks"
		run pnix_conf_has_hooks "$conf"
		[ "$status" -eq 0 ]
	done
}

@test "hook fields: commented functions are not hooks" {
	printf '# post_install() { :; }\n' >"$WORK/inline.conf"
	run pnix_conf_has_inline_hooks "$WORK/inline.conf"
	[ "$status" -eq 1 ]
}

@test "hook fields: list details shows the disable list and states" {
	mkdir -p "$PNIX_ROOT/cached_profiles/void/myapp"
	make_conf "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf" 'HOOKS_DISABLE="post_install"'
	make_hooks "$PNIX_ROOT/cached_profiles/void/myapp/myapp-hooks.sh"
	run "$PNIX_ROOT/bin/pnix-list.sh" --details myapp
	[ "$status" -eq 0 ]
	[[ "$output" == *'HOOKS_DISABLE="post_install"'* ]]
	[[ "$output" == *"HOOKS (2): post_install, post_remove"* ]]
	[[ "$output" == *"post_install()"* ]]
}

@test "hook fields: install still validates a broken hooks file" {
	make_conf "$WORK/myapp.conf"
	printf 'post_install() { echo broken\n' >"$WORK/myapp-hooks.sh"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
	[[ "$output" == *"syntax error"* ]]
}

@test "hook fields: remove honours the disable list" {
	mkdir -p "$PNIX_ROOT/cached_profiles/void/myapp"
	make_conf "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf" 'HOOKS_DISABLE="post_remove"'
	make_hooks "$PNIX_ROOT/cached_profiles/void/myapp/myapp-hooks.sh"
	ln -s "../../cached_profiles/void/myapp" "$PNIX_ROOT/profiles/void/myapp"
	export MOCK_PKG_INSTALLED=1
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/post_remove_ran" ]
	[[ "$output" == *"disabled by HOOKS_DISABLE"* ]]
}

@test "hook fields: template documents HOOKS_DISABLE" {
	grep -qx 'HOOKS=true' "$PNIX_ROOT/templates/void/pnix-profile.conf.template"
	grep -q 'HOOKS_DISABLE' "$PNIX_ROOT/templates/void/pnix-profile.conf.template"
}
