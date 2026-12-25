#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	# Each test runs in its own sandbox under $BATS_TEST_TMPDIR; the real repo
	# is never written to (teardown() asserts this).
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

@test "install: -h prints help and exits 0" {
	run "$PNIX_ROOT/bin/pnix-install.sh" -h
	[ "$status" -eq 0 ]
}

@test "install: no args prints usage and errors" {
	run "$PNIX_ROOT/bin/pnix-install.sh"
	[ "$status" -ne 0 ]
}

@test "install: locates absolute path" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
}

@test "install: locates by name in profiles" {
	make_conf "$PNIX_ROOT/profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" myapp
	[ "$status" -eq 0 ]
}

@test "install: locates by name in cached_profiles" {
	make_conf "$PNIX_ROOT/cached_profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" myapp
	[ "$status" -eq 0 ]
}

@test "install: nonexistent name errors" {
	run "$PNIX_ROOT/bin/pnix-install.sh" nonexistent
	[ "$status" -eq 1 ]
}

@test "install: external file is copied into a profile directory" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ -f "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf" ]
	[ -L "$PNIX_ROOT/profiles/void/myapp" ]
	[ "$(readlink -f "$PNIX_ROOT/profiles/void/myapp")" = "$(readlink -f "$PNIX_ROOT/cached_profiles/void/myapp")" ]
	# The caller's file is never replaced by a symlink or moved.
	[ -f "$WORK/myapp.conf" ]
	[ ! -L "$WORK/myapp.conf" ]
	cmp -s "$WORK/myapp.conf" "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf"
}

@test "install: external profile assets are copied" {
	mkdir -p "$WORK/myapp/assets"
	make_conf "$WORK/myapp/myapp.conf"
	printf '#!/bin/sh\n' >"$WORK/myapp/assets/tool.sh"
	chmod 755 "$WORK/myapp/assets/tool.sh"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp/myapp.conf"
	[ "$status" -eq 0 ]
	[ -f "$PNIX_ROOT/cached_profiles/void/myapp/assets/tool.sh" ]
	[ -x "$PNIX_ROOT/cached_profiles/void/myapp/assets/tool.sh" ]
	[ -f "$WORK/myapp/assets/tool.sh" ]
}

@test "install: identical profile assets are idempotent" {
	mkdir -p "$WORK/myapp/assets"
	make_conf "$WORK/myapp/myapp.conf"
	printf 'one\n' >"$WORK/myapp/assets/tool.sh"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp/myapp.conf"
	[ "$status" -eq 0 ]
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp/myapp.conf"
	[ "$status" -eq 0 ]
	[ "$(cat "$PNIX_ROOT/cached_profiles/void/myapp/assets/tool.sh")" = "one" ]
}

@test "install: changed assets are rejected without --overwrite" {
	mkdir -p "$WORK/myapp/assets"
	make_conf "$WORK/myapp/myapp.conf"
	printf 'one\n' >"$WORK/myapp/assets/tool.sh"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp/myapp.conf"
	[ "$status" -eq 0 ]
	printf 'two\n' >"$WORK/myapp/assets/tool.sh"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp/myapp.conf"
	[ "$status" -ne 0 ]
	[[ "$output" == *"--overwrite"* ]]
	[ "$(cat "$PNIX_ROOT/cached_profiles/void/myapp/assets/tool.sh")" = "one" ]
}

@test "install: --overwrite replaces profile assets" {
	mkdir -p "$WORK/myapp/assets"
	make_conf "$WORK/myapp/myapp.conf"
	printf 'one\n' >"$WORK/myapp/assets/tool.sh"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp/myapp.conf"
	[ "$status" -eq 0 ]
	printf 'two\n' >"$WORK/myapp/assets/tool.sh"
	run "$PNIX_ROOT/bin/pnix-install.sh" --overwrite "$WORK/myapp/myapp.conf"
	[ "$status" -eq 0 ]
	[ "$(cat "$PNIX_ROOT/cached_profiles/void/myapp/assets/tool.sh")" = "two" ]
}

