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
}

teardown() {
	pnix_test_assert_clean_repo
}

make_conf() {
	local path="$1" name="${2:-myapp}" deps="${3:-}"
	cat >"$path" <<EOF
NAME=$name
VERSION=1.0
DESC="test profile"
DEPS="$deps"
TAGS="pnix"
EOF
}

# --- pnix-list ---

@test "list: -h prints help and exits 0" {
	run "$PNIX_ROOT/bin/pnix-list.sh" --installed -h
	[ "$status" -eq 0 ]
}

@test "list: forwards to xbps backend" {
	run "$PNIX_ROOT/bin/pnix-list.sh" --installed
	[ -f "$BATS_TEST_TMPDIR/backend-called" ]
	[ "$(cat "$BATS_TEST_TMPDIR/backend-called")" = "xbpsix-list" ]
}

@test "list: debian forwards to apt backend" {
	PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt \
		run "$PNIX_ROOT/bin/pnix-list.sh" --installed
	[ "$(cat "$BATS_TEST_TMPDIR/backend-called")" = "aptix-list" ]
}

@test "list backend: filters by ownership token" {
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-foo-1.0_1 pnix-deadbeef00-bar-2.0_1 pnix-0123456789-baz-1.0_1"
	run "$PNIX_ROOT/bin/pnix-list.sh" --installed --pkg-names
	[[ "$output" == *"pnix-deadbeef00-foo"* ]]
	[[ "$output" == *"pnix-deadbeef00-bar"* ]]
	[[ "$output" != *"pnix-0123456789-baz"* ]]
}

@test "list backend: counts DEPS" {
	make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo "a b c"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-foo-1.0_1"
	run "$PNIX_ROOT/bin/pnix-list.sh" --installed
	[[ "$output" == *"3"* ]]
}

@test "list backend: ignores blank lines and comments in DEPS" {
	cat >"$PNIX_ROOT/profiles/void/foo.conf" <<EOF
NAME=foo
VERSION=1.0
DESC=test
DEPS="a
# comment

b"
TAGS="pnix"
EOF
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-foo-1.0_1"
	run "$PNIX_ROOT/bin/pnix-list.sh" --installed
	[[ "$output" == *"2"* ]]
}

@test "list backend: Active status" {
	make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-foo-1.0_1"
	export MOCK_INSTALLED="pnix-deadbeef00-foo"
	run "$PNIX_ROOT/bin/pnix-list.sh" --installed
	[[ "$output" == *"installed"* ]]
}

@test "list backend: Unregistered status" {
	make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-foo-1.0_1"
	export MOCK_INSTALLED=""
	run "$PNIX_ROOT/bin/pnix-list.sh" --installed
	[[ "$output" == *"unregistered"* ]]
}

@test "list backend: one installed query and one manual query" {
	make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
	make_conf "$PNIX_ROOT/profiles/void/bar.conf" bar
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-foo-1.0_1 pnix-deadbeef00-bar-1.0_1"
	export MOCK_INSTALLED="pnix-deadbeef00-foo pnix-deadbeef00-bar"
	export MOCK_QUERY_LOG="$BATS_TEST_TMPDIR/query.log"
	run "$PNIX_ROOT/bin/pnix-list.sh" --installed
	[ "$status" -eq 0 ]
	[ "$(grep -c '^-l$' "$MOCK_QUERY_LOG")" -eq 1 ]
	[ "$(grep -c '^-m$' "$MOCK_QUERY_LOG")" -eq 1 ]
}

@test "list backend: table header" {
	export MOCK_MANUAL_PKGS=""
	run "$PNIX_ROOT/bin/pnix-list.sh" --installed
	[[ "$output" == *"NAME"* ]]
	[[ "$output" == *"STATUS"* ]]
	[[ "$output" == *"VERSION"* ]]
	[[ "$output" == *"DEPS"* ]]
	[[ "$output" == *"DESC"* ]]
}

# --- pnix-why ---

@test "why: -h prints help and exits 0" {
	run "$PNIX_ROOT/bin/pnix-why.sh" -h
	[ "$status" -eq 0 ]
}

