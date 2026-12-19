#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# xbps backend driver tests: build flags, PRE_DEPS, query, force, and .meta packing.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export HOME="$BATS_TEST_TMPDIR/home"
	mkdir -p "$HOME"
	export PNIX_LANG=en
	export PNIX_UI=plain
	export PNIX_NO_PROMPT=1
	export PNIX_FORCE_DISTRO=void
	export PNIX_FORCE_BACKEND=xbps
	export PNIX_NO_SELF_UPDATE_CHECK=1
	# shellcheck source=../../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
}

teardown() {
	pnix_test_assert_clean_repo
}

make_conf() {
	local path="$1"
	cat >"$path" <<'EOF'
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

make_profile() {
	local distro="$1" name="$2" extra="${3:-}"
	local dir="$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/${distro}/${name}"
	mkdir -p "$dir"
	cat >"${dir}/${name}.conf" <<EOF
NAME="${name}"
VERSION="1.0_1"
DESC="Test profile ${name}"
DEPS="pkg-${name}"
TAGS="test"
${extra}
EOF
}

run_xbps() {
	run "$PNIX_ROOT/drivers/xbps/xbpsix-install.sh" "$1"
}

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
	cat >"$WORK/app.conf" <<'EOF'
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

@test "xbps: --no-hooks is consumed, not forwarded" {
	make_conf "$WORK/app.conf"
	run "$PNIX_ROOT/drivers/xbps/xbpsix-install.sh" --no-hooks "$WORK/app.conf"
	[ "$status" -eq 0 ]
	! grep -q -- '--no-hooks' "$BATS_TEST_TMPDIR/backend-args"
}

@test "query xbps: --installed splits multi-hyphen names and versions" {
	local stub="$BATS_TEST_TMPDIR/qbin"
	mkdir -p "$stub"
	cat >"$stub/xbps-query" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  -l)
    printf 'ii foo-1.0_1 Foo package\n'
    printf 'ii fcitx5-lotus-0.9.4_1 Input method\n'
    printf 'ii broken\n'
    ;;
  *) exit 1 ;;
esac
EOF
	chmod +x "$stub/xbps-query"
	PATH="$stub:$PATH" run "$PNIX_ROOT/drivers/xbps/xbpsix-query.sh" --installed
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = $'foo\t1.0_1' ]
	[ "${lines[1]}" = $'fcitx5-lotus\t0.9.4_1' ]
	[ "${lines[2]}" = $'broken\t-' ]
}

@test "query xbps: --manual lists normalized manual pkgnames" {
	local stub="$BATS_TEST_TMPDIR/qbin"
	mkdir -p "$stub"
	cat >"$stub/xbps-query" <<'EOF'
#!/usr/bin/env bash
[ "$1" = "-m" ] || exit 1
printf 'cups-2.4.20_2\nfcitx5-lotus-0.9.4_1\nfoo\nbar-1.0_1\n'
EOF
	chmod +x "$stub/xbps-query"
	PATH="$stub:$PATH" run "$PNIX_ROOT/drivers/xbps/xbpsix-query.sh" --manual
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = "cups" ]
	[ "${lines[1]}" = "fcitx5-lotus" ]
	[ "${lines[2]}" = "foo" ]
	[ "${lines[3]}" = "bar" ]
}

@test "query xbps: unknown mode exits non-zero" {
	run "$PNIX_ROOT/drivers/xbps/xbpsix-query.sh" --bad
	[ "$status" -ne 0 ]
}