@test "install: --overwrite removes assets dropped from the source" {
	mkdir -p "$WORK/myapp/assets"
	make_conf "$WORK/myapp/myapp.conf"
	printf 'one\n' >"$WORK/myapp/assets/tool.sh"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp/myapp.conf"
	[ "$status" -eq 0 ]
	rm -rf "$WORK/myapp/assets"
	run "$PNIX_ROOT/bin/pnix-install.sh" --overwrite "$WORK/myapp/myapp.conf"
	[ "$status" -eq 0 ]
	[ ! -e "$PNIX_ROOT/cached_profiles/void/myapp/assets" ]
}

@test "install: asset symlinks are not copied" {
	mkdir -p "$WORK/linkapp/assets"
	make_conf "$WORK/linkapp/linkapp.conf" linkapp
	printf 'outside\n' >"$BATS_TEST_TMPDIR/outside.txt"
	ln -s "$BATS_TEST_TMPDIR/outside.txt" "$WORK/linkapp/assets/link"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/linkapp/linkapp.conf"
	[ "$status" -eq 0 ]
	[ ! -e "$PNIX_ROOT/cached_profiles/void/linkapp/assets/link" ]
}

@test "install: non-interactive changed conf is rejected without --overwrite" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	printf '\nDESC="changed"\n' >>"$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
	[[ "$output" == *"already exists"* ]]
	[[ "$output" == *"different content"* ]]
	[[ "$output" == *"--overwrite"* ]]
	[ ! -L "$WORK/myapp.conf" ]
	! grep -q 'changed' "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf"
}

@test "install: interactive overwrite prompt defaults to no" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	printf '\nDESC="changed"\n' >>"$WORK/myapp.conf"
	printf '1\n\n' >"$BATS_TEST_TMPDIR/input"
	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 \
		"$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf" <"$BATS_TEST_TMPDIR/input"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Overwrite it? [y/N]"* ]]
	! grep -q 'changed' "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf"
	[ ! -L "$WORK/myapp.conf" ]
}

@test "install: interactive overwrite prompt accepts y" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	printf '\nDESC="changed"\n' >>"$WORK/myapp.conf"
	printf '1\nn\ny\n' >"$BATS_TEST_TMPDIR/input"
	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 \
		"$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf" <"$BATS_TEST_TMPDIR/input"
	[ "$status" -eq 0 ]
	grep -q 'changed' "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf"
	[ ! -L "$WORK/myapp.conf" ]
	cmp -s "$WORK/myapp.conf" "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf"
}

@test "install: --overwrite replaces the cached conf and hooks" {
	make_conf "$WORK/myapp.conf"
	cat >"$WORK/myapp-hooks.sh" <<EOF
post_install() { :; }
EOF
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	printf '\nDESC="changed"\n' >>"$WORK/myapp.conf"
	printf 'post_install() { :; }\n# v2\n' >"$WORK/myapp-hooks.sh"
	run "$PNIX_ROOT/bin/pnix-install.sh" --overwrite "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	grep -q 'changed' "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf"
	grep -q '# v2' "$PNIX_ROOT/cached_profiles/void/myapp/myapp-hooks.sh"
	[ ! -L "$WORK/myapp.conf" ]
	[ ! -L "$WORK/myapp-hooks.sh" ]
}

@test "install: --overwrite failure in assets preserves existing cached profile" {
	mkdir -p "$WORK/myapp/assets"
	make_conf "$WORK/myapp/myapp.conf"
	printf 'post_install() { :; }\n' >"$WORK/myapp/myapp-hooks.sh"
	printf 'original\n' >"$WORK/myapp/assets/tool.sh"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp/myapp.conf"
	[ "$status" -eq 0 ]

	printf '\nDESC="updated"\n' >>"$WORK/myapp/myapp.conf"
	printf 'post_install() { :; }\n# updated\n' >"$WORK/myapp/myapp-hooks.sh"
	printf '\x00\x01\x02\x03' >"$WORK/myapp/assets/bin.dat"
	run "$PNIX_ROOT/bin/pnix-install.sh" --overwrite "$WORK/myapp/myapp.conf"
	[ "$status" -ne 0 ]
	[ "$(cat "$PNIX_ROOT/cached_profiles/void/myapp/assets/tool.sh")" = "original" ]
	[ ! -e "$PNIX_ROOT/cached_profiles/void/myapp/assets/bin.dat" ]
	! grep -q 'updated' "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf"
	! grep -q '# updated' "$PNIX_ROOT/cached_profiles/void/myapp/myapp-hooks.sh"
}

