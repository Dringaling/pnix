#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Special preview field resolvers and localized labels.

load helper

bats_require_minimum_version 1.5.0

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
	# shellcheck source=../utils/catalog.sh
	source "$PNIX_ROOT/utils/catalog.sh"
	# shellcheck source=../utils/keyword.sh
	source "$PNIX_ROOT/utils/keyword.sh"
	# shellcheck source=../utils/search.sh
	source "$PNIX_ROOT/utils/search.sh"
	export PNIX_DISTRO=void
	export PNIX_LANG=en
	unset PNIX_FZF_CONF
	mkdir -p "$PNIX_ROOT/profiles/void/office"
	cat >"$PNIX_ROOT/profiles/void/office/office.conf" <<'CONF'
NAME="office"
VERSION="1.0_1"
DESC="Office profile"
TAGS="office,doc"
DEPS="
  alpha
  beta>=2
"
WARNING="Needs a font"
CONF
}

teardown() {
	pnix_test_assert_clean_repo
}

profile_row() {
	printf '[profile]\toffice\tOffice profile\toffice,doc\tenabled\t%s' \
		"$PNIX_ROOT/profiles/void/office/office.conf"
}

@test "preview resolvers: default profile output is unchanged" {
	run pnix_search_preview "$(profile_row)"
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = "Source: profile" ]
	[ "${lines[1]}" = "Name: office" ]
	[ "${lines[2]}" = "Description: Office profile" ]
	[ "${lines[3]}" = "Tags: office,doc" ]
	[ "${lines[4]}" = "Hooks: no" ]
	[[ "${lines[5]}" == Path:* ]]
	[ "${lines[6]}" = "Version: 1.0_1" ]
	[ "${lines[7]}" = "Dependencies (2): alpha, beta>=2" ]
	[ "${lines[8]}" = "Warning: Needs a font" ]
}

@test "preview resolvers: @hooks reports an existing hooks file" {
	cat >"$PNIX_ROOT/profiles/void/office/office-hooks.sh" <<'HOOKS'
post_install() { :; }
HOOKS
	cat >"$PNIX_ROOT/pnix.fzf.conf" <<'CONF'
[profile]
fields = @hooks
CONF
	run pnix_search_preview "$(profile_row)"
	[ "$status" -eq 0 ]
	[ "$output" = "Hooks: yes" ]
}

@test "preview resolvers: @status is package-only" {
	cat >"$PNIX_ROOT/pnix.fzf.conf" <<'CONF'
[profile]
fields = @status
CONF
	run pnix_search_preview "$(profile_row)"
	[ "$status" -eq 0 ]
	[ -z "$output" ]
}

@test "preview resolvers: @hooks is profile-only" {
	cat >"$PNIX_ROOT/pnix.fzf.conf" <<'CONF'
[package]
fields = @hooks
CONF
	run pnix_search_preview $'[catalog]\tfoo\tDesc\ttag\t-\t-'
	[ "$status" -eq 0 ]
	[ -z "$output" ]
}

@test "preview resolvers: package @status reports installed and missing" {
	printf 'foo\t1.0_1\n' >"$BATS_TEST_TMPDIR/installed"
	export PNIX_SEARCH_CACHE="$BATS_TEST_TMPDIR/installed"
	cat >"$PNIX_ROOT/pnix.fzf.conf" <<'CONF'
[package]
fields = @status
CONF
	run pnix_search_preview $'[catalog]\tfoo\tDesc\ttag\t-\t-'
	[ "$status" -eq 0 ]
	[ "$output" = "Status: installed 1.0_1" ]
	run pnix_search_preview $'[catalog]\tbar\tDesc\ttag\t-\t-'
	[ "$status" -eq 0 ]
	[ "$output" = "Status: not installed" ]
}

@test "preview resolvers: package @deps uses the cached dependency list" {
	printf 'foo\t2\tdep-a, dep-b\n' >"$BATS_TEST_TMPDIR/deps"
	export PNIX_SEARCH_DEPS_CACHE="$BATS_TEST_TMPDIR/deps"
	cat >"$PNIX_ROOT/pnix.fzf.conf" <<'CONF'
[package]
fields = @deps
CONF
	run pnix_search_preview $'[catalog]\tfoo\tDesc\ttag\t-\t-'
	[ "$status" -eq 0 ]
	[ "$output" = "Dependencies (2): dep-a, dep-b" ]
}

@test "preview resolvers: package @deps reports unknown" {
	printf 'foo\t?\t\n' >"$BATS_TEST_TMPDIR/deps"
	export PNIX_SEARCH_DEPS_CACHE="$BATS_TEST_TMPDIR/deps"
	cat >"$PNIX_ROOT/pnix.fzf.conf" <<'CONF'
[package]
fields = @deps
CONF
	run pnix_search_preview $'[catalog]\tfoo\tDesc\ttag\t-\t-'
	[ "$status" -eq 0 ]
	[ "$output" = "Dependencies: unknown" ]
}

@test "preview resolvers: @note is package-only and skips dash" {
	cat >"$PNIX_ROOT/pnix.fzf.conf" <<'CONF'
[package]
fields = @note
CONF
	run pnix_search_preview $'[catalog]\tfoo\tDesc\ttag\t-\tSome note'
	[ "$status" -eq 0 ]
	[ "$output" = "Note: Some note" ]
	run pnix_search_preview $'[catalog]\tfoo\tDesc\ttag\t-\t-'
	[ "$status" -eq 0 ]
	[ -z "$output" ]
}

@test "preview resolvers: labels are localized" {
	cat >"$PNIX_ROOT/pnix.fzf.conf" <<'CONF'
[profile]
fields = DESC
CONF
	export PNIX_LANG=vi
	run pnix_search_preview "$(profile_row)"
	[ "$status" -eq 0 ]
	[ "$output" = "Mô tả: Office profile" ]
}