@test "force-reinstall: xbps -f/--force bypasses up-to-date skip, passes -f and preserves -- flags" {
	make_profile void demo
	run "$PNIX_ROOT/bin/pnix-install.sh" demo
	[ "$status" -eq 0 ]
	local rec ver
	rec="$(pnix_record_get "pnix-deadbeef00-demo")"
	ver="${rec#* }"

	# Without --force, unchanged profile is skipped.
	rm -f "$BATS_TEST_TMPDIR/backend-args"
	export MOCK_INSTALLED="pnix-deadbeef00-demo"
	export MOCK_PKG_VERSIONS="pnix-deadbeef00-demo=${ver}"
	run "$PNIX_ROOT/bin/pnix-install.sh" demo
	[ "$status" -eq 0 ]
	[[ "$output" == *"is up to date"* ]]
	[ ! -f "$BATS_TEST_TMPDIR/backend-args" ]

	# With -f and passthrough -- -D, driver rebuilds, passes -f and keeps -D.
	run "$PNIX_ROOT/bin/pnix-install.sh" -f demo -- -D
	[ "$status" -eq 0 ]
	grep -q -- 'xbps-install -Suy -f ' "$BATS_TEST_TMPDIR/backend-args"
	grep -q -- ' -D pnix-deadbeef00-demo' "$BATS_TEST_TMPDIR/backend-args"
	[ -f "$PNIX_STATE_DIR/void/installed/demo/meta" ]
}

@test "force-reinstall: xbps isolates PNIX_FORCE=0 when ensure_src_tooling runs" {
	if [ -d "$PROFILES_ROOT/cached_profiles/void/xbps-src-tools" ]; then
		cp -a "$PROFILES_ROOT/cached_profiles/void/xbps-src-tools" \
			"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/xbps-src-tools"
	fi
	mkdir -p "$PNIX_SRC_DIR/etc"
	cp "$PNIX_TESTS_DIR/mocks/xbps-src" "$PNIX_SRC_DIR/xbps-src"
	chmod +x "$PNIX_SRC_DIR/xbps-src"

	# Install xbps-src-tools first so it is up-to-date.
	run "$PNIX_ROOT/bin/pnix-install.sh" xbps-src-tools
	[ "$status" -eq 0 ]
	local trec tver
	trec="$(pnix_record_get "pnix-deadbeef00-xbps-src-tools")"
	tver="${trec#* }"

	make_profile void srcapp 'SRC_DEPS="brave-bin"'
	rm -f "$BATS_TEST_TMPDIR/backend-args"
	export MOCK_INSTALLED="pnix-deadbeef00-xbps-src-tools"
	export MOCK_PKG_VERSIONS="pnix-deadbeef00-xbps-src-tools=${tver}"

	run "$PNIX_ROOT/bin/pnix-install.sh" --force srcapp
	[ "$status" -eq 0 ]
	grep -q 'pnix-deadbeef00-srcapp' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-deadbeef00-xbps-src-tools' "$BATS_TEST_TMPDIR/backend-args"
}