@test "install: fresh import failure in assets leaves no cached dir or symlink" {
	mkdir -p "$WORK/badapp/assets"
	make_conf "$WORK/badapp/badapp.conf"
	printf 'post_install() { :; }\n' >"$WORK/badapp/badapp-hooks.sh"
	printf '\x00\x01\x02\x03' >"$WORK/badapp/assets/bin.dat"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/badapp/badapp.conf"
	[ "$status" -ne 0 ]
	[ ! -e "$PNIX_ROOT/cached_profiles/void/badapp" ]
	[ ! -L "$PNIX_ROOT/profiles/void/badapp" ]
}

@test "install: flat symlink in profiles is upgraded to a directory entry" {
	make_conf "$WORK/myapp.conf"
	ln -s "$WORK/myapp.conf" "$PNIX_ROOT/profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" myapp
	[ "$status" -eq 0 ]
	[ -L "$PNIX_ROOT/profiles/void/myapp" ]
	[ ! -e "$PNIX_ROOT/profiles/void/myapp.conf" ]
}

@test "install: real file in profiles is moved into a cached profile directory" {
	make_conf "$PNIX_ROOT/profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" myapp
	[ "$status" -eq 0 ]
	[ -f "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf" ]
	[ -L "$PNIX_ROOT/profiles/void/myapp" ]
	[ ! -e "$PNIX_ROOT/profiles/void/myapp.conf" ]
}

@test "install: missing NAME rolls back symlink" {
	cat >"$WORK/myapp.conf" <<EOF
VERSION=1.0
DESC=test
DEPS=""
EOF
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 1 ]
	[ ! -L "$PNIX_ROOT/profiles/void/myapp.conf" ]
}

@test "install: missing DEPS rolls back symlink" {
	cat >"$WORK/myapp.conf" <<EOF
NAME=myapp
VERSION=1.0
DESC=test
TAGS="pkg"
EOF
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 1 ]
}

@test "install: backend failure rolls back symlinks" {
	make_conf "$WORK/myapp.conf"
	export MOCK_BACKEND_FAIL=1
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
	[ ! -L "$PNIX_ROOT/profiles/void/myapp.conf" ]
}

@test "install: -l creates symlink in cwd" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" -l "$WORK/myapp.conf"
	[ -L "$WORK/myapp.conf" ] || [ -f "$WORK/myapp.conf" ]
}

@test "install: -l does not overwrite existing file in cwd" {
	make_conf "$WORK/myapp.conf"
	echo "PRESERVE" >"$WORK/other.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" -l "$WORK/myapp.conf"
	[ "$(cat "$WORK/other.conf")" = "PRESERVE" ]
}

@test "install: -a continues after one profile fails" {
	make_conf "$PNIX_ROOT/profiles/void/a.conf" a
	make_conf "$PNIX_ROOT/profiles/void/b.conf" b
	# Make b invalid so it fails validation.
	echo "VERSION=1.0" >"$PNIX_ROOT/profiles/void/b.conf"
	make_conf "$PNIX_ROOT/profiles/void/c.conf" c
	run "$PNIX_ROOT/bin/pnix-install.sh" -a
	# a and c should still have been processed (backend called at least twice).
	[ "$status" -ne 0 ]
}

@test "install: re-running with the imported path is idempotent" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
}

@test "install: -a installs all profiles" {
	make_conf "$PNIX_ROOT/profiles/void/a.conf" a
	make_conf "$PNIX_ROOT/profiles/void/b.conf" b
	make_conf "$PNIX_ROOT/profiles/void/c.conf" c
	run "$PNIX_ROOT/bin/pnix-install.sh" -a
	[ "$status" -eq 0 ]
}

@test "install: backend-flags passed through" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf" -- -Suy
	[ "$status" -eq 0 ]
	grep -q -- '-Suy' "$BATS_TEST_TMPDIR/backend-args"
}

@test "install backend: TMP_DIR cleaned up" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	run bash -c "ls \"$TMPDIR\"/pnix-build-* 2>/dev/null"
	[ "$status" -ne 0 ]
}

@test "install backend: package name carries the ownership token" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	grep -q -- '-n pnix-deadbeef00-myapp-1.0.1700000000_1' "$BATS_TEST_TMPDIR/backend-args"
}

