#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Post-upgrade and final_cleanup hooks.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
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
	local path="$1" body="$2"
	printf '%s\n' "$body" >"$path"
}

install() {
	run "$PNIX_ROOT/bin/pnix-install.sh" "$@"
}

write_state() {
	cat >"$PNIX_ROOT/.pnix.state" <<STATE
PNIX_TOKEN=deadbeef00
BUILD pnix-deadbeef00-myapp aaa 1.0.1700000000_1
STATE
}

@test "hook post: post_install runs after the backend" {
	make_conf "$WORK/myapp.conf"
	make_hooks "$WORK/myapp-hooks.sh" \
		'post_install() { grep -q "xbps-install" "$BATS_TEST_TMPDIR/backend-args" && touch "$BATS_TEST_TMPDIR/after"; }'
	run bash -c 'printf "1\nn\n" | "$1" "$2"' _ "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/after" ]
}

@test "hook post: post_install failure leaves no build record" {
	make_conf "$WORK/myapp.conf"
	make_hooks "$WORK/myapp-hooks.sh" 'post_install() { return 1; }'
	run bash -c 'printf "1\nn\n" | "$1" "$2"' _ "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
	[ ! -e "$PNIX_ROOT/.pnix.state" ] || ! grep -q 'BUILD pnix-deadbeef00-myapp ' "$PNIX_ROOT/.pnix.state"
}

@test "hook post: post_remove runs after the backend" {
	mkdir -p "$PNIX_ROOT/cached_profiles/void/myapp"
	make_conf "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf"
	make_hooks "$PNIX_ROOT/cached_profiles/void/myapp/myapp-hooks.sh" \
		'post_remove() { grep -q "xbps-remove" "$BATS_TEST_TMPDIR/backend-args" && touch "$BATS_TEST_TMPDIR/after"; }'
	ln -s "../../cached_profiles/void/myapp" "$PNIX_ROOT/profiles/void/myapp"
	export MOCK_PKG_INSTALLED=1
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/after" ]
}

@test "hook post: post_remove failure keeps the profile entry" {
	mkdir -p "$PNIX_ROOT/cached_profiles/void/myapp"
	make_conf "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf"
	make_hooks "$PNIX_ROOT/cached_profiles/void/myapp/myapp-hooks.sh" \
		'post_remove() { return 1; }'
	ln -s "../../cached_profiles/void/myapp" "$PNIX_ROOT/profiles/void/myapp"
	write_state
	export MOCK_PKG_INSTALLED=1
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp
	[ "$status" -ne 0 ]
	[ -L "$PNIX_ROOT/profiles/void/myapp" ]
	! grep -q 'BUILD pnix-deadbeef00-myapp ' "$PNIX_ROOT/.pnix.state"
}

@test "hook post: post_upgrade runs after an upgrade" {
	make_conf "$WORK/myapp.conf"
	make_hooks "$WORK/myapp-hooks.sh" \
		'post_upgrade() { printf "%s|%s\n" "$PNIX_HOOK" "$PNIX_HOOK_REASON" >"$BATS_TEST_TMPDIR/upgrade"; }'
	run bash -c 'printf "1\nn\n" | "$1" "$2"' _ "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	export MOCK_PKG_INSTALLED=1
	export MOCK_PKG_VERSION="1.0.1700000000_1"
	printf '\nDESC="changed"\n' >>"$WORK/myapp.conf"
	install --overwrite "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ "$(cat "$BATS_TEST_TMPDIR/upgrade")" = "post_upgrade|upgrade" ]
}

@test "hook post: post_upgrade failure keeps the previous record" {
	make_conf "$WORK/myapp.conf"
	make_hooks "$WORK/myapp-hooks.sh" 'post_upgrade() { return 1; }'
	run bash -c 'printf "1\nn\n" | "$1" "$2"' _ "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	export MOCK_PKG_INSTALLED=1
	export MOCK_PKG_VERSION="1.0.1700000000_1"
	printf '\nDESC="changed"\n' >>"$WORK/myapp.conf"
	install --overwrite "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
	grep -Eq '^BUILD pnix-deadbeef00-myapp .* 1\.0\.1700000000_1$' "$PNIX_ROOT/.pnix.state"
}

