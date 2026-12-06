#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# GC dry-run messages come from the language catalogues.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-foo-1.0_1 pnix-deadbeef00-baz-3.0_1"
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "gc dry-run: orphan dependency note is English by default" {
	export PNIX_LANG=en
	run "$PNIX_ROOT/bin/pnix-gc.sh" --dry-run
	[ "$status" -eq 0 ]
	[[ "$output" == *"exclusive dependencies will also appear in this orphan list"* ]]
}

@test "gc dry-run: orphan dependency note is localized" {
	export PNIX_LANG=vi
	run "$PNIX_ROOT/bin/pnix-gc.sh" --dry-run
	[ "$status" -eq 0 ]
	[[ "$output" == *"các dependency độc quyền của chúng sẽ xuất hiện thêm"* ]]
}