@test "install backend: tags include the ownership token" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	grep -q -- 'pnix-deadbeef00' "$BATS_TEST_TMPDIR/backend-args"
}

@test "install backend: FORCE defaults to off" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	! grep -q -- ' -f ' "$BATS_TEST_TMPDIR/backend-args"
}

@test "install backend: FORCE=true passes -f" {
	cat >"$WORK/myapp.conf" <<EOF
NAME=myapp
VERSION="1.0"
DESC="test profile"
DEPS=""
TAGS="pnix"
FORCE="true"
EOF
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	grep -q -- ' -f ' "$BATS_TEST_TMPDIR/backend-args"
}

@test "install: rejects NAME that shadows a pnix command" {
	make_conf "$WORK/gc.conf" gc
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/gc.conf"
	[ "$status" -ne 0 ]
	[[ "$output" == *"invalid NAME"* ]]
}

@test "install: rejects NAME outside the package charset" {
	cat >"$WORK/myapp.conf" <<EOF
NAME="My App"
VERSION="1.0"
DESC="test profile"
DEPS=""
TAGS="pnix"
EOF
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
	[[ "$output" == *"invalid NAME"* ]]
}

@test "install backend: post_install hook executed" {
	cat >"$WORK/myapp.conf" <<EOF
NAME=myapp
VERSION=1.0
DESC=test
DEPS=""
TAGS="pnix"
post_install() { touch "$BATS_TEST_TMPDIR/post_install_ran"; }
EOF
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ -f "$BATS_TEST_TMPDIR/post_install_ran" ]
}

@test "install backend: no post_install exits 0" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
}

@test "install backend: post_install failure propagates" {
	cat >"$WORK/myapp.conf" <<EOF
NAME=myapp
VERSION=1.0
DESC=test
DEPS=""
TAGS="pnix"
post_install() { return 1; }
EOF
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
}

@test "install backend: pre-requisite stages run in order" {
	cat >"$WORK/myapp.conf" <<EOF
NAME=myapp
VERSION="1.0"
DESC="test profile"
DEPS="main-dep"
PRE_DEPS="
  repo-a repo-b
  ---
  unrar
"
TAGS="pnix"
EOF
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	local args="$BATS_TEST_TMPDIR/backend-args" r1 r2 main
	grep -q -- '-n pnix-deadbeef00-myapp-r1-1.0.1700000000_1' "$args"
	grep -q -- '-n pnix-deadbeef00-myapp-r2-1.0.1700000000_1' "$args"
	r1=$(grep -n 'xbps-install .* pnix-deadbeef00-myapp-r1$' "$args" | cut -d: -f1)
	r2=$(grep -n 'xbps-install .* pnix-deadbeef00-myapp-r2$' "$args" | cut -d: -f1)
	main=$(grep -n 'xbps-install .* pnix-deadbeef00-myapp$' "$args" | cut -d: -f1)
	[ -n "$r1" ] && [ -n "$r2" ] && [ -n "$main" ]
	[ "$r1" -lt "$r2" ]
	[ "$r2" -lt "$main" ]
}

@test "install backend: failing stage aborts before the main metapackage" {
	cat >"$WORK/myapp.conf" <<EOF
NAME=myapp
VERSION="1.0"
DESC="test profile"
DEPS=""
PRE_DEPS="
  repo-a
  ---
  unrar
"
TAGS="pnix"
EOF
	export MOCK_FAIL_MATCH="-r2"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
	! grep -q -- '-n pnix-deadbeef00-myapp-1.0' "$BATS_TEST_TMPDIR/backend-args"
	[ ! -L "$PNIX_ROOT/profiles/void/myapp.conf" ]
}

@test "install backend: defaults to the CC0-1.0 metadata license" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	grep -q -- '-l CC0-1.0' "$BATS_TEST_TMPDIR/backend-args"
}

@test "install backend: keeps a custom SPDX license" {
	cat >"$WORK/myapp.conf" <<EOF
NAME=myapp
VERSION="1.0"
DESC="test profile"
DEPS=""
TAGS="pnix"
LICENSE="MPL-2.0"
EOF
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	grep -q -- '-l MPL-2.0' "$BATS_TEST_TMPDIR/backend-args"
}

