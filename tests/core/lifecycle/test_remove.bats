#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0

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

make_conf() {
	local path="$1" name="${2:-myapp}"
	cat >"$path" <<EOF
NAME="$name"
VERSION="1.0"
DESC="test profile"
DEPS=""
TAGS="pnix"
EOF
}

@test "remove: -h prints help and exits 0" {
	run "$PNIX_ROOT/bin/pnix-remove.sh" -h
	[ "$status" -eq 0 ]
}

@test "remove: no args prints usage and errors" {
	run "$PNIX_ROOT/bin/pnix-remove.sh"
	[ "$status" -ne 0 ]
}

@test "remove: locates absolute path" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
}

@test "remove: locates by name in profiles" {
	make_conf "$PNIX_ROOT/profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp
	[ "$status" -eq 0 ]
}

@test "remove: nonexistent name errors" {
	run "$PNIX_ROOT/bin/pnix-remove.sh" nonexistent
	[ "$status" -eq 1 ]
}

@test "remove: symlink in profiles removed" {
	make_conf "$WORK/myapp.conf"
	ln -s "$WORK/myapp.conf" "$PNIX_ROOT/profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp
	[ ! -e "$PNIX_ROOT/profiles/void/myapp.conf" ]
}

@test "remove: -u moves real file from cached_profiles to unused" {
	make_conf "$PNIX_ROOT/cached_profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" -u myapp
	[ -f "$PNIX_ROOT/unused/void/myapp.conf" ]
}

@test "remove: -u moves real file from cwd to unused" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" -u "$WORK/myapp.conf"
	[ -f "$PNIX_ROOT/unused/void/myapp.conf" ]
}

@test "remove: -u moves real file from cached_profiles and removes symlink" {
	make_conf "$PNIX_ROOT/cached_profiles/void/myapp.conf"
	ln -s "$PNIX_ROOT/cached_profiles/void/myapp.conf" "$PNIX_ROOT/profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" -u myapp
	[ -f "$PNIX_ROOT/unused/void/myapp.conf" ]
	[ ! -e "$PNIX_ROOT/profiles/void/myapp.conf" ]
}

@test "remove: -u deletes symlink in cached_profiles" {
	make_conf "$WORK/myapp.conf"
	ln -s "$WORK/myapp.conf" "$PNIX_ROOT/cached_profiles/void/myapp.conf"
	ln -s "$WORK/myapp.conf" "$PNIX_ROOT/profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" -u myapp
	[ ! -e "$PNIX_ROOT/cached_profiles/void/myapp.conf" ]
}

@test "remove: -u adds timestamp suffix on collision" {
	make_conf "$PNIX_ROOT/cached_profiles/void/myapp.conf"
	make_conf "$PNIX_ROOT/unused/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" -u myapp
	local count
	count=$(find "$PNIX_ROOT/unused/void" -name 'myapp*.conf' | wc -l)
	[ "$count" -ge 2 ]
}

@test "remove: --gc triggers pnix-gc automatically" {
	make_conf "$PNIX_ROOT/profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" --gc myapp
	[ -f "$BATS_TEST_TMPDIR/gc-called" ]
}

@test "remove: menu choice 1 triggers pnix-gc" {
	make_conf "$PNIX_ROOT/profiles/void/myapp.conf"
	run bash -c "unset PNIX_NO_PROMPT; echo 1 | '$PNIX_ROOT/bin/pnix-remove.sh' myapp"
	[ -f "$BATS_TEST_TMPDIR/gc-called" ]
}

@test "remove: prompt n skips pnix-gc" {
	make_conf "$PNIX_ROOT/profiles/void/myapp.conf"
	run bash -c "unset PNIX_NO_PROMPT; echo n | '$PNIX_ROOT/bin/pnix-remove.sh' myapp"
	[ ! -f "$BATS_TEST_TMPDIR/gc-called" ]
}

@test "remove: backend failure skips pnix-gc" {
	make_conf "$PNIX_ROOT/profiles/void/myapp.conf"
	export MOCK_BACKEND_FAIL=1
	run "$PNIX_ROOT/bin/pnix-remove.sh" --gc myapp
	[ ! -f "$BATS_TEST_TMPDIR/gc-called" ]
}

@test "remove backend: missing NAME errors" {
	cat >"$WORK/myapp.conf" <<EOF
VERSION=1.0
DESC=test
DEPS=""
EOF
	run "$PNIX_ROOT/bin/pnix-remove.sh" "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
}

@test "remove backend: installed package removed" {
	make_conf "$WORK/myapp.conf"
	export MOCK_PKG_INSTALLED=1
	run "$PNIX_ROOT/bin/pnix-remove.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	grep -q 'xbps-remove -y pnix-deadbeef00-myapp' "$BATS_TEST_TMPDIR/backend-args"
}

