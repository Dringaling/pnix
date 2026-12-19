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
	export PNIX_DISTRO=void
	export PNIX_BACKEND=xbps
	unset PNIX_STATE_FILE
	export PNIX_STATE_DIR="$BATS_TEST_TMPDIR/state"
	export MOCK_INSTALLED="pnix-deadbeef00-myapp"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-myapp"
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/snapshot.sh
	source "$PNIX_ROOT/utils/snapshot.sh"
}

teardown() {
	chmod -R u+w "$PNIX_STATE_DIR" 2>/dev/null || true
	pnix_test_assert_clean_repo
}

make_profile() {
	local name="$1" extra="${2:-}" hook="${3:-true}"
	local dir="$PNIX_ROOT/cached_profiles/void/$name"
	mkdir -p "$dir"
	cat >"$dir/$name.conf" <<EOF
NAME="$name"
VERSION="1.0_1"
DESC="Test profile"
DEPS=""
$extra
TAGS="pkg"
EOF
	printf '%s\n' "$hook" >"$dir/$name-hooks.sh"
	printf '%s\n' "$dir/$name.conf"
}

make_snapshot() {
	local conf="$1" name="$2"
	pnix_snapshot_write "$conf" "pnix-deadbeef00-$name" deadbeef00 0
	pnix_snapshot_commit "$name"
}

@test "gc snapshot: a snapshot keeps its package active" {
	conf="$(make_profile myapp)"
	make_snapshot "$conf" myapp
	run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]
	[ -d "$(pnix_snapshot_installed_dir myapp)" ]
	! grep -q 'xbps-remove -y pnix-deadbeef00-myapp' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc snapshot: type 1 cleanup runs hooks and removes owned files" {
	conf="$(make_profile myapp 'OWNED_PATHS="~/.local/bin/tool"' \
		'post_remove() { touch "$BATS_TEST_TMPDIR/hook_ran"; }')"
	mkdir -p "$HOME/.local/bin"
	printf 'x\n' >"$HOME/.local/bin/tool"
	make_snapshot "$conf" myapp
	export MOCK_INSTALLED=""
	export MOCK_MANUAL_PKGS=""
	run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/hook_ran" ]
	[ ! -e "$HOME/.local/bin/tool" ]
	[ ! -e "$(pnix_snapshot_installed_dir myapp)" ]
}

@test "gc snapshot: type 1 respects --dry-run" {
	conf="$(make_profile myapp '' \
		'post_remove() { touch "$BATS_TEST_TMPDIR/hook_ran"; }')"
	make_snapshot "$conf" myapp
	export MOCK_INSTALLED=""
	export MOCK_MANUAL_PKGS=""
	run "$PNIX_ROOT/bin/pnix-gc.sh" --dry-run
	[ "$status" -eq 0 ]
	[ -d "$(pnix_snapshot_installed_dir myapp)" ]
	[ ! -e "$BATS_TEST_TMPDIR/hook_ran" ]
}

@test "gc snapshot: type 2 is kept without --prune" {
	conf="$(make_profile myapp)"
	make_snapshot "$conf" myapp
	run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]
	[ -d "$(pnix_snapshot_installed_dir myapp)" ]
	[[ "$output" == *"--prune"* ]]
	! grep -q 'xbps-remove -y pnix-deadbeef00-myapp' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc snapshot: type 2 is cleaned with --prune" {
	conf="$(make_profile myapp)"
	make_snapshot "$conf" myapp
	run "$PNIX_ROOT/bin/pnix-gc.sh" --prune
	[ "$status" -eq 0 ]
	[ ! -e "$(pnix_snapshot_installed_dir myapp)" ]
	grep -q 'xbps-remove -y pnix-deadbeef00-myapp' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc snapshot: staging leftovers need --prune" {
	conf="$(make_profile myapp)"
	pnix_snapshot_write "$conf" pnix-deadbeef00-myapp deadbeef00 0
	run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]
	[ -d "$(pnix_snapshot_staging_dir myapp)" ]
	run "$PNIX_ROOT/bin/pnix-gc.sh" --prune
	[ "$status" -eq 0 ]
	[ ! -e "$(pnix_snapshot_staging_dir myapp)" ]
}

@test "gc snapshot: broken snapshots are removed with --prune" {
	mkdir -p "$(pnix_snapshot_broken_root)/old.123"
	run "$PNIX_ROOT/bin/pnix-gc.sh" --dry-run
	[ -d "$(pnix_snapshot_broken_root)/old.123" ]
	run "$PNIX_ROOT/bin/pnix-gc.sh" --prune
	[ ! -e "$(pnix_snapshot_broken_root)/old.123" ]
}

@test "gc snapshot: B/E Type 1 orphan cleans while Type 2 --prune skips" {
	conf="$(make_profile myapp)"
	# Type 1 B/E: snapshot for a1b2c3d4e5 when package is no longer installed -> cleaned automatically.
	pnix_snapshot_write "$conf" pnix-a1b2c3d4e5-myapp a1b2c3d4e5 0
	pnix_snapshot_commit myapp
	run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]
	[ ! -e "$(pnix_snapshot_installed_dir myapp)" ]

	# Type 2 B/E: snapshot for a1b2c3d4e5 while package IS installed -> --prune skips.
	pnix_snapshot_write "$conf" pnix-a1b2c3d4e5-myapp a1b2c3d4e5 0
	pnix_snapshot_commit myapp
	export MOCK_INSTALLED="pnix-a1b2c3d4e5-myapp"
	export MOCK_MANUAL_PKGS="pnix-a1b2c3d4e5-myapp"
	run "$PNIX_ROOT/bin/pnix-gc.sh" --prune
	[ "$status" -eq 0 ]
	[ -d "$(pnix_snapshot_installed_dir myapp)" ]
	[[ "$output" == *"pnix-remove --token a1b2c3d4e5 myapp"* ]]
}

@test "gc snapshot: invalid snapshot is reported and kept" {
	conf="$(make_profile myapp)"
	make_snapshot "$conf" myapp
	installed="$(pnix_snapshot_installed_dir myapp)"
	chmod u+w "$installed/myapp.conf"
	printf '\n# changed\n' >>"$installed/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"invalid"* ]]
	[ -d "$installed" ]
}
