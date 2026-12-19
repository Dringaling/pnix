#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# apt backend driver tests: equivs control, PRE_DEPS, query, update, force, and debian init.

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
	export PNIX_FORCE_DISTRO=debian
	export PNIX_FORCE_BACKEND=apt
	export PNIX_NO_SELF_UPDATE_CHECK=1
	# shellcheck source=../../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
}

teardown() {
	pnix_test_assert_clean_repo
}

make_conf() {
	local path="$1" name="${2:-app}" deps="${3:-}"
	if [ -n "$deps" ]; then
		cat >"$path" <<EOF
NAME=$name
VERSION="1.0"
DESC="test profile"
DEPS="$deps"
TAGS="pnix"
EOF
	else
		cat >"$path" <<EOF
NAME=$name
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
	fi
}

make_profile() {
	local distro="$1" name="$2"
	local dir="$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/${distro}/${name}"
	mkdir -p "$dir"
	cat >"${dir}/${name}.conf" <<EOF
NAME="${name}"
VERSION="1.0_1"
DESC="Test profile ${name}"
DEPS="pkg-${name}"
TAGS="test"
EOF
}

make_debian_template() {
	mkdir -p "$PNIX_ROOT/templates/debian"
	cat >"$PNIX_ROOT/templates/debian/pnix-profile.conf.template" <<'EOF'
NAME="__NAME__"
VERSION="9.9"
DESC="from template"
DEPS="
  foo
"
TAGS="pnix metapackage"
ARCH="all"
EOF
}

run_apt() {
	run "$PNIX_ROOT/drivers/apt/aptix-install.sh" "$1"
}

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

@test "apt: --no-hooks is consumed, not forwarded" {
	make_conf "$WORK/app.conf"
	run "$PNIX_ROOT/drivers/apt/aptix-install.sh" --no-hooks "$WORK/app.conf"
	[ "$status" -eq 0 ]
	! grep -q -- '--no-hooks' "$BATS_TEST_TMPDIR/backend-args"
}

@test "query apt: --installed keeps only installed packages" {
	local stub="$BATS_TEST_TMPDIR/qbin"
	mkdir -p "$stub"
	cat >"$stub/dpkg-query" <<'EOF'
#!/usr/bin/env bash
printf 'foo\t1.0-1\tii \n'
printf 'removed\t2.0-1\trc \n'
EOF
	chmod +x "$stub/dpkg-query"
	PATH="$stub:$PATH" run "$PNIX_ROOT/drivers/apt/aptix-query.sh" --installed
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = $'foo\t1.0-1' ]
	[ "${#lines[@]}" -eq 1 ]
}

@test "query apt: --manual uses apt-mark" {
	local stub="$BATS_TEST_TMPDIR/qbin"
	mkdir -p "$stub"
	cat >"$stub/apt-mark" <<'EOF'
#!/usr/bin/env bash
[ "$1" = "showmanual" ] || exit 1
printf 'foo\nbar\n'
EOF
	chmod +x "$stub/apt-mark"
	PATH="$stub:$PATH" run "$PNIX_ROOT/drivers/apt/aptix-query.sh" --manual
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = "foo" ]
	[ "${lines[1]}" = "bar" ]
}

@test "query apt: unknown mode exits non-zero" {
	run "$PNIX_ROOT/drivers/apt/aptix-query.sh" --bad
	[ "$status" -ne 0 ]
}

@test "update: apt uses apt-get update and upgrade" {
	make_conf "$WORK/app.conf" app "dep-a dep-b"
	run_apt "$WORK/app.conf"
	[ "$status" -eq 0 ]
	export MOCK_PKG_INSTALLED=1 MOCK_PKG_VERSION="1.0.1700000000"
	local before after
	before="$(wc -l <"$BATS_TEST_TMPDIR/backend-args")"
	PNIX_UPDATE=1 run "$PNIX_ROOT/drivers/apt/aptix-install.sh" "$WORK/app.conf"
	[ "$status" -eq 0 ]
	after="$BATS_TEST_TMPDIR/after"
	tail -n +$((before + 1)) "$BATS_TEST_TMPDIR/backend-args" >"$after"
	! grep -q 'equivs-build' "$after"
	grep -q 'apt-get update -y' "$after"
	grep -q 'apt-get upgrade -y' "$after"
}

