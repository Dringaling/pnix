#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# apt/pacman init requires a distro template; no built-in xbps fallback.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "init debian: pnix-init fails when the template is missing" {
	rm -rf "$PNIX_ROOT/templates/debian"
	run env PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt \
		"$PNIX_ROOT/bin/pnix-init.sh" -o myapp.conf
	[ "$status" -ne 0 ]
	[ ! -e "$PNIX_ROOT/cached_profiles/debian/myapp" ]
}

@test "init arch: pnix-init fails when the template is missing" {
	rm -rf "$PNIX_ROOT/templates/arch"
	run env PNIX_FORCE_DISTRO=arch PNIX_FORCE_BACKEND=pacman \
		"$PNIX_ROOT/bin/pnix-init.sh" -o myapp.conf
	[ "$status" -ne 0 ]
	[ ! -e "$PNIX_ROOT/cached_profiles/arch/myapp" ]
}

@test "init help: no longer advertises a built-in fallback template" {
	run grep -n 'FALLBACK_TEMPLATE' \
		"$PNIX_ROOT/lang/en/help/drivers/apt/aptix-init.help" \
		"$PNIX_ROOT/lang/en/help/drivers/pacman/pacmanix-init.help"
	[ "$status" -eq 1 ]
}
