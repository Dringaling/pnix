#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix-add-profile: merge alias and --replace rejection.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/list.sh
	source "$PNIX_ROOT/utils/list.sh"
	# shellcheck source=../utils/profile.sh
	source "$PNIX_ROOT/utils/profile.sh"
	export PNIX_DISTRO=void
	export PNIX_UI=plain
	mkdir -p "$PNIX_ROOT/cached_profiles/void/office"
	cat >"$PNIX_ROOT/cached_profiles/void/office/office.conf" <<'EOF'
NAME="office"
VERSION="1.0_1"
DESC="Office profile"
DEPS="
  git
"
TAGS="pnix metapackage"
EOF
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "add: merges packages into an existing profile" {
	run "$PNIX_ROOT/bin/pnix-add-profile.sh" --yes --no-install office vim
	[ "$status" -eq 0 ]
	conf="$PNIX_ROOT/cached_profiles/void/office/office.conf"
	[ "$(pnix_profile_read_deps "$conf")" = $'git\nvim' ]
}

@test "add: rejects --replace" {
	run "$PNIX_ROOT/bin/pnix-add-profile.sh" --yes --no-install --replace office vim
	[ "$status" -eq 1 ]
	[[ "$output" == *"Unknown option"* ]]
}

@test "add: missing profile fails" {
	run "$PNIX_ROOT/bin/pnix-add-profile.sh" --yes --no-install missing vim
	[ "$status" -eq 1 ]
}

@test "add: --dry-run does not write" {
	run "$PNIX_ROOT/bin/pnix-add-profile.sh" --yes --no-install --dry-run office vim
	[ "$status" -eq 0 ]
	conf="$PNIX_ROOT/cached_profiles/void/office/office.conf"
	[ "$(pnix_profile_read_deps "$conf")" = "git" ]
}

@test "add: help exits zero" {
	run "$PNIX_ROOT/bin/pnix-add-profile.sh" --help
	[ "$status" -eq 0 ]
	[[ "$output" == *"pnix-add-profile"* ]]
}
