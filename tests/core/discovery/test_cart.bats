#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/cart.sh: profile-only cart and session package draft (payload-only lists).

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/cart.sh
	source "$PNIX_ROOT/utils/cart.sh"
	export PNIX_FLOW_CART_FILE="$BATS_TEST_TMPDIR/cart.list"
	export PNIX_FLOW_DRAFT_FILE="$BATS_TEST_TMPDIR/draft.list"
	pnix_cart_init
	pnix_draft_init
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "cart: init creates a 600 file" {
	[ -f "$PNIX_FLOW_CART_FILE" ]
	[ "$(stat -c '%a' "$PNIX_FLOW_CART_FILE")" = "600" ]
}

@test "cart: add, list, count and dedupe profile payloads" {
	pnix_cart_add profile:onlyoffice
	pnix_cart_add profile:onlyoffice
	pnix_cart_add profile:fcitx5-lotus
	[ "$(pnix_cart_count)" -eq 2 ]
	run pnix_cart_list
	[ "$status" -eq 0 ]
	[ "${#lines[@]}" -eq 2 ]
	[ "${lines[0]}" = "profile:onlyoffice" ]
	[ "${lines[1]}" = "profile:fcitx5-lotus" ]
}

@test "cart: rejects invalid profile payloads" {
	run pnix_cart_add "../evil"
	[ "$status" -eq 1 ]
	[[ "$output" == *"Invalid profile name"* ]]

	run pnix_cart_add "profile:bad space"
	[ "$status" -eq 1 ]

	run pnix_cart_add $'profile:bad\ttab'
	[ "$status" -eq 1 ]
}

@test "cart: remove and clear" {
	pnix_cart_add profile:onlyoffice
	pnix_cart_add profile:fcitx5-lotus
	pnix_cart_remove profile:onlyoffice
	[ "$(pnix_cart_count)" -eq 1 ]
	pnix_cart_clear
	[ "$(pnix_cart_count)" -eq 0 ]
}

@test "cart: draft accumulates package payloads and dedupes" {
	pnix_draft_add community:bitwarden:d77void
	pnix_draft_add community:bitwarden:d77void
	pnix_draft_add void:tmux
	[ "$(pnix_draft_count)" -eq 2 ]
	run pnix_draft_list
	[ "$status" -eq 0 ]
	[ "${#lines[@]}" -eq 2 ]
	[ "${lines[0]}" = "community:bitwarden:d77void" ]
	[ "${lines[1]}" = "void:tmux" ]
	pnix_draft_remove community:bitwarden:d77void
	[ "$(pnix_draft_count)" -eq 1 ]
	pnix_draft_clear
	[ "$(pnix_draft_count)" -eq 0 ]
}

@test "cart: save writes only profiles, never the draft" {
	pnix_cart_add profile:onlyoffice
	pnix_draft_add community:bitwarden:d77void
	run pnix_cart_save "$BATS_TEST_TMPDIR/saved.tsv"
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/saved.tsv" ]
	grep -qx 'profile:onlyoffice' "$BATS_TEST_TMPDIR/saved.tsv"
	! grep -q 'bitwarden' "$BATS_TEST_TMPDIR/saved.tsv"
	[ "$(stat -c '%a' "$BATS_TEST_TMPDIR/saved.tsv")" = "600" ]
}

@test "cart: save refuses to overwrite unless allowed" {
	pnix_cart_add profile:onlyoffice
	printf 'profile:old\n' >"$BATS_TEST_TMPDIR/existing.tsv"
	run pnix_cart_save "$BATS_TEST_TMPDIR/existing.tsv"
	[ "$status" -eq 2 ]
	grep -qx 'profile:old' "$BATS_TEST_TMPDIR/existing.tsv"

	export PNIX_CART_OVERWRITE=1
	run pnix_cart_save "$BATS_TEST_TMPDIR/existing.tsv"
	[ "$status" -eq 0 ]
	grep -qx 'profile:onlyoffice' "$BATS_TEST_TMPDIR/existing.tsv"
}

@test "cart: validate accepts uppercase/special payloads and rejects bare names & legacy TSV" {
	printf 'void:ImageMagick\nvoid:g++\ncommunity:SDL2:d77void\n' >"$BATS_TEST_TMPDIR/good.list"
	run pnix_cart_validate_file "$BATS_TEST_TMPDIR/good.list"
	[ "$status" -eq 0 ]

	printf 'onlyoffice\tsearch\t-\n' >"$BATS_TEST_TMPDIR/bad.list"
	run pnix_cart_validate_file "$BATS_TEST_TMPDIR/bad.list"
	[ "$status" -eq 1 ]
	[[ "$output" == *"invalid cart payload"* ]]

	printf 'tmux\n' >"$BATS_TEST_TMPDIR/bad2.list"
	run pnix_cart_validate_file "$BATS_TEST_TMPDIR/bad2.list"
	[ "$status" -eq 1 ]
}

@test "cart: load copies a validated payload cart" {
	printf 'profile:onlyoffice\n' >"$BATS_TEST_TMPDIR/source.tsv"
	pnix_cart_load "$BATS_TEST_TMPDIR/source.tsv"
	[ "$(pnix_cart_count)" -eq 1 ]
	[ "$(pnix_cart_list)" = "profile:onlyoffice" ]
}

@test "cart: pnix_cart_profile_name extracts profile name" {
	[ "$(pnix_cart_profile_name profile:onlyoffice)" = "onlyoffice" ]
	[ "$(pnix_cart_profile_name onlyoffice)" = "onlyoffice" ]
}

@test "cart: no cart path returns failure" {
	unset PNIX_FLOW_CART_FILE PNIX_CART_FILE
	run pnix_cart_file
	[ "$status" -eq 1 ]
}