@test "remove backend: only queries the token-prefixed name" {
	make_conf "$WORK/myapp.conf"
	export MOCK_PKG_INSTALLED=0
	run "$PNIX_ROOT/bin/pnix-remove.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	! grep -q 'xbps-remove' "$BATS_TEST_TMPDIR/backend-args"
}

@test "remove backend: uninstalled package skipped" {
	make_conf "$WORK/myapp.conf"
	export MOCK_PKG_INSTALLED=0
	run "$PNIX_ROOT/bin/pnix-remove.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
}

@test "remove backend: post_remove hook executed" {
	cat >"$WORK/myapp.conf" <<EOF
NAME=myapp
VERSION=1.0
DESC=test
DEPS=""
TAGS="pnix"
post_remove() { touch "$BATS_TEST_TMPDIR/post_remove_ran"; }
EOF
	run "$PNIX_ROOT/bin/pnix-remove.sh" "$WORK/myapp.conf"
	[ -f "$BATS_TEST_TMPDIR/post_remove_ran" ]
}

@test "remove backend: no post_remove is fine" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
}

@test "remove backend: pre-requisite helpers removed in reverse order" {
	make_conf "$WORK/myapp.conf"
	export MOCK_PKG_INSTALLED=1
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-myapp-1.0_1 pnix-deadbeef00-myapp-r1-1.0_1 pnix-deadbeef00-myapp-r2-1.0_1"
	run "$PNIX_ROOT/bin/pnix-remove.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	local args="$BATS_TEST_TMPDIR/backend-args" main r1 r2
	main=$(grep -n 'xbps-remove -y pnix-deadbeef00-myapp$' "$args" | cut -d: -f1)
	r2=$(grep -n 'xbps-remove -y pnix-deadbeef00-myapp-r2$' "$args" | cut -d: -f1)
	r1=$(grep -n 'xbps-remove -y pnix-deadbeef00-myapp-r1$' "$args" | cut -d: -f1)
	[ -n "$main" ] && [ -n "$r2" ] && [ -n "$r1" ]
	[ "$main" -lt "$r2" ]
	[ "$r2" -lt "$r1" ]
}

@test "remove backend: orphaned helpers are still removed" {
	make_conf "$WORK/myapp.conf"
	export MOCK_PKG_INSTALLED=0
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-myapp-r1-1.0_1"
	run "$PNIX_ROOT/bin/pnix-remove.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	grep -q 'xbps-remove -y pnix-deadbeef00-myapp-r1' "$BATS_TEST_TMPDIR/backend-args"
}

@test "remove: real file in profiles is parked in a cached profile directory" {
	make_conf "$PNIX_ROOT/profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp
	[ "$status" -eq 0 ]
	[ ! -e "$PNIX_ROOT/profiles/void/myapp.conf" ]
	[ -f "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf" ]
	[ -z "$(ls -A "$PNIX_ROOT/unused/void")" ]
}

@test "remove: -u archives a real entry from profiles as a directory" {
	make_conf "$PNIX_ROOT/profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" -u myapp
	[ "$status" -eq 0 ]
	[ ! -e "$PNIX_ROOT/profiles/void/myapp.conf" ]
	[ ! -e "$PNIX_ROOT/cached_profiles/void/myapp" ]
	[ -f "$PNIX_ROOT/unused/void/myapp/myapp.conf" ]
}

@test "remove: cached collision archives the incoming profiles entry" {
	make_conf "$PNIX_ROOT/profiles/void/myapp.conf" profilesrc
	mkdir -p "$PNIX_ROOT/cached_profiles/void/myapp"
	make_conf "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf" cachedsrc
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp
	[ "$status" -eq 0 ]
	[ ! -e "$PNIX_ROOT/profiles/void/myapp.conf" ]
	grep -q '^NAME="cachedsrc"' "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf"
	[ -n "$(ls -A "$PNIX_ROOT/unused/void")" ]
}

write_state() {
	cat >"$PNIX_ROOT/.pnix.state" <<STATE
PNIX_TOKEN=deadbeef00
BUILD pnix-deadbeef00-myapp aaa 1.0
BUILD pnix-deadbeef00-myapp-r1 bbb 1.0
BUILD pnix-deadbeef00-other ccc 1.0
STATE
}

