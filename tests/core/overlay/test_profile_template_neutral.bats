#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Profile templates and fallback are backend-neutral; drivers apply ARCH.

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

create_profile() {
	local distro="$1" backend="$2"
	run env PNIX_FORCE_DISTRO="$distro" PNIX_FORCE_BACKEND="$backend" \
		"$PNIX_ROOT/bin/pnix-create-profile.sh" myapp foo --tags cli --no-install
	[ "$status" -eq 0 ]
}

@test "profile fallback on debian omits xbps-only fields" {
	rm -rf "$PNIX_ROOT/templates/debian"
	create_profile debian apt
	local conf="$PNIX_ROOT/cached_profiles/debian/myapp/myapp.conf"
	[ -f "$conf" ]
	! grep -q '^ARCH=' "$conf"
	! grep -q '^BUILT_WITH=' "$conf"
	! grep -q '^COMPRESSION=' "$conf"
}

@test "profile fallback on arch omits xbps-only fields" {
	rm -rf "$PNIX_ROOT/templates/arch"
	create_profile arch pacman
	local conf="$PNIX_ROOT/cached_profiles/arch/myapp/myapp.conf"
	[ -f "$conf" ]
	! grep -q '^ARCH=' "$conf"
	! grep -q '^BUILT_WITH=' "$conf"
	! grep -q '^COMPRESSION=' "$conf"
}

@test "debian template sets ARCH=all" {
	create_profile debian apt
	local conf="$PNIX_ROOT/cached_profiles/debian/myapp/myapp.conf"
	grep -q '^ARCH="all"' "$conf"
}

@test "arch template sets ARCH=any" {
	create_profile arch pacman
	local conf="$PNIX_ROOT/cached_profiles/arch/myapp/myapp.conf"
	grep -q '^ARCH="any"' "$conf"
}

@test "void template keeps ARCH=noarch" {
	create_profile void xbps
	local conf="$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf"
	grep -q '^ARCH="noarch"' "$conf"
}

@test "debian build uses Architecture: all" {
	rm -rf "$PNIX_ROOT/templates/debian"
	create_profile debian apt
	local conf="$PNIX_ROOT/cached_profiles/debian/myapp/myapp.conf"
	run env PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt \
		"$PNIX_ROOT/drivers/apt/aptix-install.sh" "$conf"
	[ "$status" -eq 0 ]
	local control="$BATS_TEST_TMPDIR/apt-control.pnix-deadbeef00-myapp"
	[ -f "$control" ]
	grep -q '^Architecture: all$' "$control"
	! grep -q '^Architecture: noarch$' "$control"
}

@test "arch build uses arch=('any')" {
	rm -rf "$PNIX_ROOT/templates/arch"
	create_profile arch pacman
	local conf="$PNIX_ROOT/cached_profiles/arch/myapp/myapp.conf"
	run env PNIX_FORCE_DISTRO=arch PNIX_FORCE_BACKEND=pacman \
		"$PNIX_ROOT/drivers/pacman/pacmanix-install.sh" "$conf"
	[ "$status" -eq 0 ]
	local pkgbuild="$BATS_TEST_TMPDIR/PKGBUILD.pnix-deadbeef00-myapp"
	[ -f "$pkgbuild" ]
	grep -q "^arch=('any')$" "$pkgbuild"
	! grep -q "noarch" "$pkgbuild"
}
