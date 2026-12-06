#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Focused backend tests: DEPS/PRE_DEPS normalization and generated flags.
# Drivers are invoked directly with mocks; no end-to-end flow is exercised.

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

make_conf() {
	local path="$1"
	cat >"$path" <<EOF
NAME=app
VERSION="1.0"
DESC="demo desc"
DEPS="
  foo
  bar>=2.0
  # comment
  baz
"
TAGS="pnix metapackage"
LICENSE="MPL-2.0"
EOF
}

run_xbps() {
	run env PNIX_FORCE_DISTRO=void PNIX_FORCE_BACKEND=xbps \
		"$PNIX_ROOT/drivers/xbps/xbpsix-install.sh" "$1"
}

run_apt() {
	run env PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt \
		"$PNIX_ROOT/drivers/apt/aptix-install.sh" "$1"
}

run_pacman() {
	run env PNIX_FORCE_DISTRO=arch PNIX_FORCE_BACKEND=pacman \
		"$PNIX_ROOT/drivers/pacman/pacmanix-install.sh" "$1"
}

# --- xbps ---------------------------------------------------------------------

@test "xbps: DEPS normalization and generated flags" {
	make_conf "$WORK/app.conf"
	run_xbps "$WORK/app.conf"
	[ "$status" -eq 0 ]
	local args="$BATS_TEST_TMPDIR/backend-args"
	grep -q -- '-n pnix-deadbeef00-app-1.0.1700000000_1' "$args"
	grep -q -- '-s demo desc' "$args"
	grep -q -- '-D foo>=0 bar>=2.0 baz>=0' "$args"
	grep -q -- '-t pnix metapackage pnix-deadbeef00' "$args"
	grep -q -- '-l MPL-2.0' "$args"
}

@test "xbps: PRE_DEPS stages normalize and install first" {
	cat >"$WORK/app.conf" <<EOF
NAME=app
VERSION="1.0"
DESC="demo desc"
DEPS="main-dep"
PRE_DEPS="
  repo-a
  ---
  repo-b>=2.0
"
TAGS="pnix"
EOF
	run_xbps "$WORK/app.conf"
	[ "$status" -eq 0 ]
	local args="$BATS_TEST_TMPDIR/backend-args" r1 r2 main
	grep -q -- '-n pnix-deadbeef00-app-r1-1.0.1700000000_1' "$args"
	grep -q -- '-D repo-a>=0' "$args"
	grep -q -- '-D repo-b>=2.0' "$args"
	r1=$(grep -n 'xbps-install .* pnix-deadbeef00-app-r1$' "$args" | cut -d: -f1)
	r2=$(grep -n 'xbps-install .* pnix-deadbeef00-app-r2$' "$args" | cut -d: -f1)
	main=$(grep -n 'xbps-install .* pnix-deadbeef00-app$' "$args" | cut -d: -f1)
	[ -n "$r1" ] && [ -n "$r2" ] && [ -n "$main" ]
	[ "$r1" -lt "$r2" ]
	[ "$r2" -lt "$main" ]
}

# --- apt ----------------------------------------------------------------------

@test "apt: control normalizes DEPS to commas and has no License field" {
	make_conf "$WORK/app.conf"
	run_apt "$WORK/app.conf"
	[ "$status" -eq 0 ]
	local control="$BATS_TEST_TMPDIR/apt-control.pnix-deadbeef00-app"
	[ -f "$control" ]
	grep -q '^Package: pnix-deadbeef00-app$' "$control"
	grep -q '^Version: 1.0.1700000000$' "$control"
	grep -q '^Depends: foo,bar>=2.0,baz$' "$control"
	grep -q '^Section: pnix-deadbeef00$' "$control"
	! grep -q '^License:' "$control"
	grep -q 'apt-get install -y .*pnix-deadbeef00-app_1.0.1700000000_all.deb' \
		"$BATS_TEST_TMPDIR/backend-args"
}

@test "apt: PRE_DEPS stages produce their own control files and install first" {
	cat >"$WORK/app.conf" <<EOF
NAME=app
VERSION="1.0"
DESC="demo desc"
DEPS="main-dep"
PRE_DEPS="
  repo-a
  ---
  repo-b>=2.0
"
TAGS="pnix"
EOF
	run_apt "$WORK/app.conf"
	[ "$status" -eq 0 ]
	local base="$BATS_TEST_TMPDIR" args="$BATS_TEST_TMPDIR/backend-args" r1 r2 main
	[ -f "$base/apt-control.pnix-deadbeef00-app-r1" ]
	[ -f "$base/apt-control.pnix-deadbeef00-app-r2" ]
	[ -f "$base/apt-control.pnix-deadbeef00-app" ]
	grep -q '^Depends: repo-a$' "$base/apt-control.pnix-deadbeef00-app-r1"
	grep -q '^Depends: repo-b>=2.0$' "$base/apt-control.pnix-deadbeef00-app-r2"
	grep -q '^Depends: main-dep$' "$base/apt-control.pnix-deadbeef00-app"
	r1=$(grep -n 'apt-get install -y .*pnix-deadbeef00-app-r1_1.0.1700000000_all.deb' "$args" | cut -d: -f1)
	r2=$(grep -n 'apt-get install -y .*pnix-deadbeef00-app-r2_1.0.1700000000_all.deb' "$args" | cut -d: -f1)
	main=$(grep -n 'apt-get install -y .*pnix-deadbeef00-app_1.0.1700000000_all.deb' "$args" | cut -d: -f1)
	[ -n "$r1" ] && [ -n "$r2" ] && [ -n "$main" ]
	[ "$r1" -lt "$r2" ]
	[ "$r2" -lt "$main" ]
}

