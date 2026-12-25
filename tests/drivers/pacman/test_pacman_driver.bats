#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pacman backend driver tests: PKGBUILD, PRE_DEPS, query, update, force, and arch init.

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
	export PNIX_FORCE_DISTRO=arch
	export PNIX_FORCE_BACKEND=pacman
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

make_arch_template() {
	mkdir -p "$PNIX_ROOT/templates/arch"
	cat >"$PNIX_ROOT/templates/arch/pnix-profile.conf.template" <<'EOF'
NAME="__NAME__"
VERSION="9.9"
DESC="from template"
DEPS="
  foo
"
TAGS="pnix metapackage"
ARCH="any"
EOF
}

run_pacman() {
	run "$PNIX_ROOT/drivers/pacman/pacmanix-install.sh" "$1"
}

@test "pacman: PKGBUILD normalizes DEPS and writes metadata" {
	make_conf "$WORK/app.conf"
	run_pacman "$WORK/app.conf"
	[ "$status" -eq 0 ]
	local pkgbuild="$BATS_TEST_TMPDIR/PKGBUILD.pnix-deadbeef00-app"
	[ -f "$pkgbuild" ]
	grep -q '^pkgname=pnix-deadbeef00-app$' "$pkgbuild"
	grep -q '^pkgver=1.0.1700000000$' "$pkgbuild"
	grep -q '^depends=(foo bar>=2.0 baz)$' "$pkgbuild"
	grep -q "^license=('MPL-2.0')$" "$pkgbuild"
	grep -q "^groups=('pnix-deadbeef00')$" "$pkgbuild"
	grep -q 'pacman -U --noconfirm .*pnix-deadbeef00-app-1.0.1700000000-1-any.pkg.tar.zst' \
		"$BATS_TEST_TMPDIR/backend-args"
}

@test "pacman: PRE_DEPS stages normalize and install first" {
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
	run_pacman "$WORK/app.conf"
	[ "$status" -eq 0 ]
	local base="$BATS_TEST_TMPDIR" args="$BATS_TEST_TMPDIR/backend-args" r1 r2 main
	grep -q '^depends=(repo-a)$' "$base/PKGBUILD.pnix-deadbeef00-app-r1"
	grep -q '^depends=(repo-b>=2.0)$' "$base/PKGBUILD.pnix-deadbeef00-app-r2"
	grep -q '^depends=(main-dep)$' "$base/PKGBUILD.pnix-deadbeef00-app"
	r1=$(grep -n 'pacman -U --noconfirm .*pnix-deadbeef00-app-r1-1.0.1700000000-1-any.pkg.tar.zst' "$args" | cut -d: -f1)
	r2=$(grep -n 'pacman -U --noconfirm .*pnix-deadbeef00-app-r2-1.0.1700000000-1-any.pkg.tar.zst' "$args" | cut -d: -f1)
	main=$(grep -n 'pacman -U --noconfirm .*pnix-deadbeef00-app-1.0.1700000000-1-any.pkg.tar.zst' "$args" | cut -d: -f1)
	[ -n "$r1" ] && [ -n "$r2" ] && [ -n "$main" ]
	[ "$r1" -lt "$r2" ]
	[ "$r2" -lt "$main" ]
}

@test "pacman: unchanged profile is skipped on the second run" {
	make_conf "$WORK/app.conf"
	run_pacman "$WORK/app.conf"
	[ "$status" -eq 0 ]
	local before
	before="$(grep -c '^\(makepkg\|pacman -U\)' "$BATS_TEST_TMPDIR/backend-args")"
	export MOCK_PKG_INSTALLED=1 MOCK_PKG_VERSION="1.0.1700000000-1"
	run_pacman "$WORK/app.conf"
	[ "$status" -eq 0 ]
	[[ "$output" == *"up to date"* ]]
	[ "$(grep -c '^\(makepkg\|pacman -U\)' "$BATS_TEST_TMPDIR/backend-args")" -eq "$before" ]
}

@test "pacman: --no-hooks is consumed, not forwarded" {
	make_conf "$WORK/app.conf"
	run "$PNIX_ROOT/drivers/pacman/pacmanix-install.sh" --no-hooks "$WORK/app.conf"
	[ "$status" -eq 0 ]
	! grep -q -- '--no-hooks' "$BATS_TEST_TMPDIR/backend-args"
}