@test "remove backend: drops the build records of the profile and its helpers" {
	make_conf "$WORK/myapp.conf"
	write_state
	export MOCK_PKG_INSTALLED=1
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-myapp-1.0_1 pnix-deadbeef00-myapp-r1-1.0_1"
	run "$PNIX_ROOT/bin/pnix-remove.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	! grep -q 'BUILD pnix-deadbeef00-myapp ' "$PNIX_ROOT/.pnix.state"
	! grep -q 'BUILD pnix-deadbeef00-myapp-r1 ' "$PNIX_ROOT/.pnix.state"
	grep -q 'BUILD pnix-deadbeef00-other ' "$PNIX_ROOT/.pnix.state"
	grep -q '^PNIX_TOKEN=deadbeef00$' "$PNIX_ROOT/.pnix.state"
}

@test "remove backend: keeps the build record when the backend fails" {
	make_conf "$WORK/myapp.conf"
	write_state
	export MOCK_BACKEND_FAIL=1
	run "$PNIX_ROOT/bin/pnix-remove.sh" "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
	grep -q 'BUILD pnix-deadbeef00-myapp ' "$PNIX_ROOT/.pnix.state"
}

@test "remove backend: works when no state file exists" {
	make_conf "$WORK/myapp.conf"
	export MOCK_PKG_INSTALLED=1
	run "$PNIX_ROOT/bin/pnix-remove.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ ! -e "$PNIX_ROOT/.pnix.state" ]
}

@test "remove backend: hooks file post_remove is executed" {
	mkdir -p "$PNIX_ROOT/cached_profiles/void/myapp"
	make_conf "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf"
	cat >"$PNIX_ROOT/cached_profiles/void/myapp/myapp-hooks.sh" <<EOF
post_remove() { touch "$BATS_TEST_TMPDIR/hooks_remove_ran"; }
EOF
	ln -s "../../cached_profiles/void/myapp" "$PNIX_ROOT/profiles/void/myapp"
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/hooks_remove_ran" ]
	[ ! -L "$PNIX_ROOT/profiles/void/myapp" ]
	[ -d "$PNIX_ROOT/cached_profiles/void/myapp" ]
}

@test "remove backend: rejects recursive removal flags" {
	make_conf "$WORK/myapp.conf"
	export MOCK_PKG_INSTALLED=1
	for flag in -R --recursive -Rs; do
		run "$PNIX_ROOT/bin/pnix-remove.sh" "$WORK/myapp.conf" -- "$flag"
		[ "$status" -ne 0 ]
		[[ "$output" == *"Refusing recursive/dependency removal"* ]]
	done
	[ ! -e "$BATS_TEST_TMPDIR/backend-args" ] || ! grep -q 'xbps-remove' "$BATS_TEST_TMPDIR/backend-args"
}

@test "remove backend: normal removal never passes recursive flags" {
	make_conf "$WORK/myapp.conf"
	export MOCK_PKG_INSTALLED=1
	run "$PNIX_ROOT/bin/pnix-remove.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	grep -q 'xbps-remove -y pnix-deadbeef00-myapp' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q -- '-R' "$BATS_TEST_TMPDIR/backend-args"
}

@test "remove: HOOKS=false skips post_remove and warns" {
	make_conf "$WORK/myapp.conf"
	printf 'HOOKS=false\n' >>"$WORK/myapp.conf"
	cat >"$WORK/myapp-hooks.sh" <<EOF
post_remove() { touch "$BATS_TEST_TMPDIR/remove_disabled_ran"; }
EOF
	run "$PNIX_ROOT/bin/pnix-remove.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/remove_disabled_ran" ]
	[[ "$output" == *"Hooks disabled (HOOKS=false)"* ]]
	[[ "$output" == *"post_remove() will not run"* ]]
}

@test "remove: --no-hooks overrides HOOKS=true" {
	make_conf "$WORK/myapp.conf"
	printf 'HOOKS=true\n' >>"$WORK/myapp.conf"
	cat >"$WORK/myapp-hooks.sh" <<EOF
post_remove() { touch "$BATS_TEST_TMPDIR/remove_flag_ran"; }
EOF
	run "$PNIX_ROOT/bin/pnix-remove.sh" --no-hooks "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/remove_flag_ran" ]
	[[ "$output" == *"Hooks disabled (--no-hooks)"* ]]
}

@test "remove: --no-hooks skips a broken hooks file" {
	make_conf "$WORK/myapp.conf"
	printf 'post_remove() { echo broken\n' >"$WORK/myapp-hooks.sh"
	run "$PNIX_ROOT/bin/pnix-remove.sh" --no-hooks "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[[ "$output" != *"syntax error"* ]]
}

@test "remove: --no-hooks is not forwarded to the backend" {
	make_conf "$WORK/myapp.conf"
	export MOCK_PKG_INSTALLED=1
	run "$PNIX_ROOT/bin/pnix-remove.sh" --no-hooks "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	! grep -q -- '--no-hooks' "$BATS_TEST_TMPDIR/backend-args"
}