@test "force-reinstall: apt passes --reinstall and bypasses up-to-date skip" {
	make_profile debian debapp
	run "$PNIX_ROOT/bin/pnix-install.sh" debapp
	[ "$status" -eq 0 ]
	local rec ver
	rec="$(pnix_record_get "pnix-deadbeef00-debapp")"
	ver="${rec#* }"

	rm -f "$BATS_TEST_TMPDIR/backend-args"
	export MOCK_INSTALLED="pnix-deadbeef00-debapp"
	export MOCK_PKG_VERSION="${ver}"
	run "$PNIX_ROOT/bin/pnix-install.sh" --force debapp
	[ "$status" -eq 0 ]
	grep -q -- 'apt-get install -y --reinstall ' "$BATS_TEST_TMPDIR/backend-args"
}

@test "list backend: apt indexes profiles once and uses the installed set" {
	mkdir -p "$PNIX_ROOT/profiles/debian"
	make_conf "$PNIX_ROOT/profiles/debian/foo.conf" foo "a b"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-foo"
	export MOCK_INSTALLED="pnix-deadbeef00-foo"
	run "$PNIX_ROOT/bin/pnix-list.sh" --installed
	[ "$status" -eq 0 ]
	[[ "$output" == *" foo "* ]]
	[[ "$output" == *"installed"* ]]
	[[ "$output" == *"test profile"* ]]
	[[ "$output" == *"2"* ]]
}

@test "why backend: apt uses one installed query" {
	mkdir -p "$PNIX_ROOT/profiles/debian"
	make_conf "$PNIX_ROOT/profiles/debian/devtools.conf" devtools "gcc"
	export MOCK_INSTALLED="pnix-deadbeef00-devtools"
	run "$PNIX_ROOT/bin/pnix-why.sh" gcc
	[ "$status" -eq 0 ]
	[[ "$output" == *"Active"* ]]
}

@test "why backend: apt reports PRE_DEPS stage and not-found" {
	mkdir -p "$PNIX_ROOT/profiles/debian"
	cat >"$PNIX_ROOT/profiles/debian/staged.conf" <<'EOF'
NAME=staged
VERSION="1.0"
DESC="staged profile"
DEPS="main-pkg"
PRE_DEPS="
  stage-one-pkg
"
TAGS="pkg"
EOF
	export MOCK_INSTALLED="pnix-deadbeef00-staged"
	run "$PNIX_ROOT/drivers/apt/aptix-why.sh" stage-one-pkg
	[ "$status" -eq 0 ]
	[[ "$output" == *"Profile : staged"* ]]
	[[ "$output" == *"Stage   : 1"* ]]
	[[ "$output" == *"Active"* ]]

	run "$PNIX_ROOT/drivers/apt/aptix-why.sh" nonexistent-pkg-xyz
	[ "$status" -eq 0 ]
	[[ "$output" == *"No profile declares package 'nonexistent-pkg-xyz'."* ]]
}

@test "list backend: apt rejects unknown option and prints --all-tokens table" {
	run "$PNIX_ROOT/drivers/apt/aptix-list.sh" --bad-opt
	[ "$status" -ne 0 ]

	mkdir -p "$PNIX_ROOT/profiles/debian"
	make_conf "$PNIX_ROOT/profiles/debian/foo.conf" foo "a b"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-deadbeef00-foo.meta" \
		pnix-deadbeef00-foo foo deadbeef00 1000 usera \
		"2026-01-01T00:00:00Z" "2026-01-01T00:00:00Z" "debian"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-foo"
	export MOCK_INSTALLED="pnix-deadbeef00-foo"
	run "$PNIX_ROOT/drivers/apt/aptix-list.sh" --all-tokens
	[ "$status" -eq 0 ]
	[[ "$output" == *"NAME"* ]]
	[[ "$output" == *"OWNER"* ]]
	[[ "$output" == *"TOKEN"* ]]
	[[ "$output" == *"pnix-deadbeef00-foo"* ]]
	[[ "$output" == *"usera(1000)"* ]]
	[[ "$output" == *"deadbeef00"* ]]
	[[ "$output" == *"Active"* ]]
}