@test "query pacman: --installed prints name and version" {
	local stub="$BATS_TEST_TMPDIR/qbin"
	mkdir -p "$stub"
	cat >"$stub/pacman" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  -Q) printf 'foo 1.0-1\nbar 2.0-1\n' ;;
  *) exit 1 ;;
esac
EOF
	chmod +x "$stub/pacman"
	PATH="$stub:$PATH" run "$PNIX_ROOT/drivers/pacman/pacmanix-query.sh" --installed
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = $'foo\t1.0-1' ]
	[ "${lines[1]}" = $'bar\t2.0-1' ]
}

@test "query pacman: --manual uses pacman -Qeq" {
	local stub="$BATS_TEST_TMPDIR/qbin"
	mkdir -p "$stub"
	cat >"$stub/pacman" <<'EOF'
#!/usr/bin/env bash
[ "$1" = "-Qeq" ] || exit 1
printf 'foo\n'
EOF
	chmod +x "$stub/pacman"
	PATH="$stub:$PATH" run "$PNIX_ROOT/drivers/pacman/pacmanix-query.sh" --manual
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = "foo" ]
}

@test "query pacman: unknown mode exits non-zero" {
	run "$PNIX_ROOT/drivers/pacman/pacmanix-query.sh" --bad
	[ "$status" -ne 0 ]
}

@test "update: pacman uses pacman -Syu" {
	make_conf "$WORK/app.conf" app "dep-a dep-b"
	run_pacman "$WORK/app.conf"
	[ "$status" -eq 0 ]
	export MOCK_PKG_INSTALLED=1 MOCK_PKG_VERSION="1.0.1700000000-1"
	local before after
	before="$(wc -l <"$BATS_TEST_TMPDIR/backend-args")"
	PNIX_UPDATE=1 run "$PNIX_ROOT/drivers/pacman/pacmanix-install.sh" "$WORK/app.conf"
	[ "$status" -eq 0 ]
	after="$BATS_TEST_TMPDIR/after"
	tail -n +$((before + 1)) "$BATS_TEST_TMPDIR/backend-args" >"$after"
	! grep -q 'makepkg' "$after"
	grep -q 'pacman -Syu --noconfirm' "$after"
}

@test "force-reinstall: pacman bypasses up-to-date skip and runs pacman -U" {
	make_profile arch archapp
	run "$PNIX_ROOT/bin/pnix-install.sh" archapp
	[ "$status" -eq 0 ]
	local rec ver
	rec="$(pnix_record_get "pnix-deadbeef00-archapp")"
	ver="${rec#* }"

	rm -f "$BATS_TEST_TMPDIR/backend-args"
	export MOCK_INSTALLED="pnix-deadbeef00-archapp"
	export MOCK_PKG_VERSION="${ver}"
	run "$PNIX_ROOT/bin/pnix-install.sh" -f archapp
	[ "$status" -eq 0 ]
	grep -q -- 'pacman -U --noconfirm ' "$BATS_TEST_TMPDIR/backend-args"
}

@test "list backend: pacman indexes profiles once and uses the installed set" {
	mkdir -p "$PNIX_ROOT/profiles/arch"
	make_conf "$PNIX_ROOT/profiles/arch/foo.conf" foo "a b"
	export MOCK_EXPLICIT_PKGS="pnix-deadbeef00-foo"
	export MOCK_INSTALLED="pnix-deadbeef00-foo"
	run "$PNIX_ROOT/bin/pnix-list.sh" --installed
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -Eq '^foo +'
	[[ "$output" == *"no-meta"* ]]
	[[ "$output" == *"test profile"* ]]
}

@test "why backend: pacman uses one installed query" {
	mkdir -p "$PNIX_ROOT/profiles/arch"
	make_conf "$PNIX_ROOT/profiles/arch/devtools.conf" devtools "gcc"
	export MOCK_INSTALLED="pnix-deadbeef00-devtools"
	run "$PNIX_ROOT/bin/pnix-why.sh" gcc
	[ "$status" -eq 0 ]
	[[ "$output" == *"Active"* ]]
}

@test "why backend: pacman reports PRE_DEPS stage and not-found" {
	mkdir -p "$PNIX_ROOT/profiles/arch"
	cat >"$PNIX_ROOT/profiles/arch/staged.conf" <<'EOF'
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
	run "$PNIX_ROOT/drivers/pacman/pacmanix-why.sh" stage-one-pkg
	[ "$status" -eq 0 ]
	[[ "$output" == *"Profile : staged"* ]]
	[[ "$output" == *"Stage   : 1"* ]]
	[[ "$output" == *"Active"* ]]

	run "$PNIX_ROOT/drivers/pacman/pacmanix-why.sh" nonexistent-pkg-xyz
	[ "$status" -eq 0 ]
	[[ "$output" == *"No profile declares package 'nonexistent-pkg-xyz'."* ]]
}

