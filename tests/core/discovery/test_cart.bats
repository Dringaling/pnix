#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/cart.sh: profile-only cart and session package draft.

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
	export PNIX_FLOW_CART_FILE="$BATS_TEST_TMPDIR/cart.tsv"
	export PNIX_FLOW_DRAFT_FILE="$BATS_TEST_TMPDIR/draft.tsv"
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

@test "cart: add, list, count and dedupe profiles" {
	pnix_cart_add onlyoffice search
	pnix_cart_add onlyoffice search
	pnix_cart_add fcitx5-lotus recommend
	[ "$(pnix_cart_count)" -eq 2 ]
	run pnix_cart_list
	[ "$status" -eq 0 ]
	[ "${#lines[@]}" -eq 2 ]
	[[ "${lines[0]}" == *"onlyoffice"* ]]
}

@test "cart: rejects invalid profile names" {
	run pnix_cart_add "../evil"
	[ "$status" -eq 1 ]
	[[ "$output" == *"Invalid profile name"* ]]
}

@test "cart: remove and clear" {
	pnix_cart_add onlyoffice search
	pnix_cart_add fcitx5-lotus recommend
	pnix_cart_remove onlyoffice
	[ "$(pnix_cart_count)" -eq 1 ]
	pnix_cart_clear
	[ "$(pnix_cart_count)" -eq 0 ]
}

@test "cart: draft accumulates packages and dedupes" {
	pnix_draft_add pkg-a search
	pnix_draft_add pkg-a search
	pnix_draft_add pkg-b search
	[ "$(pnix_draft_count)" -eq 2 ]
	run pnix_draft_list
	[ "$status" -eq 0 ]
	[ "${#lines[@]}" -eq 2 ]
	pnix_draft_remove pkg-a
	[ "$(pnix_draft_count)" -eq 1 ]
	pnix_draft_clear
	[ "$(pnix_draft_count)" -eq 0 ]
}

@test "cart: save writes only profiles, never the draft" {
	pnix_cart_add onlyoffice search
	pnix_draft_add pkg-a search
	run pnix_cart_save "$BATS_TEST_TMPDIR/saved.tsv"
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/saved.tsv" ]
	grep -q '^onlyoffice' "$BATS_TEST_TMPDIR/saved.tsv"
	! grep -q 'pkg-a' "$BATS_TEST_TMPDIR/saved.tsv"
	[ "$(stat -c '%a' "$BATS_TEST_TMPDIR/saved.tsv")" = "600" ]
}

@test "cart: save refuses to overwrite unless allowed" {
	pnix_cart_add onlyoffice search
	printf 'old\n' >"$BATS_TEST_TMPDIR/existing.tsv"
	run pnix_cart_save "$BATS_TEST_TMPDIR/existing.tsv"
	[ "$status" -eq 2 ]
	grep -q '^old$' "$BATS_TEST_TMPDIR/existing.tsv"

	export PNIX_CART_OVERWRITE=1
	run pnix_cart_save "$BATS_TEST_TMPDIR/existing.tsv"
	[ "$status" -eq 0 ]
	grep -q '^onlyoffice' "$BATS_TEST_TMPDIR/existing.tsv"
}

@test "cart: validate rejects wrong columns" {
	printf 'a\tb\n' >"$BATS_TEST_TMPDIR/bad.tsv"
	run pnix_cart_validate_file "$BATS_TEST_TMPDIR/bad.tsv"
	[ "$status" -eq 1 ]
	[[ "$output" == *"expected 3 columns"* ]]
}

@test "cart: load copies a validated cart" {
	printf 'onlyoffice\tsearch\t-\n' >"$BATS_TEST_TMPDIR/source.tsv"
	pnix_cart_load "$BATS_TEST_TMPDIR/source.tsv"
	[ "$(pnix_cart_count)" -eq 1 ]
	[ "$(pnix_cart_list | cut -f1)" = "onlyoffice" ]
}

@test "cart: no cart path returns failure" {
	unset PNIX_FLOW_CART_FILE PNIX_CART_FILE
	run pnix_cart_file
	[ "$status" -eq 1 ]
}