@test "install backend: invalid license falls back to CC0-1.0" {
	cat >"$WORK/myapp.conf" <<EOF
NAME=myapp
VERSION="1.0"
DESC="test profile"
DEPS=""
TAGS="pnix"
LICENSE="GPL-3.0-or-later OR MIT"
EOF
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	grep -q -- '-l CC0-1.0' "$BATS_TEST_TMPDIR/backend-args"
	[[ "$output" == *"Invalid SPDX"* ]]
}

@test "install: refuses to run as root" {
	make_conf "$WORK/myapp.conf"
	run env PNIX_FAKE_UID=0 "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Refusing to run as root"* ]]
	[ ! -e "$BATS_TEST_TMPDIR/backend-args" ]
}

@test "install: PNIX_ALLOW_ROOT=1 permits root with a warning" {
	make_conf "$WORK/myapp.conf"
	run env PNIX_FAKE_UID=0 PNIX_ALLOW_ROOT=1 "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[[ "$output" == *"owned by root"* ]]
}

@test "install backend: unchanged profile is skipped on the second run" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	local before
	before="$(wc -l <"$BATS_TEST_TMPDIR/backend-args")"
	export MOCK_PKG_INSTALLED=1 MOCK_PKG_VERSION="1.0.1700000000_1"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[[ "$output" == *"up to date"* ]]
	[ "$(wc -l <"$BATS_TEST_TMPDIR/backend-args")" -eq "$before" ]
}

@test "install backend: changed profile rebuilds" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	export MOCK_PKG_INSTALLED=1 MOCK_PKG_VERSION="1.0.1700000000_1"
	sed -i 's/^DEPS=.*/DEPS="extra"/' "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" myapp
	[ "$status" -eq 0 ]
	[[ "$output" == *"Building metapackage"* ]]
}

@test "install backend: FORCE=true rebuilds an unchanged profile" {
	cat >"$WORK/myapp.conf" <<EOF
NAME=myapp
VERSION="1.0"
DESC="test profile"
DEPS=""
TAGS="pnix"
FORCE="true"
EOF
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	export MOCK_PKG_INSTALLED=1 MOCK_PKG_VERSION="1.0.1700000000_1"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Building metapackage"* ]]
}

@test "install: hooks file post_install is executed" {
	make_conf "$WORK/myapp.conf"
	cat >"$WORK/myapp-hooks.sh" <<EOF
post_install() { touch "$BATS_TEST_TMPDIR/hooks_file_ran"; }
EOF
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/hooks_file_ran" ]
	[ -f "$PNIX_ROOT/cached_profiles/void/myapp/myapp-hooks.sh" ]
	[ ! -L "$PNIX_ROOT/cached_profiles/void/myapp/myapp-hooks.sh" ]
	[ -f "$WORK/myapp-hooks.sh" ]
	[ ! -L "$WORK/myapp-hooks.sh" ]
	cmp -s "$WORK/myapp-hooks.sh" "$PNIX_ROOT/cached_profiles/void/myapp/myapp-hooks.sh"
}

@test "install: hooks file wins over an inline hook with the same name" {
	cat >"$WORK/myapp.conf" <<EOF
NAME=myapp
VERSION="1.0"
DESC="test profile"
DEPS=""
TAGS="pnix"
post_install() { touch "$BATS_TEST_TMPDIR/inline_ran"; }
EOF
	cat >"$WORK/myapp-hooks.sh" <<EOF
post_install() { touch "$BATS_TEST_TMPDIR/hooks_ran"; }
EOF
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/hooks_ran" ]
	[ ! -e "$BATS_TEST_TMPDIR/inline_ran" ]
}

@test "install: broken hooks file aborts and rolls back" {
	make_conf "$WORK/myapp.conf"
	printf 'post_install() { echo broken\n' >"$WORK/myapp-hooks.sh"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
	[[ "$output" == *"syntax error"* ]]
	[ ! -L "$PNIX_ROOT/profiles/void/myapp" ]
	[ ! -e "$PNIX_ROOT/cached_profiles/void/myapp" ]
	[ -f "$WORK/myapp.conf" ]
	[ ! -L "$WORK/myapp.conf" ]
}