@test "list backend: pacman rejects unknown option and prints --all-tokens table" {
	run "$PNIX_ROOT/drivers/pacman/pacmanix-list.sh" --bad-opt
	[ "$status" -ne 0 ]

	mkdir -p "$PNIX_ROOT/profiles/arch"
	make_conf "$PNIX_ROOT/profiles/arch/foo.conf" foo "a b"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-deadbeef00-foo.meta" \
		pnix-deadbeef00-foo foo deadbeef00 1000 usera \
		"2026-01-01T00:00:00Z" "2026-01-01T00:00:00Z" "arch"
	export MOCK_EXPLICIT_PKGS="pnix-deadbeef00-foo"
	export MOCK_INSTALLED="pnix-deadbeef00-foo"
	run "$PNIX_ROOT/drivers/pacman/pacmanix-list.sh" --all-tokens
	[ "$status" -eq 0 ]
	[[ "$output" == *"NAME"* ]]
	[[ "$output" == *"OWNER"* ]]
	[[ "$output" == *"TOKEN"* ]]
	[[ "$output" == *"pnix-deadbeef00-foo"* ]]
	[[ "$output" == *"usera(1000)"* ]]
	[[ "$output" == *"deadbeef00"* ]]
	[[ "$output" == *"Active"* ]]
}

@test "init arch: missing template fails without creating a profile" {
	rm -rf "$PNIX_ROOT/templates/arch"
	run "$PNIX_ROOT/drivers/pacman/pacmanix-init.sh" -o myapp.conf
	[ "$status" -ne 0 ]
	[ ! -e "$PNIX_ROOT/cached_profiles/arch/myapp" ]
	[[ "$output" == *"pnix-profile.conf.template"* ]]
	[[ "$output" == *"templates/arch"* ]]
}

@test "init arch: template is used and ARCH is any" {
	make_arch_template
	run "$PNIX_ROOT/drivers/pacman/pacmanix-init.sh" -o myapp.conf
	[ "$status" -eq 0 ]
	local conf="$PNIX_ROOT/cached_profiles/arch/myapp/myapp.conf"
	[ -f "$conf" ]
	grep -q '^VERSION="9.9"' "$conf"
	grep -q '^ARCH="any"' "$conf"
}