@test "init debian: missing template fails without creating a profile" {
	rm -rf "$PNIX_ROOT/templates/debian"
	run "$PNIX_ROOT/drivers/apt/aptix-init.sh" -o myapp.conf
	[ "$status" -ne 0 ]
	[ ! -e "$PNIX_ROOT/cached_profiles/debian/myapp" ]
	[[ "$output" == *"pnix-profile.conf.template"* ]]
	[[ "$output" == *"templates/debian"* ]]
}

@test "init debian: template is used and ARCH is all" {
	make_debian_template
	run "$PNIX_ROOT/drivers/apt/aptix-init.sh" -o myapp.conf
	[ "$status" -eq 0 ]
	local conf="$PNIX_ROOT/cached_profiles/debian/myapp/myapp.conf"
	[ -f "$conf" ]
	grep -q '^VERSION="9.9"' "$conf"
	grep -q '^ARCH="all"' "$conf"
}

@test "init debian: generated profile builds with Architecture: all" {
	make_debian_template
	run "$PNIX_ROOT/drivers/apt/aptix-init.sh" -o myapp.conf
	[ "$status" -eq 0 ]
	local conf="$PNIX_ROOT/cached_profiles/debian/myapp/myapp.conf"
	run "$PNIX_ROOT/drivers/apt/aptix-install.sh" "$conf"
	[ "$status" -eq 0 ]
	local control="$BATS_TEST_TMPDIR/apt-control.pnix-deadbeef00-myapp"
	[ -f "$control" ]
	grep -q '^Architecture: all$' "$control"
}

