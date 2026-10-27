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
	chmod +x "$BATS_TEST_DIRNAME"/mocks/* 2>/dev/null || true
	export PNIX_FORCE_DISTRO=void
	export PNIX_FORCE_BACKEND=xbps
	export BATS_TEST_TMPDIR
	export BATS_TEST_DIRNAME
}

make_conf() {
	local path="$1" name="${2:-myapp}" deps="${3:-}"
	cat >"$path" <<EOF
NAME=$name
VERSION=1.0
DESC=test profile
DEPS="$deps"
TAGS="pnix"
EOF
}

# --- pnix-list ---

@test "list: -h prints help and exits 0" {
	run "$PNIX_ROOT/bin/pnix-list.sh" -h
	[ "$status" -eq 0 ]
}

@test "list: forwards to xbps backend" {
	run "$PNIX_ROOT/bin/pnix-list.sh"
	[ -f "$BATS_TEST_TMPDIR/backend-called" ]
	[ "$(cat "$BATS_TEST_TMPDIR/backend-called")" = "xbpsix-list" ]
}

@test "list: debian forwards to apt backend" {
	PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt \
		run "$PNIX_ROOT/bin/pnix-list.sh"
	[ "$(cat "$BATS_TEST_TMPDIR/backend-called")" = "aptix-list" ]
}

@test "list backend: filters by pnix tag" {
	export MOCK_MANUAL_PKGS="foo-1.0_1 bar-2.0_1 baz-3.0_1"
	export MOCK_PNIX_TAGS="foo baz"
	run "$PNIX_ROOT/bin/pnix-list.sh"
	[[ "$output" == *"foo"* ]]
	[[ "$output" == *"baz"* ]]
	[[ "$output" != *"bar"* ]]
}

@test "list backend: counts DEPS" {
	make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo "a b c"
	export MOCK_MANUAL_PKGS="foo-1.0_1"
	export MOCK_PNIX_TAGS="foo"
	run "$PNIX_ROOT/bin/pnix-list.sh"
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
	export MOCK_MANUAL_PKGS="foo-1.0_1"
	export MOCK_PNIX_TAGS="foo"
	run "$PNIX_ROOT/bin/pnix-list.sh"
	[[ "$output" == *"2"* ]]
}

@test "list backend: Active status" {
	make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
	export MOCK_MANUAL_PKGS="foo-1.0_1"
	export MOCK_PNIX_TAGS="foo"
	export MOCK_INSTALLED="foo"
	run "$PNIX_ROOT/bin/pnix-list.sh"
	[[ "$output" == *"Active"* ]]
}

@test "list backend: Unregistered status" {
	make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
	export MOCK_MANUAL_PKGS="foo-1.0_1"
	export MOCK_PNIX_TAGS="foo"
	export MOCK_INSTALLED=""
	run "$PNIX_ROOT/bin/pnix-list.sh"
	[[ "$output" == *"Unregistered"* ]]
}

@test "list backend: table header" {
	export MOCK_MANUAL_PKGS=""
	run "$PNIX_ROOT/bin/pnix-list.sh"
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
	export MOCK_INSTALLED="devtools"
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
NAME=meta-weird
VERSION=1.0
DESC=test
DEPS=""
TAGS="pnix"
EOF
	export MOCK_MANUAL_PKGS="meta-weird-1.0_1"
	export MOCK_PNIX_TAGS="meta-weird"
	run "$PNIX_ROOT/bin/pnix-list.sh"
	[[ "$output" == *"meta-weird"* ]]
}
