#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Module 124: Read-only package .meta files, cross-token GC protection (--force
# same-UID only + --token <HEX>), xbpsix-why foreign holders, and xbpsix-list
# --all-tokens.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export HOME="$BATS_TEST_TMPDIR/home"
	mkdir -p "$HOME"
	export PNIX_LANG=en
	export PNIX_UI=plain
	export PNIX_NO_PROMPT=1
	export PNIX_DISTRO=void
	export PNIX_BACKEND=xbps
	export PNIX_FAKE_UID=1001
	export PNIX_FAKE_USER=userb
	export PNIX_TOKEN=9f8e7d6c5b
	export PNIX_BUILD_EPOCH=1700000000
	# Use real pnix-gc instead of mock
	unset PNIX_GC_BIN
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
}

teardown() {
	pnix_test_assert_clean_repo
}

write_meta() {
	local pkg="$1" prof="$2" tok="$3" uid="$4" user="$5" created="${6:-2025-01-01T00:00:00Z}"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/${pkg}.meta" \
		"$pkg" "$prof" "$tok" "$uid" "$user" "$created" "2025-01-02T00:00:00Z" "void"
}

@test "pkg-meta: pnix_pkg_meta_get never sources or executes shell syntax in values" {
	local marker="$BATS_TEST_TMPDIR/pwned"
	mkdir -p "$PNIX_PKG_META_DIR"
	printf 'SCHEMA=1\nOWNER_USER=$(touch %s)\n' "$marker" >"$PNIX_PKG_META_DIR/pnix-a1b2c3d4e5-evil.meta"
	val="$(pnix_pkg_meta_get "pnix-a1b2c3d4e5-evil" OWNER_USER)"
	[ "$val" = "\$(touch ${marker})" ]
	[ ! -e "$marker" ]
}

@test "gc-token: default pnix-gc skips foreign tokens and distinguishes other user vs own old token" {
	write_meta "pnix-a1b2c3d4e5-chrome" "chrome" "a1b2c3d4e5" "1000" "usera"
	write_meta "pnix-a1b2c3d4e5-dev" "dev" "a1b2c3d4e5" "1000" "usera"
	write_meta "pnix-1122334455-tmux" "tmux" "1122334455" "1001" "userb" "2024-06-01T12:00:00Z"

	export MOCK_MANUAL_PKGS="pnix-a1b2c3d4e5-chrome-1.0_1 pnix-a1b2c3d4e5-dev-1.0_1 pnix-1122334455-tmux-1.0_1"
	run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"user 'usera' (uid=1000, token=a1b2c3d4e5): 2 package(s)"* ]]
	[[ "$output" == *"your old token 1122334455 (created 2024-06-01T12:00:00Z): 1 package(s)"* ]]
	! grep -q 'pnix-a1b2c3d4e5' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-1122334455' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc-token: --force without -y in non-interactive mode removes neither own old token nor other user" {
	write_meta "pnix-a1b2c3d4e5-chrome" "chrome" "a1b2c3d4e5" "1000" "usera"
	write_meta "pnix-1122334455-tmux" "tmux" "1122334455" "1001" "userb"

	export MOCK_MANUAL_PKGS="pnix-a1b2c3d4e5-chrome-1.0_1 pnix-1122334455-tmux-1.0_1"
	run "$PNIX_ROOT/bin/pnix-gc.sh" --force
	[ "$status" -eq 0 ]
	[[ "$output" == *"Skipped removing packages from your previous token"* ]]
	[[ "$output" == *"owned by another user"* ]]
	! grep -q 'pnix-1122334455-tmux' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-a1b2c3d4e5-chrome' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc-token: --force -y removes same-UID old token packages and STILL skips other user" {
	write_meta "pnix-a1b2c3d4e5-chrome" "chrome" "a1b2c3d4e5" "1000" "usera"
	write_meta "pnix-1122334455-tmux" "tmux" "1122334455" "1001" "userb"

	export MOCK_MANUAL_PKGS="pnix-a1b2c3d4e5-chrome-1.0_1 pnix-1122334455-tmux-1.0_1"
	run "$PNIX_ROOT/bin/pnix-gc.sh" --force -y
	[ "$status" -eq 0 ]
	grep -q 'xbps-remove -y pnix-1122334455-tmux' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-a1b2c3d4e5-chrome' "$BATS_TEST_TMPDIR/backend-args"
	[[ "$output" == *"owned by another user"* ]]
}

