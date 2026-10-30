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

@test "init: -h prints help and exits 0" {
	run "$PNIX_ROOT/bin/pnix-init.sh" -h
	[ "$status" -eq 0 ]
}

@test "init: --help equivalent to -h" {
	run "$PNIX_ROOT/bin/pnix-init.sh" --help
	[ "$status" -eq 0 ]
}

@test "init: creates the ownership token file" {
	run env -u PNIX_TOKEN "$PNIX_ROOT/bin/pnix-init.sh"
	[ "$status" -eq 0 ]
	[ -f "$PNIX_ROOT/.pnix.state" ]
	grep -Eq '^PNIX_TOKEN=[0-9a-f]{10}$' "$PNIX_ROOT/.pnix.state"
}

@test "init: creates workspace directories" {
	run "$PNIX_ROOT/bin/pnix-init.sh"
	[ -d "$PNIX_ROOT/cached_profiles/void" ]
	[ -d "$PNIX_ROOT/profiles/void" ]
	[ -d "$PNIX_ROOT/unused/void" ]
}

@test "init: idempotent on second run" {
	run "$PNIX_ROOT/bin/pnix-init.sh"
	[ "$status" -eq 0 ]
	run "$PNIX_ROOT/bin/pnix-init.sh"
	[ "$status" -eq 0 ]
}

@test "init: forwards to xbps backend" {
	run "$PNIX_ROOT/bin/pnix-init.sh"
	[ -f "$BATS_TEST_TMPDIR/backend-called" ]
	[ "$(cat "$BATS_TEST_TMPDIR/backend-called")" = "xbpsix-init" ]
}

@test "init: debian forwards to apt backend" {
	PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt \
		run "$PNIX_ROOT/bin/pnix-init.sh"
	[ -f "$BATS_TEST_TMPDIR/backend-called" ]
	[ "$(cat "$BATS_TEST_TMPDIR/backend-called")" = "aptix-init" ]
}

@test "init: -l lists templates and cached profiles" {
	mkdir -p "$PNIX_ROOT/templates/void"
	touch "$PNIX_ROOT/templates/void/a.conf.template"
	touch "$PNIX_ROOT/templates/void/b.conf.template"
	mkdir -p "$PNIX_ROOT/cached_profiles/void/x" "$PNIX_ROOT/cached_profiles/void/y"
	touch "$PNIX_ROOT/cached_profiles/void/x/x.conf"
	touch "$PNIX_ROOT/cached_profiles/void/y/y.conf"
	run "$PNIX_ROOT/bin/pnix-init.sh" -l
	[ "$status" -eq 0 ]
	[[ "$output" == *"a.conf.template"* ]]
	[[ "$output" == *"b.conf.template"* ]]
	[[ "$output" == *"x.conf"* ]]
	[[ "$output" == *"y.conf"* ]]
}

@test "init: creates a profile directory and symlinks it to cwd" {
	run "$PNIX_ROOT/bin/pnix-init.sh"
	[ "$status" -eq 0 ]
	[ -f "$PNIX_ROOT/cached_profiles/void/work/work.conf" ]
	[ -f "$PNIX_ROOT/cached_profiles/void/work/work-hooks.sh" ]
	[ -L "$WORK/work" ]
	[ -f "$WORK/work/work.conf" ]
	[ -f "$WORK/work/work-hooks.sh" ]
	[ -L "$PNIX_ROOT/profiles/void/work" ]
}

@test "init: -o custom name" {
	run "$PNIX_ROOT/bin/pnix-init.sh" -o custom.conf
	[ -f "$PNIX_ROOT/cached_profiles/void/custom/custom.conf" ]
	[ -f "$PNIX_ROOT/cached_profiles/void/custom/custom-hooks.sh" ]
}

@test "init: generated .conf has required fields" {
	run "$PNIX_ROOT/bin/pnix-init.sh"
	local f="$PNIX_ROOT/cached_profiles/void/work/work.conf"
	grep -q '^NAME="work"' "$f"
	grep -q '^VERSION=' "$f"
	grep -q '^DESC=' "$f"
	grep -q '^DEPS=' "$f"
	grep -q '^TAGS=' "$f"
}