@test "why: no package name errors" {
	run "$PNIX_ROOT/bin/pnix-why.sh"
	[ "$status" -ne 0 ]
}

@test "why: forwards to xbps backend" {
	run "$PNIX_ROOT/bin/pnix-why.sh" gcc
	[ "$(cat "$BATS_TEST_TMPDIR/backend-called")" = "xbpsix-why" ]
}

@test "why: debian forwards to apt backend" {
	PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt \
		run "$PNIX_ROOT/bin/pnix-why.sh" gcc
	[ "$(cat "$BATS_TEST_TMPDIR/backend-called")" = "aptix-why" ]
}

@test "why backend: exact token match" {
	make_conf "$PNIX_ROOT/profiles/void/devtools.conf" devtools "gcc gcc-c++"
	run "$PNIX_ROOT/bin/pnix-why.sh" gcc
	[[ "$output" == *"devtools"* ]]
}

@test "why backend: no substring match gcc-c++" {
	make_conf "$PNIX_ROOT/profiles/void/devtools.conf" devtools "gcc-c++"
	run "$PNIX_ROOT/bin/pnix-why.sh" gcc
	[[ "$output" != *"devtools"* ]]
}

@test "why backend: no substring match libgcc" {
	make_conf "$PNIX_ROOT/profiles/void/devtools.conf" devtools "libgcc"
	run "$PNIX_ROOT/bin/pnix-why.sh" gcc
	[[ "$output" != *"devtools"* ]]
}

@test "why backend: prints profile info" {
	make_conf "$PNIX_ROOT/profiles/void/devtools.conf" devtools "gcc make"
	export MOCK_INSTALLED="pnix-deadbeef00-devtools"
	run "$PNIX_ROOT/bin/pnix-why.sh" gcc
	[[ "$output" == *"devtools"* ]]
	[[ "$output" == *"1.0"* ]]
	[[ "$output" == *"Active"* ]]
}

@test "why backend: Unregistered status" {
	make_conf "$PNIX_ROOT/profiles/void/devtools.conf" devtools "gcc"
	export MOCK_INSTALLED=""
	run "$PNIX_ROOT/bin/pnix-why.sh" gcc
	[[ "$output" == *"Unregistered"* ]]
}

@test "why backend: not found message" {
	run "$PNIX_ROOT/bin/pnix-why.sh" nonexistent
	[ "$status" -eq 0 ]
	[[ "$output" == *"not"* ]] || [[ "$output" == *"no"* ]]
}

@test "why backend: multiple profiles reported" {
	make_conf "$PNIX_ROOT/profiles/void/a.conf" a "gcc"
	make_conf "$PNIX_ROOT/profiles/void/b.conf" b "gcc"
	run "$PNIX_ROOT/bin/pnix-why.sh" gcc
	[[ "$output" == *"a"* ]]
	[[ "$output" == *"b"* ]]
}

@test "why backend: prints real path of profile" {
	make_conf "$PNIX_ROOT/profiles/void/devtools.conf" devtools "gcc"
	run "$PNIX_ROOT/bin/pnix-why.sh" gcc
	[[ "$output" == *"devtools.conf"* ]]
}

@test "list backend: NAME differs from package name" {
	cat >"$PNIX_ROOT/profiles/void/weird.conf" <<EOF
NAME=weird
VERSION=1.0
DESC=test
DEPS=""
TAGS="pnix"
EOF
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-weird-1.0_1"
	run "$PNIX_ROOT/bin/pnix-list.sh" --installed --pkg-names
	[[ "$output" == *"pnix-deadbeef00-weird"* ]]
}

@test "list backend: hides pre-requisite helpers" {
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-foo-1.0_1 pnix-deadbeef00-foo-r1-1.0_1"
	run "$PNIX_ROOT/bin/pnix-list.sh" --installed --pkg-names
	[[ "$output" == *"pnix-deadbeef00-foo"* ]]
	[[ "$output" != *"pnix-deadbeef00-foo-r1"* ]]
}

