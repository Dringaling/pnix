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
	export PNIX_NO_PROMPT=1
	# Point pnix-remove at the pnix-gc mock explicitly so GC tests are
	# independent of PATH lookup / file mode quirks.
	export PNIX_GC_BIN="$BATS_TEST_DIRNAME/mocks/pnix-gc"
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

@test "remove: -h prints help and exits 0" {
	run "$PNIX_ROOT/bin/pnix-remove.sh" -h
	[ "$status" -eq 0 ]
}

@test "remove: no args prints usage and errors" {
	run "$PNIX_ROOT/bin/pnix-remove.sh"
	[ "$status" -ne 0 ]
}

@test "remove: locates absolute path" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
}

@test "remove: locates by name in profiles" {
	make_conf "$PNIX_ROOT/profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp
	[ "$status" -eq 0 ]
}

@test "remove: nonexistent name errors" {
	run "$PNIX_ROOT/bin/pnix-remove.sh" nonexistent
	[ "$status" -eq 1 ]
}

@test "remove: symlink in profiles removed" {
	make_conf "$WORK/myapp.conf"
	ln -s "$WORK/myapp.conf" "$PNIX_ROOT/profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp
	[ ! -e "$PNIX_ROOT/profiles/void/myapp.conf" ]
}

@test "remove: -u moves real file from cached_profiles to unused" {
	make_conf "$PNIX_ROOT/cached_profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" -u myapp
	[ -f "$PNIX_ROOT/unused/void/myapp.conf" ]
}

@test "remove: -u moves real file from cwd to unused" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" -u "$WORK/myapp.conf"
	[ -f "$PNIX_ROOT/unused/void/myapp.conf" ]
}

@test "remove: -u moves real file from cached_profiles and removes symlink" {
	make_conf "$PNIX_ROOT/cached_profiles/void/myapp.conf"
	ln -s "$PNIX_ROOT/cached_profiles/void/myapp.conf" "$PNIX_ROOT/profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" -u myapp
	[ -f "$PNIX_ROOT/unused/void/myapp.conf" ]
	[ ! -e "$PNIX_ROOT/profiles/void/myapp.conf" ]
}

@test "remove: -u deletes symlink in cached_profiles" {
	make_conf "$WORK/myapp.conf"
	ln -s "$WORK/myapp.conf" "$PNIX_ROOT/cached_profiles/void/myapp.conf"
	ln -s "$WORK/myapp.conf" "$PNIX_ROOT/profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" -u myapp
	[ ! -e "$PNIX_ROOT/cached_profiles/void/myapp.conf" ]
}

@test "remove: -u adds timestamp suffix on collision" {
	make_conf "$PNIX_ROOT/cached_profiles/void/myapp.conf"
	make_conf "$PNIX_ROOT/unused/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" -u myapp
	local count
	count=$(find "$PNIX_ROOT/unused/void" -name 'myapp*.conf' | wc -l)
	[ "$count" -ge 2 ]
}

@test "remove: --gc triggers pnix-gc automatically" {
	make_conf "$PNIX_ROOT/profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" --gc myapp
	[ -f "$BATS_TEST_TMPDIR/gc-called" ]
}

@test "remove: prompt y triggers pnix-gc" {
	make_conf "$PNIX_ROOT/profiles/void/myapp.conf"
	run bash -c "unset PNIX_NO_PROMPT; echo y | '$PNIX_ROOT/bin/pnix-remove.sh' myapp"
	[ -f "$BATS_TEST_TMPDIR/gc-called" ]
}

@test "remove: prompt n skips pnix-gc" {
	make_conf "$PNIX_ROOT/profiles/void/myapp.conf"
	run bash -c "unset PNIX_NO_PROMPT; echo n | '$PNIX_ROOT/bin/pnix-remove.sh' myapp"
	[ ! -f "$BATS_TEST_TMPDIR/gc-called" ]
}

@test "remove: backend failure skips pnix-gc" {
	make_conf "$PNIX_ROOT/profiles/void/myapp.conf"
	export MOCK_BACKEND_FAIL=1
	run "$PNIX_ROOT/bin/pnix-remove.sh" --gc myapp
	[ ! -f "$BATS_TEST_TMPDIR/gc-called" ]
}

@test "remove backend: missing NAME errors" {
	cat >"$WORK/myapp.conf" <<EOF
VERSION=1.0
DESC=test
DEPS=""
EOF
	run "$PNIX_ROOT/bin/pnix-remove.sh" "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
}

@test "remove backend: installed package removed" {
	make_conf "$WORK/myapp.conf"
	export MOCK_PKG_INSTALLED=1
	run "$PNIX_ROOT/bin/pnix-remove.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	grep -q 'xbps-remove' "$BATS_TEST_TMPDIR/backend-args"
}

@test "remove backend: uninstalled package skipped" {
	make_conf "$WORK/myapp.conf"
	export MOCK_PKG_INSTALLED=0
	run "$PNIX_ROOT/bin/pnix-remove.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
}

@test "remove backend: post_remove hook executed" {
	cat >"$WORK/myapp.conf" <<EOF
NAME=myapp
VERSION=1.0
DESC=test
DEPS=""
TAGS="pnix"
post_remove() { touch "$BATS_TEST_TMPDIR/post_remove_ran"; }
EOF
	run "$PNIX_ROOT/bin/pnix-remove.sh" "$WORK/myapp.conf"
	[ -f "$BATS_TEST_TMPDIR/post_remove_ran" ]
}

@test "remove backend: no post_remove is fine" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
}