@test "gc-token: --force -y --assume-no keeps same-UID old token packages" {
	write_meta "pnix-1122334455-tmux" "tmux" "1122334455" "1001" "userb"
	export MOCK_MANUAL_PKGS="pnix-1122334455-tmux-1.0_1"
	run "$PNIX_ROOT/bin/pnix-gc.sh" --force -y --assume-no
	[ "$status" -eq 0 ]
	! grep -q 'pnix-1122334455-tmux' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc-token: --force --dry-run separates own old token and skipped other-user packages" {
	write_meta "pnix-a1b2c3d4e5-chrome" "chrome" "a1b2c3d4e5" "1000" "usera"
	write_meta "pnix-1122334455-tmux" "tmux" "1122334455" "1001" "userb"
	export MOCK_MANUAL_PKGS="pnix-a1b2c3d4e5-chrome-1.0_1 pnix-1122334455-tmux-1.0_1"

	run "$PNIX_ROOT/bin/pnix-gc.sh" --force --dry-run
	[ "$status" -eq 0 ]
	[[ "$output" == *"Would prompt to remove 1 package(s) from your previous token"* ]]
	[[ "$output" == *"pnix-1122334455-tmux"* ]]
	[[ "$output" == *"owned by another user"* ]]
	! grep -q '^xbps-remove ' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc-token: --force -y skips foreign package without .meta" {
	export MOCK_MANUAL_PKGS="pnix-a1b2c3d4e5-nometa-1.0_1"
	run "$PNIX_ROOT/bin/pnix-gc.sh" --force -y
	[ "$status" -eq 0 ]
	! grep -q 'pnix-a1b2c3d4e5-nometa' "$BATS_TEST_TMPDIR/backend-args"
	[[ "$output" == *"missing .meta"* ]]
}

@test "gc-token: --token <HEX> refuses Case C of another user safely (with or without -y)" {
	write_meta "pnix-a1b2c3d4e5-chrome" "chrome" "a1b2c3d4e5" "1000" "usera"
	export MOCK_MANUAL_PKGS="pnix-a1b2c3d4e5-chrome-1.0_1"

	run "$PNIX_ROOT/bin/pnix-gc.sh" --token a1b2c3d4e5
	[ "$status" -eq 0 ]
	[[ "$output" == *"other-user:usera(1000)"* ]]
	[[ "$output" == *"xbps-remove -y pnix-a1b2c3d4e5-chrome"* ]]
	! grep -q 'pnix-a1b2c3d4e5-chrome' "$BATS_TEST_TMPDIR/backend-args"

	run "$PNIX_ROOT/bin/pnix-gc.sh" --token a1b2c3d4e5 -y
	[ "$status" -eq 0 ]
	[[ "$output" == *"other-user:usera(1000)"* ]]
	! grep -q 'pnix-a1b2c3d4e5-chrome' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc-token: --token <HEX> -y removes only targeted owned token and leaves Case C & other tokens untouched" {
	write_meta "pnix-a1b2c3d4e5-chrome" "chrome" "a1b2c3d4e5" "1000" "usera"
	write_meta "pnix-a1b2c3d4e5-mine" "mine" "a1b2c3d4e5" "1001" "userb"
	write_meta "pnix-1122334455-tmux" "tmux" "1122334455" "1001" "userb"
	export MOCK_MANUAL_PKGS="pnix-a1b2c3d4e5-chrome-1.0_1 pnix-a1b2c3d4e5-mine-1.0_1 pnix-a1b2c3d4e5-mine-r1-1.0_1 pnix-1122334455-tmux-1.0_1"

	run "$PNIX_ROOT/bin/pnix-gc.sh" --token a1b2c3d4e5 -y
	[ "$status" -eq 0 ]
	grep -q 'xbps-remove -y pnix-a1b2c3d4e5-mine pnix-a1b2c3d4e5-mine-r1' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-a1b2c3d4e5-chrome' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-1122334455-tmux' "$BATS_TEST_TMPDIR/backend-args"
	[[ "$output" == *"other-user:usera(1000)"* ]]
}