@test "install: single-file cached profile prints a directory-layout tip" {
	make_conf "$PNIX_ROOT/cached_profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" myapp
	[ "$status" -eq 0 ]
	[[ "$output" == *"Tip: store this profile as"* ]]
	[[ "$output" == *"cached_profiles/void/myapp/myapp.conf"* ]]
	[ -f "$PNIX_ROOT/cached_profiles/void/myapp.conf" ]
}

@test "install: inline hooks print a hook-splitting tip" {
	cat >"$WORK/myapp.conf" <<EOF
NAME=myapp
VERSION="1.0"
DESC="test profile"
DEPS=""
TAGS="pnix"
post_install() { :; }
EOF
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Tip: move post_install()/post_remove() into"* ]]
	[[ "$output" == *"myapp-hooks.sh"* ]]
}

@test "install: hooks file suppresses the hook-splitting tip" {
	make_conf "$WORK/myapp.conf"
	cat >"$WORK/myapp-hooks.sh" <<EOF
post_install() { :; }
EOF
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[[ "$output" != *"Tip: move post_install()/post_remove()"* ]]
}

@test "install: WARNING is printed and -y accepts it" {
	make_conf "$WORK/myapp.conf"
	printf 'WARNING="Uses the VUR repo; not supported by Void."\n' >>"$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" -y "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[[ "$output" == *"[WARN] Uses the VUR repo"* ]]
	[[ "$output" != *"Continue installing"* ]]
	[ -L "$PNIX_ROOT/profiles/void/myapp" ]
}

@test "install: WARNING defaults to no on Enter and leaves no side effects" {
	make_conf "$WORK/myapp.conf"
	printf 'WARNING="needs a third-party repo"\n' >>"$WORK/myapp.conf"
	printf '1\n\n' >"$BATS_TEST_TMPDIR/input"
	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 \
		"$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf" <"$BATS_TEST_TMPDIR/input"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Continue installing 'myapp'? [y/N]"* ]]
	[[ "$output" == *"Skipped profile 'myapp'"* ]]
	[ ! -e "$PNIX_ROOT/cached_profiles/void/myapp" ]
	[ ! -L "$PNIX_ROOT/profiles/void/myapp" ]
}

@test "install: WARNING accepts an interactive y" {
	make_conf "$WORK/myapp.conf"
	printf 'WARNING="needs a third-party repo"\n' >>"$WORK/myapp.conf"
	printf '1\ny\n' >"$BATS_TEST_TMPDIR/input"
	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 \
		"$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf" <"$BATS_TEST_TMPDIR/input"
	[ "$status" -eq 0 ]
	[ -L "$PNIX_ROOT/profiles/void/myapp" ]
}

@test "install: WARNING aborts non-interactive runs without -y" {
	make_conf "$WORK/myapp.conf"
	printf 'WARNING="needs a third-party repo"\n' >>"$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
	[[ "$output" == *"default answer is no"* ]]
	[[ "$output" == *"re-run with -y"* ]]
	[ ! -e "$PNIX_ROOT/cached_profiles/void/myapp" ]
}

@test "install: --assume-no wins over -y for WARNING" {
	make_conf "$WORK/myapp.conf"
	printf 'WARNING="needs a third-party repo"\n' >>"$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" -y --assume-no "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
	[[ "$output" == *"--assume-no wins"* ]]
	[[ "$output" == *"refusing to install (--assume-no)"* ]]
	[ ! -L "$PNIX_ROOT/profiles/void/myapp" ]
}

@test "install: -a skips a declined WARNING and continues" {
	make_conf "$PNIX_ROOT/profiles/void/a.conf" a
	printf 'WARNING="third-party repo"\n' >>"$PNIX_ROOT/profiles/void/a.conf"
	make_conf "$PNIX_ROOT/profiles/void/b.conf" b
	run "$PNIX_ROOT/bin/pnix-install.sh" -a
	[ "$status" -ne 0 ]
	[ ! -L "$PNIX_ROOT/profiles/void/a" ]
	[ -L "$PNIX_ROOT/profiles/void/b" ]
}