# --- pacman -------------------------------------------------------------------

@test "pacman: PKGBUILD normalizes DEPS and writes metadata" {
	make_conf "$WORK/app.conf"
	run_pacman "$WORK/app.conf"
	[ "$status" -eq 0 ]
	local pkgbuild="$BATS_TEST_TMPDIR/PKGBUILD.pnix-deadbeef00-app"
	[ -f "$pkgbuild" ]
	grep -q '^pkgname=pnix-deadbeef00-app$' "$pkgbuild"
	grep -q '^pkgver=1.0.1700000000$' "$pkgbuild"
	grep -q '^depends=(foo bar>=2.0 baz)$' "$pkgbuild"
	grep -q "^license=('MPL-2.0')$" "$pkgbuild"
	grep -q "^groups=('pnix-deadbeef00')$" "$pkgbuild"
	grep -q 'pacman -U --noconfirm .*pnix-deadbeef00-app-1.0.1700000000-1-any.pkg.tar.zst' \
		"$BATS_TEST_TMPDIR/backend-args"
}

@test "pacman: PRE_DEPS stages normalize and install first" {
	cat >"$WORK/app.conf" <<EOF
NAME=app
VERSION="1.0"
DESC="demo desc"
DEPS="main-dep"
PRE_DEPS="
  repo-a
  ---
  repo-b>=2.0
"
TAGS="pnix"
EOF
	run_pacman "$WORK/app.conf"
	[ "$status" -eq 0 ]
	local base="$BATS_TEST_TMPDIR" args="$BATS_TEST_TMPDIR/backend-args" r1 r2 main
	grep -q '^depends=(repo-a)$' "$base/PKGBUILD.pnix-deadbeef00-app-r1"
	grep -q '^depends=(repo-b>=2.0)$' "$base/PKGBUILD.pnix-deadbeef00-app-r2"
	grep -q '^depends=(main-dep)$' "$base/PKGBUILD.pnix-deadbeef00-app"
	r1=$(grep -n 'pacman -U --noconfirm .*pnix-deadbeef00-app-r1-1.0.1700000000-1-any.pkg.tar.zst' "$args" | cut -d: -f1)
	r2=$(grep -n 'pacman -U --noconfirm .*pnix-deadbeef00-app-r2-1.0.1700000000-1-any.pkg.tar.zst' "$args" | cut -d: -f1)
	main=$(grep -n 'pacman -U --noconfirm .*pnix-deadbeef00-app-1.0.1700000000-1-any.pkg.tar.zst' "$args" | cut -d: -f1)
	[ -n "$r1" ] && [ -n "$r2" ] && [ -n "$main" ]
	[ "$r1" -lt "$r2" ]
	[ "$r2" -lt "$main" ]
}

@test "apt: unchanged profile is skipped on the second run" {
	make_conf "$WORK/app.conf"
	run_apt "$WORK/app.conf"
	[ "$status" -eq 0 ]
	local before
	before="$(grep -c '^\(equivs-build\|apt-get install\)' "$BATS_TEST_TMPDIR/backend-args")"
	export MOCK_PKG_VERSION="1.0.1700000000"
	run_apt "$WORK/app.conf"
	[ "$status" -eq 0 ]
	[[ "$output" == *"up to date"* ]]
	[ "$(grep -c '^\(equivs-build\|apt-get install\)' "$BATS_TEST_TMPDIR/backend-args")" -eq "$before" ]
}

@test "pacman: unchanged profile is skipped on the second run" {
	make_conf "$WORK/app.conf"
	run_pacman "$WORK/app.conf"
	[ "$status" -eq 0 ]
	local before
	before="$(grep -c '^\(makepkg\|pacman -U\)' "$BATS_TEST_TMPDIR/backend-args")"
	export MOCK_PKG_INSTALLED=1 MOCK_PKG_VERSION="1.0.1700000000"
	run_pacman "$WORK/app.conf"
	[ "$status" -eq 0 ]
	[[ "$output" == *"up to date"* ]]
	[ "$(grep -c '^\(makepkg\|pacman -U\)' "$BATS_TEST_TMPDIR/backend-args")" -eq "$before" ]
}

@test "backend drivers: --no-hooks is consumed, not forwarded" {
	make_conf "$WORK/app.conf"
	run env PNIX_FORCE_DISTRO=void PNIX_FORCE_BACKEND=xbps \
		"$PNIX_ROOT/drivers/xbps/xbpsix-install.sh" --no-hooks "$WORK/app.conf"
	[ "$status" -eq 0 ]
	! grep -q -- '--no-hooks' "$BATS_TEST_TMPDIR/backend-args"

	rm -f "$BATS_TEST_TMPDIR/backend-args"
	run env PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt \
		"$PNIX_ROOT/drivers/apt/aptix-install.sh" --no-hooks "$WORK/app.conf"
	[ "$status" -eq 0 ]
	! grep -q -- '--no-hooks' "$BATS_TEST_TMPDIR/backend-args"

	rm -f "$BATS_TEST_TMPDIR/backend-args"
	run env PNIX_FORCE_DISTRO=arch PNIX_FORCE_BACKEND=pacman \
		"$PNIX_ROOT/drivers/pacman/pacmanix-install.sh" --no-hooks "$WORK/app.conf"
	[ "$status" -eq 0 ]
	! grep -q -- '--no-hooks' "$BATS_TEST_TMPDIR/backend-args"
}