@test "init: existing valid .conf is migrated into a profile directory" {
	cat >"$WORK/work.conf" <<EOF
NAME=work
VERSION=1.0
DESC=test
DEPS=""
TAGS="pnix"
EOF
	cat >"$WORK/work-hooks.sh" <<EOF
post_install() { echo hook; }
EOF
	run "$PNIX_ROOT/bin/pnix-init.sh"
	[ "$status" -eq 0 ]
	[ -f "$PNIX_ROOT/cached_profiles/void/work/work.conf" ]
	[ -f "$PNIX_ROOT/cached_profiles/void/work/work-hooks.sh" ]
	grep -q 'post_install' "$PNIX_ROOT/cached_profiles/void/work/work-hooks.sh"
	[ -L "$WORK/work" ]
}

@test "init: existing invalid .conf errors" {
	echo "VERSION=1.0" >"$WORK/work.conf"
	run "$PNIX_ROOT/bin/pnix-init.sh"
	[ "$status" -ne 0 ]
}

@test "init: -d duplicates existing profile" {
	mkdir -p "$PNIX_ROOT/cached_profiles/void"
	cat >"$PNIX_ROOT/cached_profiles/void/base.conf" <<EOF
NAME=base
VERSION=1.0
DESC=base profile
DEPS=""
TAGS="pnix"
EOF
	cat >"$PNIX_ROOT/cached_profiles/void/base-hooks.sh" <<EOF
post_install() { echo base; }
EOF
	run "$PNIX_ROOT/bin/pnix-init.sh" -d base
	[ -f "$PNIX_ROOT/cached_profiles/void/work/work.conf" ]
	grep -q '^NAME="work"' "$PNIX_ROOT/cached_profiles/void/work/work.conf"
	[ -f "$PNIX_ROOT/cached_profiles/void/work/work-hooks.sh" ]
	grep -q 'post_install' "$PNIX_ROOT/cached_profiles/void/work/work-hooks.sh"
}

@test "init: -d nonexistent errors" {
	run "$PNIX_ROOT/bin/pnix-init.sh" -d nonexistent
	[ "$status" -ne 0 ]
}

@test "init: -t selects template" {
	mkdir -p "$PNIX_ROOT/templates/void"
	cat >"$PNIX_ROOT/templates/void/custom.conf.template" <<EOF
NAME="__NAME__"
VERSION="9.9"
DESC="from custom template"
DEPS=""
TAGS="pnix"
EOF
	run "$PNIX_ROOT/bin/pnix-init.sh" -t custom
	[ "$status" -eq 0 ]
	# Backend normalizes NAME/DESC to match the output filename, but
	# preserves other template fields such as VERSION.
	grep -q '^VERSION="9.9"' "$PNIX_ROOT/cached_profiles/void/work/work.conf"
}

@test "init: -t nonexistent template errors" {
	run "$PNIX_ROOT/bin/pnix-init.sh" -t nonexistent
	[ "$status" -ne 0 ]
}

@test "init: -d with -o uses custom output name" {
	mkdir -p "$PNIX_ROOT/cached_profiles/void"
	cat >"$PNIX_ROOT/cached_profiles/void/base.conf" <<EOF
NAME=base
VERSION=1.0
DESC=base profile
DEPS=""
TAGS="pnix"
EOF
	run "$PNIX_ROOT/bin/pnix-init.sh" -d base -o copy.conf
	[ -f "$PNIX_ROOT/cached_profiles/void/copy/copy.conf" ]
}