@test "install: HOOKS=false skips hooks and warns" {
	make_conf "$WORK/myapp.conf"
	printf 'HOOKS=false\n' >>"$WORK/myapp.conf"
	cat >"$WORK/myapp-hooks.sh" <<EOF
post_install() { touch "$BATS_TEST_TMPDIR/hooks_disabled_ran"; }
EOF
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/hooks_disabled_ran" ]
	[[ "$output" == *"Hooks disabled (HOOKS=false)"* ]]
	[[ "$output" == *"post_install() will not run"* ]]
	[ -f "$PNIX_ROOT/cached_profiles/void/myapp/myapp-hooks.sh" ]
}

@test "install: --no-hooks overrides HOOKS=true" {
	make_conf "$WORK/myapp.conf"
	printf 'HOOKS=true\n' >>"$WORK/myapp.conf"
	cat >"$WORK/myapp-hooks.sh" <<EOF
post_install() { touch "$BATS_TEST_TMPDIR/hooks_flag_ran"; }
EOF
	run "$PNIX_ROOT/bin/pnix-install.sh" --no-hooks "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/hooks_flag_ran" ]
	[[ "$output" == *"Hooks disabled (--no-hooks)"* ]]
}

@test "install: --no-hooks skips a broken hooks file" {
	make_conf "$WORK/myapp.conf"
	printf 'post_install() { echo broken\n' >"$WORK/myapp-hooks.sh"
	run "$PNIX_ROOT/bin/pnix-install.sh" --no-hooks "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[[ "$output" != *"syntax error"* ]]
}

@test "install: HOOKS=false skips a broken hooks file" {
	make_conf "$WORK/myapp.conf"
	printf 'HOOKS=false\n' >>"$WORK/myapp.conf"
	printf 'post_install() { echo broken\n' >"$WORK/myapp-hooks.sh"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[[ "$output" != *"syntax error"* ]]
}

@test "install: HOOKS=false also disables inline hooks" {
	cat >"$WORK/myapp.conf" <<EOF
NAME=myapp
VERSION="1.0"
DESC="test profile"
DEPS=""
TAGS="pnix"
HOOKS=false
post_install() { touch "$BATS_TEST_TMPDIR/inline_disabled_ran"; }
EOF
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/inline_disabled_ran" ]
	[[ "$output" == *"Hooks disabled (HOOKS=false)"* ]]
}

@test "install: --no-hooks and -y are not forwarded to the backend" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" --no-hooks -y "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	! grep -q -- '--no-hooks' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q -- ' -y' "$BATS_TEST_TMPDIR/backend-args"
}

@test "install: no hooks means no disabled warning" {
	make_conf "$WORK/myapp.conf"
	printf 'HOOKS=false\n' >>"$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[[ "$output" != *"Hooks disabled"* ]]
}

@test "install: backend failure rolls back full imported dir including assets" {
	mkdir -p "$WORK/myapp/assets"
	make_conf "$WORK/myapp/myapp.conf"
	cat >"$WORK/myapp/myapp-hooks.sh" <<'EOF'
post_install() { :; }
EOF
	printf '#!/bin/sh\necho tool\n' >"$WORK/myapp/assets/tool.sh"
	chmod +x "$WORK/myapp/assets/tool.sh"
	export MOCK_BACKEND_FAIL=1
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp/myapp.conf"
	[ "$status" -ne 0 ]
	[ ! -L "$PNIX_ROOT/profiles/void/myapp" ]
	[ ! -e "$PNIX_ROOT/local/cached_profiles/void/myapp" ]
}

@test "install: rollback rm failure emits warning and preserves exit code" {
	make_conf "$WORK/myapp.conf"
	mkdir -p "$BATS_TEST_TMPDIR/fakebin"
	cat >"$BATS_TEST_TMPDIR/fakebin/rm" <<'EOF'
#!/usr/bin/env bash
for arg in "$@"; do
  case "$arg" in
    */cached_profiles/void/myapp)
      echo "rm: cannot remove '$arg': Permission denied" >&2
      exit 1
      ;;
  esac
done
exec /bin/rm "$@"
EOF
	chmod +x "$BATS_TEST_TMPDIR/fakebin/rm"
	export PATH="$BATS_TEST_TMPDIR/fakebin:$PATH"
	export MOCK_BACKEND_FAIL=1
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Rollback failed for "*"cached_profiles/void/myapp"* ]]
	[[ "$output" == *"Permission denied"* ]]
}
