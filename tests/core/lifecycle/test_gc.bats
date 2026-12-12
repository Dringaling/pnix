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
	local path="$1" name="${2:-myapp}"
	cat >"$path" <<EOF
NAME="$name"
VERSION="1.0"
DESC="test profile"
DEPS=""
TAGS="pnix"
EOF
}

@test "gc: -h prints help and exits 0" {
	run "$PNIX_ROOT/bin/pnix-gc.sh" -h
	[ "$status" -eq 0 ]
}

@test "gc: broken symlink removed" {
	ln -s "$BATS_TEST_TMPDIR/nonexistent" "$PNIX_ROOT/profiles/void/broken.conf"
	run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ ! -L "$PNIX_ROOT/profiles/void/broken.conf" ]
}

@test "gc: --dry-run keeps broken symlink" {
	ln -s "$BATS_TEST_TMPDIR/nonexistent" "$PNIX_ROOT/profiles/void/broken.conf"
	run "$PNIX_ROOT/bin/pnix-gc.sh" --dry-run
	[ -L "$PNIX_ROOT/profiles/void/broken.conf" ]
}

@test "gc: ACTIVE_PACKAGES built from valid .conf" {
	make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
	make_conf "$PNIX_ROOT/profiles/void/bar.conf" bar
	run "$PNIX_ROOT/bin/pnix-gc.sh"
	grep -q 'pnix-deadbeef00-foo' "$BATS_TEST_TMPDIR/backend-args"
	grep -q 'pnix-deadbeef00-bar' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc: .conf missing NAME skipped" {
	echo "VERSION=1.0" >"$PNIX_ROOT/profiles/void/bad.conf"
	make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
	run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]
}

@test "gc: --active-list passed to backend" {
	make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
	run "$PNIX_ROOT/bin/pnix-gc.sh"
	grep -q -- '--active-list' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc: --dry-run forwarded to backend" {
	run "$PNIX_ROOT/bin/pnix-gc.sh" --dry-run
	grep -q -- '--dry-run' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc: -u removes unused files" {
	touch "$PNIX_ROOT/unused/void/a.conf" "$PNIX_ROOT/unused/void/b.conf"
	run "$PNIX_ROOT/bin/pnix-gc.sh" -u
	[ -z "$(ls -A "$PNIX_ROOT/unused/void")" ]
}

@test "gc: --dry-run -u keeps unused files" {
	touch "$PNIX_ROOT/unused/void/a.conf"
	run "$PNIX_ROOT/bin/pnix-gc.sh" --dry-run -u
	[ -f "$PNIX_ROOT/unused/void/a.conf" ]
}

@test "gc: --dry-run -u lists files that would be removed" {
	touch "$PNIX_ROOT/unused/void/a.conf"
	run "$PNIX_ROOT/bin/pnix-gc.sh" --dry-run -u
	[[ "$output" == *"a.conf"* ]]
}

@test "gc: --active-list contains only valid names" {
	make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
	echo "VERSION=1.0" >"$PNIX_ROOT/profiles/void/bad.conf"
	run "$PNIX_ROOT/bin/pnix-gc.sh"
	local list
	list=$(grep -o -- '--active-list=[^ ]*' "$BATS_TEST_TMPDIR/backend-args" | head -1)
	[[ "$list" == *"pnix-deadbeef00-foo"* ]]
	[[ "$list" != *"bad"* ]]
}

@test "gc backend: orphan metapackage removed" {
	make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-foo-1.0_1 pnix-deadbeef00-bar-2.0_1 pnix-deadbeef00-baz-3.0_1"
	run "$PNIX_ROOT/bin/pnix-gc.sh" -y
	grep -q 'pnix-deadbeef00-baz' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc backend: --dry-run does not remove" {
	make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-foo-1.0_1 pnix-deadbeef00-baz-3.0_1"
	run "$PNIX_ROOT/bin/pnix-gc.sh" --dry-run
	! grep -q 'xbps-remove' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc backend: foreign token is skipped with a warning" {
	make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
	export MOCK_MANUAL_PKGS="pnix-0123456789-foo-1.0_1"
	run "$PNIX_ROOT/bin/pnix-gc.sh"
	! grep -q 'pnix-0123456789-foo' "$BATS_TEST_TMPDIR/backend-args"
	[[ "$output" == *"other token"* || "$output" == *"thuộc token khác"* ]]
}

