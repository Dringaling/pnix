#!/usr/bin/env bats

setup() {
	# Isolate each test in its own copy of the project so tests never
	# pollute the real repo (profiles/, cached_profiles/, unused/).
	export REAL_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
	export PNIX_ROOT="$BATS_TEST_TMPDIR/pnix"
	mkdir -p "$PNIX_ROOT"
	cp -a "$REAL_ROOT/bin" "$REAL_ROOT/utils" "$REAL_ROOT/drivers" "$PNIX_ROOT/"
	[ -d "$REAL_ROOT/templates" ] && cp -a "$REAL_ROOT/templates" "$PNIX_ROOT/"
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

@test "init: -h prints help and exits 0" {
	run "$PNIX_ROOT/bin/pnix-init.sh" -h
	[ "$status" -eq 0 ]
}

@test "init: --help equivalent to -h" {
	run "$PNIX_ROOT/bin/pnix-init.sh" --help
	[ "$status" -eq 0 ]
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

@test "init: -l lists templates" {
	mkdir -p "$PNIX_ROOT/templates/void"
	touch "$PNIX_ROOT/templates/void/a.conf.template"
	touch "$PNIX_ROOT/templates/void/b.conf.template"
	run "$PNIX_ROOT/bin/pnix-init.sh" -l
	[[ "$output" == *"a.conf.template"* ]]
	[[ "$output" == *"b.conf.template"* ]]
}

@test "init: -c lists cached profiles" {
	mkdir -p "$PNIX_ROOT/cached_profiles/void"
	touch "$PNIX_ROOT/cached_profiles/void/x.conf"
	touch "$PNIX_ROOT/cached_profiles/void/y.conf"
	run "$PNIX_ROOT/bin/pnix-init.sh" -c
	[[ "$output" == *"x.conf"* ]]
	[[ "$output" == *"y.conf"* ]]
}

@test "init: creates .conf in cached_profiles and symlinks to cwd" {
	run "$PNIX_ROOT/bin/pnix-init.sh"
	[ -f "$PNIX_ROOT/cached_profiles/void/work.conf" ]
	[ -L "$WORK/work.conf" ]
}

@test "init: -o custom name" {
	run "$PNIX_ROOT/bin/pnix-init.sh" -o custom.conf
	[ -f "$PNIX_ROOT/cached_profiles/void/custom.conf" ]
}

@test "init: generated .conf has required fields" {
	run "$PNIX_ROOT/bin/pnix-init.sh"
	local f="$PNIX_ROOT/cached_profiles/void/work.conf"
	grep -q '^NAME=' "$f"
	grep -q '^VERSION=' "$f"
	grep -q '^DESC=' "$f"
	grep -q '^DEPS=' "$f"
	grep -q '^TAGS=' "$f"
}

@test "init: existing valid .conf symlinks back to cached_profiles" {
	cat >"$WORK/work.conf" <<EOF
NAME=work
VERSION=1.0
DESC=test
DEPS=""
TAGS="pnix"
EOF
	run "$PNIX_ROOT/bin/pnix-init.sh"
	[ "$status" -eq 0 ]
	[ -L "$PNIX_ROOT/cached_profiles/void/work.conf" ] || [ -f "$PNIX_ROOT/cached_profiles/void/work.conf" ]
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
	run "$PNIX_ROOT/bin/pnix-init.sh" -d base
	[ -f "$PNIX_ROOT/cached_profiles/void/work.conf" ]
	grep -q '^NAME="meta-work"' "$PNIX_ROOT/cached_profiles/void/work.conf"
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
	grep -q '^VERSION="9.9"' "$PNIX_ROOT/cached_profiles/void/work.conf"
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
	[ -f "$PNIX_ROOT/cached_profiles/void/copy.conf" ]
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
	grep -q 'libmissing' "$PNIX_ROOT/cached_profiles/void/work.conf"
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
	grep -q 'libmissing' "$PNIX_ROOT/cached_profiles/void/work.conf"
}