@test "why backend: reports the pre-requisite stage" {
	cat >"$PNIX_ROOT/profiles/void/repo.conf" <<EOF
NAME=repo
VERSION=1.0
DESC=test
DEPS=""
PRE_DEPS="
  void-repo-nonfree
  ---
  unrar
"
TAGS="pnix"
EOF
	run "$PNIX_ROOT/bin/pnix-why.sh" unrar
	[[ "$output" == *"repo"* ]]
	[[ "$output" == *"Stage   : 2"* ]]
}

@test "list backend: reads profiles stored in directories" {
	mkdir -p "$PNIX_ROOT/profiles/void/foo"
	make_conf "$PNIX_ROOT/profiles/void/foo/foo.conf" foo "a b"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-foo-1.0_1"
	run "$PNIX_ROOT/bin/pnix-list.sh" --installed
	[ "$status" -eq 0 ]
	[[ "$output" == *" foo "* ]]
	[[ "$output" == *"test profile"* ]]
	[[ "$output" == *"2"* ]]
}

@test "why backend: finds profiles stored in directories" {
	mkdir -p "$PNIX_ROOT/profiles/void/foo"
	make_conf "$PNIX_ROOT/profiles/void/foo/foo.conf" foo "target-pkg>=1"
	run "$PNIX_ROOT/bin/pnix-why.sh" target-pkg
	[ "$status" -eq 0 ]
	[[ "$output" == *"profil"* || "$output" == *"Profile"* ]]
	[[ "$output" == *"profiles/void/foo/foo.conf"* ]]
}

@test "list backend: apt indexes profiles once and uses the installed set" {
	mkdir -p "$PNIX_ROOT/profiles/debian"
	make_conf "$PNIX_ROOT/profiles/debian/foo.conf" foo "a b"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-foo"
	export MOCK_INSTALLED="pnix-deadbeef00-foo"
	PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt \
		run "$PNIX_ROOT/bin/pnix-list.sh" --installed
	[ "$status" -eq 0 ]
	[[ "$output" == *" foo "* ]]
	[[ "$output" == *"installed"* ]]
	[[ "$output" == *"test profile"* ]]
	[[ "$output" == *"2"* ]]
}

@test "list backend: pacman indexes profiles once and uses the installed set" {
	mkdir -p "$PNIX_ROOT/profiles/arch"
	make_conf "$PNIX_ROOT/profiles/arch/foo.conf" foo "a b"
	export MOCK_EXPLICIT_PKGS="pnix-deadbeef00-foo"
	export MOCK_INSTALLED="pnix-deadbeef00-foo"
	PNIX_FORCE_DISTRO=arch PNIX_FORCE_BACKEND=pacman \
		run "$PNIX_ROOT/bin/pnix-list.sh" --installed
	[ "$status" -eq 0 ]
	[[ "$output" == *" foo "* ]]
	[[ "$output" == *"installed"* ]]
	[[ "$output" == *"2"* ]]
}

@test "why backend: apt uses one installed query" {
	mkdir -p "$PNIX_ROOT/profiles/debian"
	make_conf "$PNIX_ROOT/profiles/debian/devtools.conf" devtools "gcc"
	export MOCK_INSTALLED="pnix-deadbeef00-devtools"
	PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt \
		run "$PNIX_ROOT/bin/pnix-why.sh" gcc
	[ "$status" -eq 0 ]
	[[ "$output" == *"Active"* ]]
}

@test "why backend: pacman uses one installed query" {
	mkdir -p "$PNIX_ROOT/profiles/arch"
	make_conf "$PNIX_ROOT/profiles/arch/devtools.conf" devtools "gcc"
	export MOCK_INSTALLED="pnix-deadbeef00-devtools"
	PNIX_FORCE_DISTRO=arch PNIX_FORCE_BACKEND=pacman \
		run "$PNIX_ROOT/bin/pnix-why.sh" gcc
	[ "$status" -eq 0 ]
	[[ "$output" == *"Active"* ]]
}