@test "gc-token: --token <HEX> --dry-run previews own old token without removing" {
	write_meta "pnix-a1b2c3d4e5-mine" "mine" "a1b2c3d4e5" "1001" "userb"
	export MOCK_MANUAL_PKGS="pnix-a1b2c3d4e5-mine-1.0_1"

	run "$PNIX_ROOT/bin/pnix-gc.sh" --token a1b2c3d4e5 --dry-run
	[ "$status" -eq 0 ]
	[[ "$output" == *"Would remove 1 package(s) for token 'a1b2c3d4e5'"* ]]
	! grep -q '^xbps-remove ' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc-token: rejects invalid token, current token, and --force + --token conflict" {
	run "$PNIX_ROOT/bin/pnix-gc.sh" --token bad
	[ "$status" -eq 1 ]
	run "$PNIX_ROOT/bin/pnix-gc.sh" --token 9f8e7d6c5b
	[ "$status" -eq 1 ]
	run "$PNIX_ROOT/bin/pnix-gc.sh" --force --token a1b2c3d4e5
	[ "$status" -eq 1 ]
}

@test "why: reports foreign pnix holder via xbps-query -X and .meta" {
	write_meta "pnix-a1b2c3d4e5-chrome" "chrome" "a1b2c3d4e5" "1000" "usera"
	export MOCK_RDEPS_MAP="google-chrome=pnix-a1b2c3d4e5-chrome-1.0_1"

	run "$PNIX_ROOT/bin/pnix-why.sh" google-chrome
	[ "$status" -eq 0 ]
	[[ "$output" == *"another pnix token/user"* ]]
	[[ "$output" == *"profile 'chrome'"* ]]
	[[ "$output" == *"owner 'usera' (uid=1000, token=a1b2c3d4e5)"* ]]
	[[ "$output" != *"No profile declares"* ]]
}

@test "list: --installed keeps stdout clean for own token and notes other tokens on stderr" {
	write_meta "pnix-9f8e7d6c5b-tools" "tools" "9f8e7d6c5b" "1001" "userb"
	write_meta "pnix-a1b2c3d4e5-chrome" "chrome" "a1b2c3d4e5" "1000" "usera"
	export MOCK_INSTALLED="pnix-9f8e7d6c5b-tools pnix-a1b2c3d4e5-chrome"
	export MOCK_MANUAL_PKGS="pnix-9f8e7d6c5b-tools-1.0_1 pnix-a1b2c3d4e5-chrome-1.0_1"

	local out_file="$BATS_TEST_TMPDIR/list.out" err_file="$BATS_TEST_TMPDIR/list.err"
	"$PNIX_ROOT/bin/pnix-list.sh" --installed >"$out_file" 2>"$err_file"
	grep -Eq '^tools[[:space:]]' "$out_file"
	! grep -q 'chrome' "$out_file"
	grep -q -- '--all-tokens' "$err_file"
}

@test "list: --all-tokens lists every token with OWNER and TOKEN even without local state" {
	unset PNIX_TOKEN PNIX_STATE_FILE
	export PNIX_FAKE_UID=2000
	export PNIX_STATE_DIR="$BATS_TEST_TMPDIR/empty-state"
	write_meta "pnix-9f8e7d6c5b-tools" "tools" "9f8e7d6c5b" "1001" "userb"
	write_meta "pnix-a1b2c3d4e5-chrome" "chrome" "a1b2c3d4e5" "1000" "usera"
	export MOCK_INSTALLED="pnix-9f8e7d6c5b-tools pnix-a1b2c3d4e5-chrome pnix-a1b2c3d4e5-chrome-r1"
	export MOCK_MANUAL_PKGS="pnix-9f8e7d6c5b-tools-1.0_1 pnix-a1b2c3d4e5-chrome-1.0_1 pnix-a1b2c3d4e5-chrome-r1-1.0_1"

	run "$PNIX_ROOT/bin/pnix-list.sh" --all-tokens
	[ "$status" -eq 0 ]
	[[ "$output" == *"STATE"* ]]
	[[ "$output" == *"TOKEN"* ]]
	[[ "$output" == *"other-user:userb(1001)"* ]]
	[[ "$output" == *"other-user:usera(1000)"* ]]
	[[ "$output" == *"chrome"* ]]
	[[ "$output" != *"chrome-r1"* ]]
}

@test "list: --all-tokens conflicts with --details" {
	run "$PNIX_ROOT/bin/pnix-list.sh" --all-tokens --details foo
	[ "$status" -eq 1 ]
}