@test "gc backend: --force -y removes unmanaged same-UID foreign tokens and protects active desires" {
	make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
	mkdir -p "$PNIX_PKG_META_DIR"
	printf 'SCHEMA=1\nPKG_NAME=pnix-0123456789-foo\nPROFILE=foo\nTOKEN=0123456789\nOWNER_UID=%s\nOWNER_USER=tester\n' \
		"$(id -u)" >"$PNIX_PKG_META_DIR/pnix-0123456789-foo.meta"
	printf 'SCHEMA=1\nPKG_NAME=pnix-0123456789-bar\nPROFILE=bar\nTOKEN=0123456789\nOWNER_UID=%s\nOWNER_USER=tester\n' \
		"$(id -u)" >"$PNIX_PKG_META_DIR/pnix-0123456789-bar.meta"
	export MOCK_INSTALLED="pnix-0123456789-foo pnix-0123456789-bar"
	export MOCK_MANUAL_PKGS="pnix-0123456789-foo-1.0_1 pnix-0123456789-bar-1.0_1"
	run "$PNIX_ROOT/bin/pnix-gc.sh" --force -y
	[ "$status" -eq 0 ]
	grep -q 'xbps-remove -y pnix-0123456789-bar' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-0123456789-foo' "$BATS_TEST_TMPDIR/backend-args"

	# Once current token A/F (pnix-deadbeef00-foo) replaces it, old foo becomes eligible for --force -y.
	: >"$BATS_TEST_TMPDIR/backend-args"
	export MOCK_INSTALLED="pnix-deadbeef00-foo pnix-0123456789-foo"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-foo-1.0_1 pnix-0123456789-foo-1.0_1"
	run "$PNIX_ROOT/bin/pnix-gc.sh" --force -y
	[ "$status" -eq 0 ]
	grep -q 'xbps-remove -y pnix-0123456789-foo' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc: --force forwarded to backend" {
	run "$PNIX_ROOT/bin/pnix-gc.sh" --force
	grep -q -- '--force' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc backend: orphans cleaned" {
	export MOCK_ORPHANS="orphan1 orphan2"
	run "$PNIX_ROOT/bin/pnix-gc.sh"
	grep -q 'xbps-remove' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc backend: --dry-run skips orphan cleanup" {
	export MOCK_ORPHANS="orphan1"
	run "$PNIX_ROOT/bin/pnix-gc.sh" --dry-run
	! grep -q 'xbps-remove -yoO' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc backend: pre-requisite helpers follow their parent" {
	make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-foo-1.0_1 pnix-deadbeef00-foo-r1-1.0_1"
	run "$PNIX_ROOT/bin/pnix-gc.sh"
	! grep -q 'pnix-deadbeef00-foo-r1' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc backend: helpers removed when the parent profile is gone" {
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-foo-r1-1.0_1 pnix-deadbeef00-ghost-r2-1.0_1"
	run "$PNIX_ROOT/bin/pnix-gc.sh" -y
	grep -q 'pnix-deadbeef00-foo-r1' "$BATS_TEST_TMPDIR/backend-args"
	grep -q 'pnix-deadbeef00-ghost-r2' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc: real profile entry normalized into a cached profile directory" {
	make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
	run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]
	[ -f "$PNIX_ROOT/cached_profiles/void/foo/foo.conf" ]
	[ -L "$PNIX_ROOT/profiles/void/foo" ]
	[ ! -e "$PNIX_ROOT/profiles/void/foo.conf" ]
	grep -q '^NAME="foo"' "$PNIX_ROOT/cached_profiles/void/foo/foo.conf"
}

@test "gc: --dry-run does not normalize real profile entries" {
	make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
	run "$PNIX_ROOT/bin/pnix-gc.sh" --dry-run
	[ -f "$PNIX_ROOT/profiles/void/foo.conf" ]
	[ ! -L "$PNIX_ROOT/profiles/void/foo.conf" ]
	[ ! -e "$PNIX_ROOT/cached_profiles/void/foo.conf" ]
}

@test "gc: real profile entry skipped when cached entry exists" {
	make_conf "$PNIX_ROOT/profiles/void/foo.conf" fromprofiles
	mkdir -p "$PNIX_ROOT/cached_profiles/void/foo"
	make_conf "$PNIX_ROOT/cached_profiles/void/foo/foo.conf" fromcache
	run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]
	[ -f "$PNIX_ROOT/profiles/void/foo.conf" ]
	[ ! -L "$PNIX_ROOT/profiles/void/foo.conf" ]
	grep -q '^NAME="fromcache"' "$PNIX_ROOT/cached_profiles/void/foo/foo.conf"
}

@test "gc backend: drops build records of removed packages only" {
	make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-foo-1.0_1 pnix-deadbeef00-baz-3.0_1"
	cat >"$PNIX_ROOT/.pnix.state" <<STATE
PNIX_TOKEN=deadbeef00
BUILD pnix-deadbeef00-foo aaa 1.0
BUILD pnix-deadbeef00-baz bbb 3.0
STATE
	run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]
	! grep -q 'BUILD pnix-deadbeef00-baz ' "$PNIX_ROOT/.pnix.state"
	grep -q 'BUILD pnix-deadbeef00-foo ' "$PNIX_ROOT/.pnix.state"
	grep -q '^PNIX_TOKEN=deadbeef00$' "$PNIX_ROOT/.pnix.state"
}

@test "gc backend: --dry-run keeps build records" {
	make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-foo-1.0_1 pnix-deadbeef00-baz-3.0_1"
	cat >"$PNIX_ROOT/.pnix.state" <<STATE
PNIX_TOKEN=deadbeef00
BUILD pnix-deadbeef00-baz bbb 3.0
STATE
	run "$PNIX_ROOT/bin/pnix-gc.sh" --dry-run
	[ "$status" -eq 0 ]
	grep -q 'BUILD pnix-deadbeef00-baz ' "$PNIX_ROOT/.pnix.state"
}

@test "gc backend: directory profiles count as active" {
	mkdir -p "$PNIX_ROOT/profiles/void/foo"
	make_conf "$PNIX_ROOT/profiles/void/foo/foo.conf" foo
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-foo-1.0_1 pnix-deadbeef00-baz-3.0_1"
	run "$PNIX_ROOT/bin/pnix-gc.sh" -y
	[ "$status" -eq 0 ]
	! grep -q 'xbps-remove -y pnix-deadbeef00-foo' "$BATS_TEST_TMPDIR/backend-args"
	grep -q 'xbps-remove -y pnix-deadbeef00-baz' "$BATS_TEST_TMPDIR/backend-args"
}