@test "init: -v without xlocate falls back to raw lib names" {
	mkdir -p "$WORK/venv/lib"
	cat >"$WORK/venv/lib/missing.c" <<'EOF'
int missing_fn(void) { return 0; }
EOF
	cat >"$WORK/venv/lib/foo.c" <<'EOF'
extern int missing_fn(void);
int foo(void) { return missing_fn(); }
EOF
	if command -v cc >/dev/null 2>&1; then
		cc -shared -fPIC -o "$WORK/venv/lib/libmissing.so" "$WORK/venv/lib/missing.c" 2>/dev/null || true
		cc -shared -fPIC -o "$WORK/venv/lib/libfoo.so" "$WORK/venv/lib/foo.c" \
			-L"$WORK/venv/lib" -lmissing 2>/dev/null || true
	fi
	if [ ! -f "$WORK/venv/lib/libfoo.so" ]; then
		skip "C compiler not available to build test .so"
	fi
	rm -f "$WORK/venv/lib/libmissing.so"
	# Hide xlocate from PATH.
	run env PATH="/usr/bin:/bin" "$PNIX_ROOT/bin/pnix-init.sh" -v "$WORK/venv"
	[ "$status" -eq 0 ]
	grep -q 'libmissing' "$PNIX_ROOT/cached_profiles/void/work/work.conf"
}

@test "init: -v scans .so files" {
	mkdir -p "$WORK/venv/lib"
	# Build libfoo.so linked against libmissing.so, then delete libmissing.so
	# so ldd reports "libmissing.so => not found" for libfoo.so.
	cat >"$WORK/venv/lib/missing.c" <<'EOF'
int missing_fn(void) { return 0; }
EOF
	cat >"$WORK/venv/lib/foo.c" <<'EOF'
extern int missing_fn(void);
int foo(void) { return missing_fn(); }
EOF
	if command -v cc >/dev/null 2>&1; then
		cc -shared -fPIC -o "$WORK/venv/lib/libmissing.so" "$WORK/venv/lib/missing.c" 2>/dev/null || true
		cc -shared -fPIC -o "$WORK/venv/lib/libfoo.so" "$WORK/venv/lib/foo.c" \
			-L"$WORK/venv/lib" -lmissing 2>/dev/null || true
	fi
	if [ ! -f "$WORK/venv/lib/libfoo.so" ]; then
		skip "C compiler not available to build test .so"
	fi
	rm -f "$WORK/venv/lib/libmissing.so"
	run "$PNIX_ROOT/bin/pnix-init.sh" -v "$WORK/venv"
	[ "$status" -eq 0 ]
	grep -q 'libmissing' "$PNIX_ROOT/cached_profiles/void/work/work.conf"
}

@test "init: template documents PRE_DEPS" {
	run "$PNIX_ROOT/bin/pnix-init.sh"
	[ "$status" -eq 0 ]
	grep -q 'PRE_DEPS' "$PNIX_ROOT/cached_profiles/void/work/work.conf"
}

@test "init: template declares the CC0-1.0 metadata license" {
	run "$PNIX_ROOT/bin/pnix-init.sh"
	[ "$status" -eq 0 ]
	grep -q '^LICENSE="CC0-1.0"' "$PNIX_ROOT/cached_profiles/void/work/work.conf"
}

@test "init: second run with the directory link is idempotent" {
	run "$PNIX_ROOT/bin/pnix-init.sh"
	[ "$status" -eq 0 ]
	run "$PNIX_ROOT/bin/pnix-init.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"nothing to do"* ]]
}

@test "init: generates a shellcheck-friendly hooks stub" {
	run "$PNIX_ROOT/bin/pnix-init.sh"
	local hooks="$PNIX_ROOT/cached_profiles/void/work/work-hooks.sh"
	[ -f "$hooks" ]
	bash -n "$hooks"
	grep -q '^# \[settings\]' "$hooks"
	grep -q '^# \[hooks\]' "$hooks"
	grep -q '^# post_install() {' "$hooks"
	grep -q '__NAME__' "$hooks" && return 1
	return 0
}

@test "init: generated profile does not define inline hooks" {
	run "$PNIX_ROOT/bin/pnix-init.sh"
	local conf="$PNIX_ROOT/cached_profiles/void/work/work.conf"
	! grep -qE '^post_install\(\)' "$conf"
	! grep -qE '^post_remove\(\)' "$conf"
}

@test "init: template enables HOOKS and documents WARNING" {
	run "$PNIX_ROOT/bin/pnix-init.sh"
	local conf="$PNIX_ROOT/cached_profiles/void/work/work.conf"
	grep -qx 'HOOKS=true' "$conf"
	grep -q '^# WARNING=' "$conf"
}