@test "pacman ownership: refuses Case D install and Case C/D remove with root pacman hint" {
	export PNIX_FAKE_UID=1001
	export PNIX_FAKE_USER=userb
	cat >"$WORK/shared.conf" <<EOF
NAME=shared
VERSION="1.0"
DESC="shared"
DEPS="curl"
pre_install() { touch "$BATS_TEST_TMPDIR/pac_inst_hook"; }
pre_remove() { touch "$BATS_TEST_TMPDIR/pac_rm_hook"; }
TAGS="pkg"
EOF
	export MOCK_INSTALLED="pnix-deadbeef00-shared"
	export MOCK_EXPLICIT_PKGS="pnix-deadbeef00-shared"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-deadbeef00-shared.meta" \
		pnix-deadbeef00-shared shared deadbeef00 1000 usera \
		"2026-01-01T00:00:00Z" "2026-01-01T00:00:00Z" "arch"

	run "$PNIX_ROOT/drivers/pacman/pacmanix-install.sh" "$WORK/shared.conf"
	[ "$status" -ne 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/pac_inst_hook" ]
	[[ "$output" == *"other-user:usera(1000)"* ]]
	[[ "$output" == *"pacman -Rn --noconfirm pnix-deadbeef00-shared"* ]]

	run "$PNIX_ROOT/drivers/pacman/pacmanix-remove.sh" "$WORK/shared.conf"
	[ "$status" -ne 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/pac_rm_hook" ]
	[[ "$output" == *"other-user:usera(1000)"* ]]
	[[ "$output" == *"pacman -Rn --noconfirm pnix-deadbeef00-shared"* ]]
}

@test "pacman gc parity: fixes pnix-* normal GC bug, supports -f -y and per-pkg --token C/D guard" {
	export PNIX_FAKE_UID=1001
	export PNIX_FAKE_USER=userb
	export PNIX_DISTRO=arch
	export PNIX_BACKEND=pacman
	export PNIX_STATE_DIR="$BATS_TEST_TMPDIR/state"
	unset PNIX_STATE_FILE
	pnix_state_prepare

	mkdir -p "$PNIX_LOCAL_PROFILES_ROOT/profiles/arch" "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/arch/desired"
	make_conf "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/arch/desired/desired.conf" desired "curl"
	ln -sfn "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/arch/desired" "$PNIX_LOCAL_PROFILES_ROOT/profiles/arch/desired"

	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-deadbeef00-dcase.meta" pnix-deadbeef00-dcase dcase deadbeef00 1000 usera "2026-01-01T00:00:00Z" "2026-01-01T00:00:00Z" "arch"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-1111111111-desired.meta" pnix-1111111111-desired desired 1111111111 1001 userb "2026-01-01T00:00:00Z" "2026-01-01T00:00:00Z" "arch"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-1111111111-unmanaged.meta" pnix-1111111111-unmanaged unmanaged 1111111111 1001 userb "2026-01-01T00:00:00Z" "2026-01-01T00:00:00Z" "arch"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-a1b2c3d4e5-their.meta" pnix-a1b2c3d4e5-their their a1b2c3d4e5 1000 usera "2026-01-01T00:00:00Z" "2026-01-01T00:00:00Z" "arch"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-a1b2c3d4e5-mine.meta" pnix-a1b2c3d4e5-mine mine a1b2c3d4e5 1001 userb "2026-01-01T00:00:00Z" "2026-01-01T00:00:00Z" "arch"

	export MOCK_INSTALLED="pnix-deadbeef00-stale pnix-deadbeef00-dcase pnix-1111111111-desired pnix-1111111111-unmanaged pnix-2222222222-legacy pnix-a1b2c3d4e5-their pnix-a1b2c3d4e5-mine"
	export MOCK_EXPLICIT_PKGS="$MOCK_INSTALLED"

	run "$PNIX_ROOT/bin/pnix-gc.sh" -y
	[ "$status" -eq 0 ]
	grep -q 'pacman -Rns --noconfirm pnix-deadbeef00-stale$' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-deadbeef00-dcase' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-1111111111-' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-2222222222-legacy' "$BATS_TEST_TMPDIR/backend-args"

	: >"$BATS_TEST_TMPDIR/backend-args"
	run "$PNIX_ROOT/bin/pnix-gc.sh" -f -y
	[ "$status" -eq 0 ]
	grep -q 'pacman -Rns --noconfirm .*pnix-1111111111-unmanaged' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-1111111111-desired' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-2222222222-legacy' "$BATS_TEST_TMPDIR/backend-args"

	: >"$BATS_TEST_TMPDIR/backend-args"
	run "$PNIX_ROOT/bin/pnix-gc.sh" --token a1b2c3d4e5 -y
	[ "$status" -eq 0 ]
	grep -q 'pacman -Rns --noconfirm pnix-a1b2c3d4e5-mine$' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-a1b2c3d4e5-their' "$BATS_TEST_TMPDIR/backend-args"
	[[ "$output" == *"pacman -Rn --noconfirm pnix-a1b2c3d4e5-their"* ]]
}

@test "pacman remove: happy-path removes metapackage and runs pre_remove/post_remove hooks" {
	cat >"$WORK/app.conf" <<EOF
NAME=app
VERSION="1.0"
DESC="test profile"
DEPS="curl"
pre_remove() { touch "$BATS_TEST_TMPDIR/pac_pre_rm"; }
post_remove() { touch "$BATS_TEST_TMPDIR/pac_post_rm"; }
TAGS="pkg"
EOF
	export MOCK_INSTALLED="pnix-deadbeef00-app"
	export MOCK_EXPLICIT_PKGS="pnix-deadbeef00-app"

	run "$PNIX_ROOT/drivers/pacman/pacmanix-remove.sh" "$WORK/app.conf"
	[ "$status" -eq 0 ]
	grep -q 'pacman -Rn --noconfirm pnix-deadbeef00-app$' "$BATS_TEST_TMPDIR/backend-args"
	[ -f "$BATS_TEST_TMPDIR/pac_pre_rm" ]
	[ -f "$BATS_TEST_TMPDIR/pac_post_rm" ]
}

@test "pacman remove: skips removal when metapackage is not installed" {
	make_conf "$WORK/app.conf"
	export MOCK_INSTALLED=""
	export MOCK_EXPLICIT_PKGS=""

	run "$PNIX_ROOT/drivers/pacman/pacmanix-remove.sh" "$WORK/app.conf"
	[ "$status" -eq 0 ]
	! grep -q 'pacman -Rn' "$BATS_TEST_TMPDIR/backend-args"
}

@test "pacman remove: removes PRE_DEPS helpers in reverse order" {
	make_conf "$WORK/app.conf"
	export MOCK_INSTALLED="pnix-deadbeef00-app pnix-deadbeef00-app-r1 pnix-deadbeef00-app-r2"
	export MOCK_EXPLICIT_PKGS="$MOCK_INSTALLED"

	run "$PNIX_ROOT/drivers/pacman/pacmanix-remove.sh" "$WORK/app.conf"
	[ "$status" -eq 0 ]
	local l_main l_r2 l_r1
	l_main=$(grep -n 'pacman -Rn --noconfirm pnix-deadbeef00-app$' "$BATS_TEST_TMPDIR/backend-args" | cut -d: -f1)
	l_r2=$(grep -n 'pacman -Rn --noconfirm pnix-deadbeef00-app-r2$' "$BATS_TEST_TMPDIR/backend-args" | cut -d: -f1)
	l_r1=$(grep -n 'pacman -Rn --noconfirm pnix-deadbeef00-app-r1$' "$BATS_TEST_TMPDIR/backend-args" | cut -d: -f1)
	[ -n "$l_main" ] && [ -n "$l_r2" ] && [ -n "$l_r1" ]
	[ "$l_main" -lt "$l_r2" ]
	[ "$l_r2" -lt "$l_r1" ]
}

@test "pacman gc: --dry-run lists orphans without mutating" {
	export MOCK_EXPLICIT_PKGS="pnix-deadbeef00-stale"
	export MOCK_ORPHANS="libfoo libbar"

	run "$PNIX_ROOT/drivers/pacman/pacmanix-gc.sh" --dry-run
	[ "$status" -eq 0 ]
	[[ "$output" == *"pnix-deadbeef00-stale"* ]]
	[[ "$output" == *"- libfoo"* ]]
	[[ "$output" == *"- libbar"* ]]
	! grep -q 'pacman -Rns' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pacman -Sc' "$BATS_TEST_TMPDIR/backend-args"
}

@test "pacman gc: forwards backend flags, handles empty vs non-empty orphans, and cleans cache" {
	export MOCK_EXPLICIT_PKGS="pnix-deadbeef00-stale"
	export MOCK_ORPHANS=""

	run "$PNIX_ROOT/drivers/pacman/pacmanix-gc.sh" -y -- --debug
	[ "$status" -eq 0 ]
	grep -q 'pacman -Rns --noconfirm --debug pnix-deadbeef00-stale$' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pacman -Rns --noconfirm$' "$BATS_TEST_TMPDIR/backend-args"
	grep -q 'pacman -Sc --noconfirm$' "$BATS_TEST_TMPDIR/backend-args"

	: >"$BATS_TEST_TMPDIR/backend-args"
	export MOCK_EXPLICIT_PKGS=""
	export MOCK_ORPHANS="libfoo libbar"

	run "$PNIX_ROOT/drivers/pacman/pacmanix-gc.sh" -y
	[ "$status" -eq 0 ]
	grep -q 'pacman -Rns --noconfirm libfoo libbar$' "$BATS_TEST_TMPDIR/backend-args"
	grep -q 'pacman -Sc --noconfirm$' "$BATS_TEST_TMPDIR/backend-args"
}

@test "pacman list/why/remove: handled user errors exit 1 without ERR stack trace" {
	run "$PNIX_ROOT/drivers/pacman/pacmanix-list.sh" --unknown-opt
	[ "$status" -eq 1 ]
	[[ "$output" != *"Command failed"* ]]
	[[ "$output" != *"Aborting"* ]]

	run "$PNIX_ROOT/drivers/pacman/pacmanix-why.sh"
	[ "$status" -eq 1 ]
	[[ "$output" != *"Command failed"* ]]
	[[ "$output" != *"Aborting"* ]]

	run "$PNIX_ROOT/drivers/pacman/pacmanix-remove.sh" "$WORK/missing.conf"
	[ "$status" -eq 1 ]
	[[ "$output" != *"Command failed"* ]]
	[[ "$output" != *"Aborting"* ]]
}

@test "pacman: modifying hooks or assets invalidates digest and triggers rebuild" {
	mkdir -p "$WORK/app/assets"
	make_conf "$WORK/app/app.conf" app "dep-a"
	cat >"$WORK/app/app-hooks.sh" <<'EOF'
post_install() { :; }
EOF
	printf 'v1\n' >"$WORK/app/assets/file.txt"

	run_pacman "$WORK/app/app.conf"
	[ "$status" -eq 0 ]
	export MOCK_PKG_INSTALLED=1 MOCK_PKG_VERSION="1.0.1700000000-1"

	local before after
	before="$(grep -c '^makepkg ' "$BATS_TEST_TMPDIR/backend-args")"
	run_pacman "$WORK/app/app.conf"
	[ "$status" -eq 0 ]
	[ "$(grep -c '^makepkg ' "$BATS_TEST_TMPDIR/backend-args")" -eq "$before" ]

	printf 'post_install() { echo changed; }\n' >"$WORK/app/app-hooks.sh"
	run_pacman "$WORK/app/app.conf"
	[ "$status" -eq 0 ]
	after="$(grep -c '^makepkg ' "$BATS_TEST_TMPDIR/backend-args")"
	[ "$after" -gt "$before" ]

	before="$after"
	printf 'v2\n' >"$WORK/app/assets/file.txt"
	run_pacman "$WORK/app/app.conf"
	[ "$status" -eq 0 ]
	after="$(grep -c '^makepkg ' "$BATS_TEST_TMPDIR/backend-args")"
	[ "$after" -gt "$before" ]
}

@test "pacman: embeds 0644 .meta in PKGBUILD without colliding /usr/share/pnix files across profiles" {
	make_conf "$WORK/app1.conf" app1 "dep-a"
	make_conf "$WORK/app2.conf" app2 "dep-b"
	run_pacman "$WORK/app1.conf"
	[ "$status" -eq 0 ]
	run_pacman "$WORK/app2.conf"
	[ "$status" -eq 0 ]

	local p
	for p in app1 app2; do
		local pkg="pnix-deadbeef00-${p}"
		local pkgbuild="$BATS_TEST_TMPDIR/PKGBUILD.${pkg}"
		local meta="$BATS_TEST_TMPDIR/pacman-meta.${pkg}"
		[ -f "$pkgbuild" ]
		[ -f "$meta" ]
		grep -q "^source=(\"${pkg}\\.meta\")$" "$pkgbuild"
		grep -q "^sha256sums=('SKIP')$" "$pkgbuild"
		grep -q "install -Dm644 \"\${srcdir}/${pkg}\\.meta\" \"\$pkgdir/usr/share/pnix/packages/${pkg}\\.meta\"" "$pkgbuild"
		! grep -q '/usr/share/pnix/metapackage' "$pkgbuild"
		! grep -q '/usr/share/pnix/description' "$pkgbuild"
		[ "$(stat -c '%a' "$meta")" = "644" ]
		grep -q '^OWNER_UID=' "$meta"
		grep -q '^TOKEN=deadbeef00$' "$meta"
		grep -q "^PROFILE=${p}$" "$meta"
		grep -q '^DISTRO=arch$' "$meta"
	done
}

@test "pacman: records pkgver-1 for pacman -Q idempotency" {
	make_conf "$WORK/app.conf"
	run_pacman "$WORK/app.conf"
	[ "$status" -eq 0 ]
	local rec
	rec="$(pnix_record_get "pnix-deadbeef00-app")"
	[ "${rec#* }" = "1.0.1700000000-1" ]
}

@test "pacman: failed main install rolls back the PRE_DEPS helper installed in this run" {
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
	export MOCK_FAIL_MATCH="pnix-deadbeef00-app-1.0.1700000000-1-any.pkg.tar.zst"

	run_pacman "$WORK/app.conf"
	[ "$status" -ne 0 ]

	local args="$BATS_TEST_TMPDIR/backend-args" install_main remove_r1
	grep -q 'pacman -Rn --noconfirm pnix-deadbeef00-app-r1$' "$args"
	install_main=$(grep -n 'pacman -U --noconfirm .*pnix-deadbeef00-app-1.0.1700000000-1-any.pkg.tar.zst' "$args" | cut -d: -f1)
	remove_r1=$(grep -n 'pacman -Rn --noconfirm pnix-deadbeef00-app-r1$' "$args" | cut -d: -f1)
	[ -n "$install_main" ] && [ -n "$remove_r1" ]
	[ "$remove_r1" -gt "$install_main" ]
}