@test "apt ownership: refuses Case D install and Case C/D remove with root apt-get hint" {
	export PNIX_FAKE_UID=1001
	export PNIX_FAKE_USER=userb
	cat >"$WORK/shared.conf" <<EOF
NAME=shared
VERSION="1.0"
DESC="shared"
DEPS="curl"
pre_install() { touch "$BATS_TEST_TMPDIR/apt_inst_hook"; }
pre_remove() { touch "$BATS_TEST_TMPDIR/apt_rm_hook"; }
TAGS="pkg"
EOF
	export MOCK_INSTALLED="pnix-deadbeef00-shared"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-shared"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-deadbeef00-shared.meta" \
		pnix-deadbeef00-shared shared deadbeef00 1000 usera \
		"2026-01-01T00:00:00Z" "2026-01-01T00:00:00Z" "debian"

	run "$PNIX_ROOT/drivers/apt/aptix-install.sh" "$WORK/shared.conf"
	[ "$status" -ne 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/apt_inst_hook" ]
	[[ "$output" == *"other-user:usera(1000)"* ]]
	[[ "$output" == *"apt-get purge -y pnix-deadbeef00-shared"* ]]

	run "$PNIX_ROOT/drivers/apt/aptix-remove.sh" "$WORK/shared.conf"
	[ "$status" -ne 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/apt_rm_hook" ]
	[[ "$output" == *"other-user:usera(1000)"* ]]
	[[ "$output" == *"apt-get purge -y pnix-deadbeef00-shared"* ]]
}

@test "apt gc parity: skips B/E/C/D in normal mode, deletes unmanaged B with -f -y, and filters C/D per pkg in --token" {
	export PNIX_FAKE_UID=1001
	export PNIX_FAKE_USER=userb
	export PNIX_DISTRO=debian
	export PNIX_BACKEND=apt
	export PNIX_STATE_DIR="$BATS_TEST_TMPDIR/state"
	unset PNIX_STATE_FILE
	pnix_state_prepare

	mkdir -p "$PNIX_LOCAL_PROFILES_ROOT/profiles/debian" "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/debian/desired"
	make_conf "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/debian/desired/desired.conf" desired "curl"
	ln -sfn "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/debian/desired" "$PNIX_LOCAL_PROFILES_ROOT/profiles/debian/desired"

	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-deadbeef00-dcase.meta" pnix-deadbeef00-dcase dcase deadbeef00 1000 usera "2026-01-01T00:00:00Z" "2026-01-01T00:00:00Z" "debian"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-1111111111-desired.meta" pnix-1111111111-desired desired 1111111111 1001 userb "2026-01-01T00:00:00Z" "2026-01-01T00:00:00Z" "debian"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-1111111111-unmanaged.meta" pnix-1111111111-unmanaged unmanaged 1111111111 1001 userb "2026-01-01T00:00:00Z" "2026-01-01T00:00:00Z" "debian"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-a1b2c3d4e5-their.meta" pnix-a1b2c3d4e5-their their a1b2c3d4e5 1000 usera "2026-01-01T00:00:00Z" "2026-01-01T00:00:00Z" "debian"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-a1b2c3d4e5-mine.meta" pnix-a1b2c3d4e5-mine mine a1b2c3d4e5 1001 userb "2026-01-01T00:00:00Z" "2026-01-01T00:00:00Z" "debian"

	export MOCK_INSTALLED="pnix-deadbeef00-stale pnix-deadbeef00-dcase pnix-1111111111-desired pnix-1111111111-unmanaged pnix-2222222222-legacy pnix-a1b2c3d4e5-their pnix-a1b2c3d4e5-mine"
	export MOCK_MANUAL_PKGS="$MOCK_INSTALLED"

	run "$PNIX_ROOT/bin/pnix-gc.sh" -y
	[ "$status" -eq 0 ]
	grep -q 'apt-get purge -y pnix-deadbeef00-stale$' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-deadbeef00-dcase' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-1111111111-' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-2222222222-legacy' "$BATS_TEST_TMPDIR/backend-args"

	: >"$BATS_TEST_TMPDIR/backend-args"
	run "$PNIX_ROOT/bin/pnix-gc.sh" -f -y
	[ "$status" -eq 0 ]
	grep -q 'apt-get purge -y .*pnix-1111111111-unmanaged' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-1111111111-desired' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-2222222222-legacy' "$BATS_TEST_TMPDIR/backend-args"

	: >"$BATS_TEST_TMPDIR/backend-args"
	run "$PNIX_ROOT/bin/pnix-gc.sh" --token a1b2c3d4e5 -y
	[ "$status" -eq 0 ]
	grep -q 'apt-get purge -y pnix-a1b2c3d4e5-mine$' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-a1b2c3d4e5-their' "$BATS_TEST_TMPDIR/backend-args"
	[[ "$output" == *"apt-get purge -y pnix-a1b2c3d4e5-their"* ]]
}

@test "apt remove: happy-path removes metapackage and runs pre_remove/post_remove hooks" {
	cat >"$WORK/app.conf" <<EOF
NAME=app
VERSION="1.0"
DESC="test profile"
DEPS="curl"
pre_remove() { touch "$BATS_TEST_TMPDIR/apt_pre_rm"; }
post_remove() { touch "$BATS_TEST_TMPDIR/apt_post_rm"; }
TAGS="pkg"
EOF
	export MOCK_INSTALLED="pnix-deadbeef00-app"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-app"

	run "$PNIX_ROOT/drivers/apt/aptix-remove.sh" "$WORK/app.conf"
	[ "$status" -eq 0 ]
	grep -q 'apt-get purge -y pnix-deadbeef00-app$' "$BATS_TEST_TMPDIR/backend-args"
	[ -f "$BATS_TEST_TMPDIR/apt_pre_rm" ]
	[ -f "$BATS_TEST_TMPDIR/apt_post_rm" ]
}

@test "apt remove: skips removal when metapackage is not installed" {
	make_conf "$WORK/app.conf"
	export MOCK_INSTALLED=""
	export MOCK_MANUAL_PKGS=""

	run "$PNIX_ROOT/drivers/apt/aptix-remove.sh" "$WORK/app.conf"
	[ "$status" -eq 0 ]
	! grep -q 'apt-get purge' "$BATS_TEST_TMPDIR/backend-args"
}

@test "apt remove: removes PRE_DEPS helpers in reverse order" {
	make_conf "$WORK/app.conf"
	export MOCK_INSTALLED="pnix-deadbeef00-app pnix-deadbeef00-app-r1 pnix-deadbeef00-app-r2"
	export MOCK_MANUAL_PKGS="$MOCK_INSTALLED"

	run "$PNIX_ROOT/drivers/apt/aptix-remove.sh" "$WORK/app.conf"
	[ "$status" -eq 0 ]
	local l_main l_r2 l_r1
	l_main=$(grep -n 'apt-get purge -y pnix-deadbeef00-app$' "$BATS_TEST_TMPDIR/backend-args" | cut -d: -f1)
	l_r2=$(grep -n 'apt-get purge -y pnix-deadbeef00-app-r2$' "$BATS_TEST_TMPDIR/backend-args" | cut -d: -f1)
	l_r1=$(grep -n 'apt-get purge -y pnix-deadbeef00-app-r1$' "$BATS_TEST_TMPDIR/backend-args" | cut -d: -f1)
	[ -n "$l_main" ] && [ -n "$l_r2" ] && [ -n "$l_r1" ]
	[ "$l_main" -lt "$l_r2" ]
	[ "$l_r2" -lt "$l_r1" ]
}

@test "apt gc: --dry-run lists orphans without mutating" {
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-stale"
	export MOCK_ORPHANS="libfoo libbar"

	run "$PNIX_ROOT/drivers/apt/aptix-gc.sh" --dry-run
	[ "$status" -eq 0 ]
	[[ "$output" == *"pnix-deadbeef00-stale"* ]]
	[[ "$output" == *"- libfoo"* ]]
	[[ "$output" == *"- libbar"* ]]
	! grep -q 'apt-get purge' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'apt-get autoremove --purge' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'apt-get clean' "$BATS_TEST_TMPDIR/backend-args"
}

@test "apt gc: removes stale metapackage with forwarded flags, cleans orphans and cache" {
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-stale"

	run "$PNIX_ROOT/drivers/apt/aptix-gc.sh" -y -- --simulate
	[ "$status" -eq 0 ]
	grep -q 'apt-get purge -y --simulate pnix-deadbeef00-stale$' "$BATS_TEST_TMPDIR/backend-args"
	grep -q 'apt-get autoremove --purge -y$' "$BATS_TEST_TMPDIR/backend-args"
	grep -q 'apt-get clean$' "$BATS_TEST_TMPDIR/backend-args"
}

@test "apt list & remove: trailing non-ii dpkg-query row does not fail" {
	make_conf "$WORK/app.conf"
	local stub="$BATS_TEST_TMPDIR/qbin"
	mkdir -p "$stub"
	cat >"$stub/dpkg-query" <<'EOF'
#!/usr/bin/env bash
printf 'pnix-deadbeef00-app\tii \n'
printf 'residual-pkg\trc \n'
EOF
	chmod +x "$stub/dpkg-query"

	PATH="$stub:$PATH" run "$PNIX_ROOT/drivers/apt/aptix-list.sh"
	[ "$status" -eq 0 ]
	[[ "$output" != *"Command failed"* ]]

	PATH="$stub:$PATH" run "$PNIX_ROOT/drivers/apt/aptix-remove.sh" "$WORK/app.conf"
	[ "$status" -eq 0 ]
	[[ "$output" != *"Command failed"* ]]
}

@test "apt list/why/remove: handled user errors exit 1 without ERR stack trace" {
	run "$PNIX_ROOT/drivers/apt/aptix-list.sh" --unknown-opt
	[ "$status" -eq 1 ]
	[[ "$output" != *"Command failed"* ]]
	[[ "$output" != *"Aborting"* ]]

	run "$PNIX_ROOT/drivers/apt/aptix-why.sh"
	[ "$status" -eq 1 ]
	[[ "$output" != *"Command failed"* ]]
	[[ "$output" != *"Aborting"* ]]

	run "$PNIX_ROOT/drivers/apt/aptix-remove.sh" "$WORK/missing.conf"
	[ "$status" -eq 1 ]
	[[ "$output" != *"Command failed"* ]]
	[[ "$output" != *"Aborting"* ]]
}

@test "apt: modifying hooks or assets invalidates digest and triggers rebuild" {
	mkdir -p "$WORK/app/assets"
	make_conf "$WORK/app/app.conf" app "dep-a"
	cat >"$WORK/app/app-hooks.sh" <<'EOF'
post_install() { :; }
EOF
	printf 'v1\n' >"$WORK/app/assets/file.txt"

	run_apt "$WORK/app/app.conf"
	[ "$status" -eq 0 ]
	export MOCK_PKG_INSTALLED=1 MOCK_PKG_VERSION="1.0.1700000000"

	local before after
	before="$(grep -c '^equivs-build ' "$BATS_TEST_TMPDIR/backend-args")"
	run_apt "$WORK/app/app.conf"
	[ "$status" -eq 0 ]
	[ "$(grep -c '^equivs-build ' "$BATS_TEST_TMPDIR/backend-args")" -eq "$before" ]

	printf 'post_install() { echo changed; }\n' >"$WORK/app/app-hooks.sh"
	run_apt "$WORK/app/app.conf"
	[ "$status" -eq 0 ]
	after="$(grep -c '^equivs-build ' "$BATS_TEST_TMPDIR/backend-args")"
	[ "$after" -gt "$before" ]

	before="$after"
	printf 'v2\n' >"$WORK/app/assets/file.txt"
	run_apt "$WORK/app/app.conf"
	[ "$status" -eq 0 ]
	after="$(grep -c '^equivs-build ' "$BATS_TEST_TMPDIR/backend-args")"
	[ "$after" -gt "$before" ]
}

@test "apt: embeds 0644 .meta in equivs control with owner and distro metadata" {
	make_conf "$WORK/app.conf"
	run_apt "$WORK/app.conf"
	[ "$status" -eq 0 ]
	local control="$BATS_TEST_TMPDIR/apt-control.pnix-deadbeef00-app"
	local meta="$BATS_TEST_TMPDIR/apt-meta.pnix-deadbeef00-app"
	[ -f "$control" ]
	[ -f "$meta" ]
	grep -q '^Files: pnix-deadbeef00-app\.meta /usr/share/pnix/packages/$' "$control"
	[ "$(stat -c '%a' "$meta")" = "644" ]
	grep -q '^OWNER_UID=' "$meta"
	grep -q '^TOKEN=deadbeef00$' "$meta"
	grep -q '^PROFILE=app$' "$meta"
	grep -q '^DISTRO=debian$' "$meta"
}

@test "apt: failed main install rolls back the PRE_DEPS helper installed in this run" {
	cat >"$WORK/app.conf" <<'EOF'
NAME=app
VERSION="1.0"
DESC="demo desc"
DEPS="main-dep"
PRE_DEPS="
  repo-a
"
TAGS="pnix"
EOF
	export MOCK_FAIL_MATCH="pnix-deadbeef00-app_1.0.1700000000_all.deb"

	run_apt "$WORK/app.conf"
	[ "$status" -ne 0 ]

	local args="$BATS_TEST_TMPDIR/backend-args" install_main purge_r1
	grep -q 'apt-get purge -y pnix-deadbeef00-app-r1$' "$args"
	install_main=$(grep -n 'apt-get install -y .*pnix-deadbeef00-app_1.0.1700000000_all.deb' "$args" | cut -d: -f1)
	purge_r1=$(grep -n 'apt-get purge -y pnix-deadbeef00-app-r1$' "$args" | cut -d: -f1)
	[ -n "$install_main" ] && [ -n "$purge_r1" ]
	[ "$purge_r1" -gt "$install_main" ]
}
