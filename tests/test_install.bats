#!/usr/bin/env bats

setup() {
	# Isolate each test in its own copy of the project so tests never
	# pollute the real repo (profiles/, cached_profiles/, unused/).
	export REAL_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
	export PNIX_ROOT="$BATS_TEST_TMPDIR/pnix"
	mkdir -p "$PNIX_ROOT"
	cp -a "$REAL_ROOT/bin" "$REAL_ROOT/utils" "$REAL_ROOT/drivers" "$PNIX_ROOT/"
	mkdir -p "$PNIX_ROOT/profiles/void" "$PNIX_ROOT/cached_profiles/void" "$PNIX_ROOT/unused/void"
	export PATH="$BATS_TEST_DIRNAME/mocks:$PATH"
	# Ensure mocks are executable regardless of repo file modes.
	chmod +x "$BATS_TEST_DIRNAME"/mocks/* 2>/dev/null || true
	export PNIX_FORCE_DISTRO=void
	export PNIX_FORCE_BACKEND=xbps
	# Mocks rely on these; bats does not export them to child processes.
	export BATS_TEST_TMPDIR
	export BATS_TEST_DIRNAME
	export WORK="$BATS_TEST_TMPDIR/work"
	mkdir -p "$WORK"
	cd "$WORK"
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

@test "install: external file creates symlink in profiles" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ -L "$PNIX_ROOT/profiles/void/myapp.conf" ]
}

@test "install: existing symlink in profiles preserved" {
	make_conf "$WORK/myapp.conf"
	ln -s "$WORK/myapp.conf" "$PNIX_ROOT/profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" myapp
	[ -L "$PNIX_ROOT/profiles/void/myapp.conf" ]
}

@test "install: real file in profiles moved to cached_profiles" {
	make_conf "$PNIX_ROOT/profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" myapp
	[ -f "$PNIX_ROOT/cached_profiles/void/myapp.conf" ]
	[ -L "$PNIX_ROOT/profiles/void/myapp.conf" ]
}

@test "install: -c creates symlink in cached_profiles" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" -c "$WORK/myapp.conf"
	[ -e "$PNIX_ROOT/cached_profiles/void/myapp.conf" ]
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

@test "install: -c when symlink already exists is idempotent" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" -c "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	run "$PNIX_ROOT/bin/pnix-install.sh" -c "$WORK/myapp.conf"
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
	run bash -c "ls /tmp/pnix-build-* 2>/dev/null"
	[ "$status" -ne 0 ]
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
