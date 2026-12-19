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
	export PNIX_LANG=en
	export PNIX_UI=plain
	export REAL_PROFILES_ROOT="$PROFILES_ROOT"
	export PROFILES_ROOT="$BATS_TEST_TMPDIR/profiles"
	mkdir -p "$PROFILES_ROOT/cached_profiles/void"
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
}

teardown() {
	PROFILES_ROOT="$REAL_PROFILES_ROOT"
	pnix_test_assert_clean_repo
}

make_profile() {
	local name="$1" extra="${2:-}" hook="${3:-}"
	local dir="$PROFILES_ROOT/cached_profiles/void/$name"
	mkdir -p "$dir"
	cat >"$dir/$name.conf" <<EOF
NAME="$name"
VERSION="1.0_1"
DESC="Test profile"
DEPS=""
$extra
TAGS="pkg"
EOF
	if [ -n "$hook" ]; then
		printf '%s\n' "$hook" >"$dir/$name-hooks.sh"
	fi
}

check() {
	run "$PNIX_ROOT/scripts/check-profiles.sh" "$PROFILES_ROOT"
}

@test "manifest: static paths are accepted" {
	make_profile myapp 'OWNED_PATHS="
~/.local/bin/tool
~/.config/app/tool.desktop
"'
	check
	[ "$status" -eq 0 ]
	[[ "$output" == *"Profiles OK"* ]]
}

@test "manifest: a glob is rejected" {
	make_profile myapp 'OWNED_PATHS="~/.local/bin/*"'
	check
	[ "$status" -ne 0 ]
	[[ "$output" == *"static"* ]]
}

@test "manifest: ~user is rejected" {
	make_profile myapp 'OWNED_PATHS="~root/.local/bin/tool"'
	check
	[ "$status" -ne 0 ]
	[[ "$output" == *"~user"* ]]
}

@test "manifest: a path outside HOME is rejected" {
	make_profile myapp 'OWNED_PATHS="/etc/tool.conf"'
	check
	[ "$status" -ne 0 ]
	[[ "$output" == *"outside"* ]]
}

@test "manifest: OWNED_PATHS and CONFIG_PATHS may not overlap" {
	make_profile myapp 'OWNED_PATHS="~/.config/app/foo"
CONFIG_PATHS="~/.config/app/foo"'
	check
	[ "$status" -ne 0 ]
	[[ "$output" == *"both OWNED_PATHS"* ]]
}

@test "manifest: two profiles may not declare the same path" {
	make_profile alpha 'OWNED_PATHS="~/.local/bin/shared"'
	make_profile beta 'OWNED_PATHS="~/.local/bin/shared"'
	check
	[ "$status" -ne 0 ]
	[[ "$output" == *"both declare"* ]]
}

@test "manifest: a shared file is a warning, not an error" {
	make_profile myapp 'OWNED_PATHS="~/.config/Thunar/uca.xml"'
	check
	[ "$status" -eq 0 ]
	[[ "$output" == *"shared file"* ]]
}

@test "manifest: hooks without cleanup are a warning" {
	make_profile myapp '' 'post_install() { touch "$HOME/.local/bin/x"; }'
	check
	[ "$status" -eq 0 ]
	[[ "$output" == *"post_remove/prune"* ]]
}

@test "manifest: the real profile repository passes" {
	run "$PNIX_ROOT/scripts/check-profiles.sh" "$REAL_PROFILES_ROOT"
	[ "$status" -eq 0 ]
}
