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
	export HOME="$BATS_TEST_TMPDIR/home"
	mkdir -p "$HOME"
	export PNIX_UI=plain
	export PNIX_NO_PROMPT=1
	unset PNIX_TOKEN PNIX_STATE_FILE
	export PNIX_STATE_DIR="$BATS_TEST_TMPDIR/state"
	export PNIX_DISTRO=void
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
}

teardown() {
	exec 9>&- 2>/dev/null || true
	pnix_test_assert_clean_repo
}

@test "state: default path is per distro" {
	unset PNIX_STATE_DIR
	run pnix_token_ensure
	[ "$status" -eq 0 ]
	[ -f "$HOME/.local/pnix/void/state" ]
	grep -q '^PNIX_TOKEN=' "$HOME/.local/pnix/void/state"
	[ "$(stat -c '%a' "$HOME/.local/pnix/void")" = "700" ]
	[ "$(stat -c '%a' "$HOME/.local/pnix/void/state")" = "600" ]
}

@test "state: PNIX_STATE_DIR override is used" {
	run pnix_token_ensure
	[ "$status" -eq 0 ]
	[ -f "$PNIX_STATE_DIR/void/state" ]
}

@test "state: two distros keep separate tokens" {
	pnix_token_ensure >/dev/null
	export PNIX_DISTRO=debian
	pnix_token_ensure >/dev/null
	[ -f "$PNIX_STATE_DIR/void/state" ]
	[ -f "$PNIX_STATE_DIR/debian/state" ]
	[ "$(sed -n 's/^PNIX_TOKEN=//p' "$PNIX_STATE_DIR/void/state")" != \
		"$(sed -n 's/^PNIX_TOKEN=//p' "$PNIX_STATE_DIR/debian/state")" ]
}

@test "state: PNIX_STATE_FILE wins over the distro path" {
	export PNIX_STATE_FILE="$BATS_TEST_TMPDIR/custom-state"
	run pnix_token_ensure
	[ "$status" -eq 0 ]
	[ -f "$PNIX_STATE_FILE" ]
	[ ! -e "$PNIX_STATE_DIR/void/state" ]
}

@test "state: relative state paths are rejected" {
	export PNIX_STATE_DIR="relative/path"
	run pnix_state_prepare
	[ "$status" -ne 0 ]
	export PNIX_STATE_FILE="relative-state"
	run pnix_state_prepare
	[ "$status" -ne 0 ]
}

@test "state: invalid distro name is rejected" {
	export PNIX_DISTRO="../void"
	run pnix_state_prepare
	[ "$status" -ne 0 ]
}

@test "state: leading tilde expands to HOME" {
	export PNIX_STATE_DIR="~/pnix-state"
	run pnix_token_ensure
	[ "$status" -eq 0 ]
	[ -f "$HOME/pnix-state/void/state" ]
}

@test "state: legacy .pnix.state is migrated and renamed" {
	printf 'PNIX_TOKEN=deadbeef00\nBUILD pkg-a 1 2\n' >"$PNIX_ROOT/.pnix.state"
	run pnix_token
	[ "$status" -eq 0 ]
	[[ "$output" == *"deadbeef00"* ]]
	grep -q '^BUILD pkg-a 1 2$' "$PNIX_STATE_DIR/void/state"
	[ ! -e "$PNIX_ROOT/.pnix.state" ]
	[ -f "$PNIX_ROOT/.pnix.state.migrated" ]
}

@test "state: invalid legacy file is not migrated" {
	printf 'not a state file\n' >"$PNIX_ROOT/.pnix.state"
	run pnix_token
	[ "$status" -ne 0 ]
	[ ! -e "$PNIX_STATE_DIR/void/state" ]
	[ -f "$PNIX_ROOT/.pnix.state" ]
}

@test "state: symlinked legacy file is refused" {
	ln -s /tmp/elsewhere "$PNIX_ROOT/.pnix.state"
	run pnix_token
	[ "$status" -ne 0 ]
	[ -L "$PNIX_ROOT/.pnix.state" ]
}

@test "state: existing state wins and legacy is renamed" {
	mkdir -p "$PNIX_STATE_DIR/void"
	printf 'PNIX_TOKEN=aaaaaaaaaa\n' >"$PNIX_STATE_DIR/void/state"
	printf 'PNIX_TOKEN=bbbbbbbbbb\n' >"$PNIX_ROOT/.pnix.state"
	run pnix_token
	[ "$status" -eq 0 ]
	[[ "$output" == *"aaaaaaaaaa"* ]]
	[ ! -e "$PNIX_ROOT/.pnix.state" ]
	[ -f "$PNIX_ROOT/.pnix.state.migrated" ]
}

@test "state: lock is refused while another process holds it" {
	mkdir -p "$PNIX_STATE_DIR/void"
	(
		flock -n 9 || exit 1
		sleep 2
	) 9>"$PNIX_STATE_DIR/void/lock" &
	holder=$!
	sleep 0.3
	export PNIX_STATE_LOCK_WAIT=1
	run pnix_state_lock
	[ "$status" -ne 0 ]
	kill "$holder" 2>/dev/null || true
	wait "$holder" 2>/dev/null || true
}

@test "state: unwritable state root fails clearly" {
	mkdir -p "$PNIX_STATE_DIR"
	chmod 500 "$PNIX_STATE_DIR"
	run pnix_token_ensure
	[ "$status" -ne 0 ]
	chmod 700 "$PNIX_STATE_DIR"
}

@test "state: token survives a different PNIX_ROOT" {
	first="$(pnix_token_ensure)"
	mkdir -p "$BATS_TEST_TMPDIR/other-root"
	export PNIX_ROOT="$BATS_TEST_TMPDIR/other-root"
	second="$(pnix_token)"
	[ "$first" = "$second" ]
}

@test "state: migrated file is gitignored" {
	grep -q '^\.pnix\.state\.migrated$' "$BATS_TEST_DIRNAME/../.gitignore"
}