@test "pkg-meta: xbpsix-install packs isolated .meta files for main package and PRE_DEPS stages" {
	export PNIX_DISTRO=void
	export PNIX_BACKEND=xbps
	export PNIX_FAKE_UID=1001
	export PNIX_FAKE_USER=userb
	unset PNIX_TOKEN
	unset PNIX_STATE_FILE
	local tok
	tok="$(pnix_token_ensure)"
	export PNIX_TOKEN="$tok"

	mkdir -p "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/staged"
	cat >"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/staged/staged.conf" <<'EOF'
NAME="staged"
VERSION="1.0_1"
DESC="staged test"
PRE_DEPS="
  repo-a
  ---
  repo-b
"
DEPS="curl"
TAGS="pkg"
EOF

	export MOCK_CREATE_META_LOG="$BATS_TEST_TMPDIR/create-meta.log"
	run "$PNIX_ROOT/drivers/xbps/xbpsix-install.sh" "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/staged/staged.conf"
	[ "$status" -eq 0 ]

	local main_pkg="pnix-${tok}-staged"
	[ -f "$PNIX_PKG_META_DIR/${main_pkg}.meta" ]
	[ -f "$PNIX_PKG_META_DIR/${main_pkg}-r1.meta" ]
	[ -f "$PNIX_PKG_META_DIR/${main_pkg}-r2.meta" ]

	# Each xbps-create destdir contained exactly 1 .meta file
	[ "$(wc -l <"$MOCK_CREATE_META_LOG")" -eq 3 ]
	! grep -v ':1$' "$MOCK_CREATE_META_LOG"

	[ "$(pnix_pkg_meta_get "$main_pkg" SCHEMA)" = "1" ]
	[ "$(pnix_pkg_meta_get "$main_pkg" PROFILE)" = "staged" ]
	[ "$(pnix_pkg_meta_get "$main_pkg" TOKEN)" = "$tok" ]
	[ "$(pnix_pkg_meta_get "$main_pkg" OWNER_UID)" = "1001" ]
	[ "$(pnix_pkg_meta_get "$main_pkg" OWNER_USER)" = "userb" ]
	[ "$(pnix_pkg_meta_get "$main_pkg" TOKEN_CREATED)" = "2023-11-14T22:13:20Z" ]
	[ "$(pnix_pkg_meta_get "$main_pkg" DISTRO)" = "void" ]
	[ "$(pnix_pkg_meta_get "${main_pkg}-r1" STAGE)" = "1" ]
	[ "$(pnix_pkg_meta_get "${main_pkg}-r1" PARENT)" = "$main_pkg" ]
	[ "$(pnix_pkg_meta_get "${main_pkg}-r2" STAGE)" = "2" ]
}

@test "xbps ownership: refuses Case D install and Case C/D remove without running hooks" {
	export PNIX_FAKE_UID=1001
	export PNIX_FAKE_USER=userb
	local dir="$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/shared"
	mkdir -p "$dir"
	cat >"$dir/shared.conf" <<EOF
NAME="shared"
VERSION="1.0_1"
DESC="Shared"
DEPS="curl"
pre_install() { touch "$BATS_TEST_TMPDIR/inst_hook"; }
pre_remove() { touch "$BATS_TEST_TMPDIR/rm_hook"; }
TAGS="pkg"
EOF
	export MOCK_INSTALLED="pnix-deadbeef00-shared"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-shared-1.0_1"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-deadbeef00-shared.meta" \
		pnix-deadbeef00-shared shared deadbeef00 1000 usera \
		"2026-01-01T00:00:00Z" "2026-01-01T00:00:00Z" "void"

	run "$PNIX_ROOT/drivers/xbps/xbpsix-install.sh" "$dir/shared.conf"
	[ "$status" -ne 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/inst_hook" ]
	[[ "$output" == *"other-user:usera(1000)"* ]]
	[[ "$output" == *"xbps-remove -y pnix-deadbeef00-shared"* ]]

	run "$PNIX_ROOT/drivers/xbps/xbpsix-remove.sh" "$dir/shared.conf"
	[ "$status" -ne 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/rm_hook" ]
	[[ "$output" == *"other-user:usera(1000)"* ]]
	[[ "$output" == *"xbps-remove -y pnix-deadbeef00-shared"* ]]
}

@test "xbps list/why/remove: handled user errors exit 1 without ERR stack trace" {
	run "$PNIX_ROOT/drivers/xbps/xbpsix-list.sh" --unknown-opt
	[ "$status" -eq 1 ]
	[[ "$output" != *"Command failed"* ]]
	[[ "$output" != *"Aborting"* ]]

	run "$PNIX_ROOT/drivers/xbps/xbpsix-why.sh"
	[ "$status" -eq 1 ]
	[[ "$output" != *"Command failed"* ]]
	[[ "$output" != *"Aborting"* ]]

	run "$PNIX_ROOT/drivers/xbps/xbpsix-remove.sh" "$WORK/missing.conf"
	[ "$status" -eq 1 ]
	[[ "$output" != *"Command failed"* ]]
	[[ "$output" != *"Aborting"* ]]
}