@test "hook post: final_cleanup sees the result and phase" {
	make_conf "$WORK/myapp.conf"
	make_hooks "$WORK/myapp-hooks.sh" \
		'final_cleanup() { printf "%s|%s|%s\n" "$PNIX_HOOK" "$PNIX_HOOK_PHASE" "$PNIX_HOOK_RESULT" >"$BATS_TEST_TMPDIR/cleanup"; }'
	run bash -c 'printf "1\nn\n" | "$1" "$2"' _ "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ "$(cat "$BATS_TEST_TMPDIR/cleanup")" = "final_cleanup|cleanup|ok" ]
}

@test "hook post: final_cleanup runs after a backend failure" {
	make_conf "$WORK/myapp.conf"
	make_hooks "$WORK/myapp-hooks.sh" \
		'final_cleanup() { printf "%s\n" "$PNIX_HOOK_RESULT" >"$BATS_TEST_TMPDIR/result"; }'
	export MOCK_BACKEND_FAIL=1
	run bash -c 'printf "1\nn\n" | "$1" "$2"' _ "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
	[ "$(cat "$BATS_TEST_TMPDIR/result")" = "failed:1" ]
}

@test "hook post: final_cleanup runs when the install is up to date" {
	make_conf "$WORK/myapp.conf"
	make_hooks "$WORK/myapp-hooks.sh" \
		'final_cleanup() { printf "run\n" >>"$BATS_TEST_TMPDIR/runs"; }'
	run bash -c 'printf "1\nn\n" | "$1" "$2"' _ "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	export MOCK_PKG_INSTALLED=1
	export MOCK_PKG_VERSION="1.0.1700000000_1"
	run bash -c 'printf "1\nn\n" | "$1" "$2"' _ "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ "$(wc -l <"$BATS_TEST_TMPDIR/runs")" -eq 2 ]
}

@test "hook post: final_cleanup failure only warns" {
	make_conf "$WORK/myapp.conf"
	make_hooks "$WORK/myapp-hooks.sh" 'final_cleanup() { return 1; }'
	run bash -c 'printf "1\nn\n" | "$1" "$2"' _ "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[[ "$output" == *"final_cleanup() failed"* ]]
}

@test "hook post: final_cleanup never prompts" {
	make_conf "$WORK/myapp.conf"
	make_hooks "$WORK/myapp-hooks.sh" \
		'final_cleanup() { pnix_hook_confirm --default yes "Continue?"; printf "%s\n" "$?" >"$BATS_TEST_TMPDIR/rc"; }'
	unset PNIX_NO_PROMPT
	export PNIX_ASSUME_TTY=1
	run bash -c 'printf "1\nn\n" | "$1" "$2"' _ "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ "$(cat "$BATS_TEST_TMPDIR/rc")" = "0" ]
	[[ "$output" == *"cannot prompt"* ]]
}

@test "hook post: HOOKS_DISABLE skips final_cleanup" {
	make_conf "$WORK/myapp.conf" 'HOOKS_DISABLE="final_cleanup"'
	make_hooks "$WORK/myapp-hooks.sh" \
		'final_cleanup() { touch "$BATS_TEST_TMPDIR/ran"; }'
	run bash -c 'printf "1\nn\n" | "$1" "$2"' _ "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "hook post: --no-hooks skips final_cleanup" {
	make_conf "$WORK/myapp.conf"
	make_hooks "$WORK/myapp-hooks.sh" \
		'final_cleanup() { touch "$BATS_TEST_TMPDIR/ran"; }'
	install --no-hooks "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "hook post: list does not run final_cleanup" {
	mkdir -p "$PNIX_ROOT/cached_profiles/void/myapp"
	make_conf "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf"
	make_hooks "$PNIX_ROOT/cached_profiles/void/myapp/myapp-hooks.sh" \
		'final_cleanup() { touch "$BATS_TEST_TMPDIR/ran"; }'
	run "$PNIX_ROOT/bin/pnix-list.sh" --details myapp
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "hook post: the trap removes the build directory" {
	make_conf "$WORK/myapp.conf"
	run bash -c 'printf "1\nn\n" | "$1" "$2"' _ "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	run find "$TMPDIR" -maxdepth 1 -name 'pnix-build-*'
	[ -z "$output" ]
}

@test "hook post: final_cleanup runs after a pre hook failure" {
	make_conf "$WORK/myapp.conf"
	make_hooks "$WORK/myapp-hooks.sh" \
		'pre_install() { return 1; }
final_cleanup() { printf "%s\n" "$PNIX_HOOK_RESULT" >"$BATS_TEST_TMPDIR/result"; }'
	run bash -c 'printf "1\nn\n" | "$1" "$2"' _ "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
	[ "$(cat "$BATS_TEST_TMPDIR/result")" = "failed:1" ]
}
