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
	export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
	SRC="$PNIX_SRC_DIR"
	ARGS="$BATS_TEST_TMPDIR/src-args"
	# Provide the upstream xbps-src-tools profile in the sandbox.
	if [ -d "$PROFILES_ROOT/cached_profiles/void/xbps-src-tools" ]; then
		cp -a "$PROFILES_ROOT/cached_profiles/void/xbps-src-tools" \
			"$PNIX_ROOT/local/cached_profiles/void/xbps-src-tools"
	fi
}

teardown() {
	pnix_test_assert_clean_repo
}

make_conf() {
	local path="$1" name="${2:-myapp}" extra="${3:-}"
	cat >"$path" <<EOF
NAME="$name"
VERSION="1.0"
DESC="test profile"
DEPS="base-pkg"
TAGS="pnix"
$extra
EOF
}

make_checkout() {
	local dir="$1"
	mkdir -p "$dir/etc"
	cp "$PNIX_TESTS_DIR/mocks/xbps-src" "$dir/xbps-src"
	chmod +x "$dir/xbps-src"
}

# Build a local git repo that can be cloned without network.
make_src_repo() {
	local repo="$BATS_TEST_TMPDIR/void-packages-src"
	mkdir -p "$repo"
	cp "$PNIX_TESTS_DIR/mocks/xbps-src" "$repo/xbps-src"
	chmod +x "$repo/xbps-src"
	git -C "$repo" init -q
	git -C "$repo" add .
	git -C "$repo" -c user.email=test@example.com -c user.name=test commit -qm init
	printf 'file://%s\n' "$repo"
}

@test "src: profiles without SRC_DEPS never call xbps-src" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ ! -e "$ARGS" ] || ! grep -q 'xbps-src' "$ARGS"
}

@test "src: invalid SRC_DEPS names abort the install" {
	make_conf "$WORK/myapp.conf" myapp 'SRC_DEPS="brave-bin>=1"'
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Invalid SRC_DEPS entry"* ]]
}

@test "src: SRC_DEPS are added to DEPS and built/installed in order" {
	make_checkout "$SRC"
	make_conf "$WORK/myapp.conf" myapp 'SRC_DEPS="brave-bin"'
	export MOCK_SRC_NONFREE="brave-bin"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	grep -q 'pkg brave-bin' "$ARGS"
	grep -q -- 'xbps-install -y --repository=.*xbps-binpkgs brave-bin' "$BATS_TEST_TMPDIR/backend-args"
	grep -q -- '-D .*brave-bin>=0' "$BATS_TEST_TMPDIR/backend-args"
	grep -q 'pnix-deadbeef00-xbps-src-tools' "$BATS_TEST_TMPDIR/backend-args"
}

@test "src: source packages become automatic dependencies of the metapackage" {
	make_checkout "$SRC"
	make_conf "$WORK/myapp.conf" myapp 'SRC_DEPS="brave-bin"'
	# The mock backend does not track installed state: after the source build
	# brave-bin is installed, so report it as installed.
	export MOCK_INSTALLED="brave-bin"
	export MOCK_PKG_VERSIONS="brave-bin=1.2.3_1"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	grep -q 'xbps-pkgdb -m auto brave-bin' "$BATS_TEST_TMPDIR/backend-args"
	# Only after the metapackage that depends on it is installed.
	meta_line="$(grep -n 'pnix-deadbeef00-myapp$' "$BATS_TEST_TMPDIR/backend-args" | tail -n 1 | cut -d: -f1)"
	pkgdb_line="$(grep -n 'xbps-pkgdb -m auto brave-bin' "$BATS_TEST_TMPDIR/backend-args" | tail -n 1 | cut -d: -f1)"
	[ -n "$meta_line" ]
	[ -n "$pkgdb_line" ]
	[ "$pkgdb_line" -gt "$meta_line" ]
}

@test "src: a source package already marked automatic is left alone" {
	make_checkout "$SRC"
	make_conf "$WORK/myapp.conf" myapp 'SRC_DEPS="brave-bin"'
	export MOCK_AUTOMATIC_PKGS="brave-bin"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	! grep -q 'xbps-pkgdb' "$BATS_TEST_TMPDIR/backend-args"
}

@test "src: an up-to-date profile still fixes a manual source package" {
	make_checkout "$SRC"
	make_conf "$WORK/myapp.conf" myapp 'SRC_DEPS="brave-bin"'
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	meta_ver="$(sed -n 's/^BUILD pnix-deadbeef00-myapp [^ ]* //p' "$PNIX_ROOT/.pnix.state")"
	rm -f "$BATS_TEST_TMPDIR/backend-args"
	export MOCK_INSTALLED="brave-bin pnix-deadbeef00-myapp"
	export MOCK_PKG_VERSIONS="brave-bin=1.2.3_1 pnix-deadbeef00-myapp=$meta_ver"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[[ "$output" == *"is up to date"* ]]
	grep -q 'xbps-pkgdb -m auto brave-bin' "$BATS_TEST_TMPDIR/backend-args"
}

@test "src: tooling profile is provisioned from upstream cached_profiles without template" {
	local profiles_repo="$BATS_TEST_TMPDIR/profiles-repo"
	mkdir -p "$profiles_repo/cached_profiles/void/xbps-src-tools" "$profiles_repo/templates/void"
	cp -a "$PROFILES_ROOT/cached_profiles/void/xbps-src-tools/xbps-src-tools.conf" \
		"$profiles_repo/cached_profiles/void/xbps-src-tools/xbps-src-tools.conf"
	rm -rf "$PNIX_ROOT/local/cached_profiles/void/xbps-src-tools" \
		"$PNIX_ROOT/templates/void/xbps-src-tools.conf.template"
	export PNIX_PROFILES_ROOT="$profiles_repo"
	export PNIX_LOCAL_PROFILES_ROOT="$profiles_repo/local"
	make_checkout "$SRC"
	make_conf "$WORK/myapp.conf" myapp 'SRC_DEPS="brave-bin"'
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ -L "$profiles_repo/local/profiles/void/xbps-src-tools" ]
	[ ! -e "$profiles_repo/local/cached_profiles/void/xbps-src-tools" ]
	grep -q 'pnix-deadbeef00-xbps-src-tools' "$BATS_TEST_TMPDIR/backend-args"
}

@test "src: missing xbps-src-tools profile fails clearly without template fallback" {
	rm -rf "$PNIX_ROOT/local/cached_profiles/void/xbps-src-tools"
	make_checkout "$SRC"
	make_conf "$WORK/myapp.conf" myapp 'SRC_DEPS="brave-bin"'
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
	[[ "$output" == *"xbps-src-tools"* ]]
	[[ "$output" == *"not found"* ]]
}

@test "src: an existing checkout is reused (no clone)" {
	make_checkout "$SRC"
	make_conf "$WORK/myapp.conf" myapp 'SRC_DEPS="brave-bin"'
	export PNIX_SRC_REPO="file://$BATS_TEST_TMPDIR/does-not-exist"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Reusing void-packages"* ]]
}

@test "src: a missing checkout is cloned with --depth=1" {
	repo="$(make_src_repo)"
	make_conf "$WORK/myapp.conf" myapp 'SRC_DEPS="brave-bin"'
	export PNIX_SRC_REPO="$repo"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ -x "$SRC/xbps-src" ]
	[ -d "$SRC/.git" ]
	grep -q 'binary-bootstrap' "$ARGS"
}

@test "src: a directory without xbps-src is rejected" {
	mkdir -p "$SRC"
	make_conf "$WORK/myapp.conf" myapp 'SRC_DEPS="brave-bin"'
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
	[[ "$output" == *"has no xbps-src"* ]]
}

@test "src: restricted config is temporary and restored" {
	make_checkout "$SRC"
	printf 'XBPS_MAKEJOBS=4\n' >"$SRC/etc/conf"
	before="$(sha256sum "$SRC/etc/conf" | awk '{print $1}')"
	make_conf "$WORK/myapp.conf" myapp 'SRC_DEPS="brave-bin"'
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	grep -q -- '-c pnix pkg brave-bin' "$ARGS"
	[ ! -e "$SRC/etc/conf.pnix" ]
	[ "$(sha256sum "$SRC/etc/conf" | awk '{print $1}')" = "$before" ]
}

@test "src: SRC_ALLOW_RESTRICTED=false skips etc/conf.pnix" {
	make_checkout "$SRC"
	make_conf "$WORK/myapp.conf" myapp 'SRC_DEPS="brave-bin"
SRC_ALLOW_RESTRICTED=false'
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ ! -e "$SRC/etc/conf.pnix" ]
	! grep -q -- '-c pnix' "$ARGS"
}

@test "src: a failed build still restores etc/conf.pnix" {
	make_checkout "$SRC"
	make_conf "$WORK/myapp.conf" myapp 'SRC_DEPS="brave-bin"'
	export MOCK_SRC_FAIL_BUILD=1
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
	[ ! -e "$SRC/etc/conf.pnix" ]
	[ ! -e "$BATS_TEST_TMPDIR/backend-args" ] || ! grep -q 'brave-bin' "$BATS_TEST_TMPDIR/backend-args"
}

@test "src: an up-to-date package is not rebuilt" {
	make_checkout "$SRC"
	make_conf "$WORK/myapp.conf" myapp 'SRC_DEPS="brave-bin"'
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	before="$(grep -c 'pkg brave-bin' "$ARGS")"
	export MOCK_INSTALLED="brave-bin" MOCK_PKG_VERSION="1.2.3_1"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ "$(grep -c 'pkg brave-bin' "$ARGS")" -eq "$before" ]
}

@test "src: SRC_KEEP_BINPKGS=false removes the package and prunes the index" {
	make_checkout "$SRC"
	export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
	make_conf "$WORK/myapp.conf" myapp 'SRC_DEPS="brave-bin"
SRC_KEEP_BINPKGS=false'
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ -z "$(find "$XDG_CACHE_HOME/pnix/xbps-binpkgs" -name 'brave-bin-*.xbps' 2>/dev/null)" ]
	grep -q 'xbps-rindex -c' "$BATS_TEST_TMPDIR/backend-args"
}

@test "src: SRC_CLEAN controls the post-build cleanup" {
	make_checkout "$SRC"
	make_conf "$WORK/myapp.conf" myapp 'SRC_DEPS="brave-bin"
SRC_CLEAN=none'
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	! grep -q ' clean' "$ARGS"

	rm -rf "$SRC" "$ARGS" "$BATS_TEST_TMPDIR/backend-args"
	make_checkout "$SRC"
	make_conf "$WORK/myapp2.conf" myapp2 'SRC_DEPS="brave-bin"
SRC_CLEAN=zap'
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp2.conf"
	[ "$status" -eq 0 ]
	grep -q ' zap' "$ARGS"
}

@test "src: a dirty checkout is never pulled in place" {
	make_checkout "$SRC"
	git -C "$SRC" init -q
	git -C "$SRC" add .
	git -C "$SRC" -c user.email=test@example.com -c user.name=test commit -qm init
	printf 'local change\n' >"$SRC/LOCAL"
	export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
	export PNIX_SRC_REPO="file://$SRC"
	make_conf "$WORK/myapp.conf" myapp 'SRC_DEPS="brave-bin"'
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ -f "$SRC/LOCAL" ]
	[[ "$output" == *"xbps-src-tmp"* ]]
}

@test "src: unknown template aborts before building" {
	make_checkout "$SRC"
	make_conf "$WORK/myapp.conf" myapp 'SRC_DEPS="ghost-pkg"'
	export MOCK_SRC_MISSING="ghost-pkg"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
	[[ "$output" == *"No template for 'ghost-pkg'"* ]]
	! grep -q 'pkg ghost-pkg' "$ARGS"
}

@test "src: why reports the xbps-src source of a package" {
	make_checkout "$SRC"
	make_conf "$PNIX_ROOT/profiles/void/desktop.conf" desktop 'SRC_DEPS="brave-bin"'
	run "$PNIX_ROOT/bin/pnix-why.sh" brave-bin
	[ "$status" -eq 0 ]
	[[ "$output" == *"Source  : xbps-src"* ]]
}

@test "gc: source cleanup is offered but defaults to no" {
	make_checkout "$SRC"
	run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]
	[ ! -e "$ARGS" ] || ! grep -q ' clean' "$ARGS"
	[ ! -e "$ARGS" ] || ! grep -q ' zap' "$ARGS"
}

@test "gc: -y, --yes, --assume-yes and --no-confirm accept both cleanup questions" {
	make_checkout "$SRC"
	for flag in -y --yes --assume-yes --no-confirm; do
		rm -f "$ARGS"
		run "$PNIX_ROOT/bin/pnix-gc.sh" "$flag"
		[ "$status" -eq 0 ]
		# Both answers are yes: purge (zap) supersedes the lighter clean.
		grep -q ' zap' "$ARGS"
		grep -q 'purge-distfiles' "$ARGS"
	done
}

@test "gc: --assume-no declines both cleanup questions" {
	make_checkout "$SRC"
	run "$PNIX_ROOT/bin/pnix-gc.sh" --assume-no
	[ "$status" -eq 0 ]
	[ ! -e "$ARGS" ] || ! grep -q ' clean' "$ARGS"
	[ ! -e "$ARGS" ] || ! grep -q ' zap' "$ARGS"
}

@test "gc: --assume-no wins over yes flags regardless of order" {
	make_checkout "$SRC"
	for args in "-y --assume-no" "--no-confirm --assume-no" "--assume-no -y"; do
		rm -f "$ARGS"
		# shellcheck disable=SC2086
		run "$PNIX_ROOT/bin/pnix-gc.sh" $args
		[ "$status" -eq 0 ]
		[[ "$output" == *"--assume-no wins"* ]]
		[ ! -e "$ARGS" ] || ! grep -q ' zap' "$ARGS"
	done
}

@test "gc: --dry-run prints both cleanup questions without acting" {
	make_checkout "$SRC"
	run "$PNIX_ROOT/bin/pnix-gc.sh" --dry-run
	[ "$status" -eq 0 ]
	[[ "$output" == *"clean the build directory"* ]]
	[[ "$output" == *"remove masterdir"* ]]
	[ ! -e "$ARGS" ] || ! grep -q ' clean' "$ARGS"
	[ ! -e "$ARGS" ] || ! grep -q ' zap' "$ARGS"
}

@test "gc: interactive y then n cleans without purging" {
	make_checkout "$SRC"
	run bash -c "unset PNIX_NO_PROMPT; printf 'y\nn\n' | '$PNIX_ROOT/bin/pnix-gc.sh'"
	[ "$status" -eq 0 ]
	grep -q ' clean' "$ARGS"
	! grep -q ' zap' "$ARGS"
}

@test "src: .pnix.config can set source defaults" {
	make_checkout "$SRC"
	export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
	printf 'PNIX_SRC_KEEP_BINPKGS=false\nPNIX_SRC_ALLOW_RESTRICTED=false\n' >"$PNIX_ROOT/.pnix.config"
	make_conf "$WORK/myapp.conf" myapp 'SRC_DEPS="brave-bin"'
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ ! -e "$SRC/etc/conf.pnix" ]
	[ -z "$(find "$XDG_CACHE_HOME/pnix/xbps-binpkgs" -name 'brave-bin-*.xbps' 2>/dev/null)" ]
	grep -q 'xbps-rindex -c' "$BATS_TEST_TMPDIR/backend-args"
}

@test "src: _find_binpkg_match succeeds when xbps-binpkgs does not yet exist" {
	make_checkout "$SRC"
	rm -rf "$BATS_TEST_TMPDIR/missing-binpkgs"
	run bash -Eeuo pipefail -c '
		BINPKGS_DIR="$1"
		eval "$(sed -n "/^_find_binpkg_match()/,/^}/p; /^_find_binpkg()/,/^}/p" "$2")"
		_find_binpkg_match "brave-bin-1.2.3_1.*.xbps"
		_find_binpkg brave-bin 1.2.3_1
	' _ "$BATS_TEST_TMPDIR/missing-binpkgs" "$PNIX_ROOT/drivers/xbps/xbpsix-src.sh"
	[ "$status" -eq 0 ]
	[ -z "$output" ]
}

@test "src: conf-restore restores conf.pnix.pnix-bak into conf.pnix on disk" {
	make_checkout "$SRC"
	printf 'USER_CUSTOM=1\n' >"$SRC/etc/conf.pnix.pnix-bak"
	printf 'XBPS_ALLOW_RESTRICTED=yes\n' >"$SRC/etc/conf.pnix"
	run "$PNIX_ROOT/drivers/xbps/xbpsix-src.sh" conf-restore
	[ "$status" -eq 0 ]
	[ ! -e "$SRC/etc/conf.pnix.pnix-bak" ]
	[ -f "$SRC/etc/conf.pnix" ]
	[ "$(cat "$SRC/etc/conf.pnix")" = "USER_CUSTOM=1" ]
}

@test "src: conf-restore removes stale conf.pnix when no backup exists" {
	make_checkout "$SRC"
	printf 'XBPS_ALLOW_RESTRICTED=yes\n' >"$SRC/etc/conf.pnix"
	run "$PNIX_ROOT/drivers/xbps/xbpsix-src.sh" conf-restore
	[ "$status" -eq 0 ]
	[ ! -e "$SRC/etc/conf.pnix" ]
}

@test "src: SRC_ALLOW_RESTRICTED=false leaves pre-existing conf.pnix untouched on trap exit" {
	make_checkout "$SRC"
	printf 'USER_CUSTOM=1\n' >"$SRC/etc/conf.pnix"
	make_conf "$WORK/myapp.conf" myapp 'SRC_DEPS="brave-bin"
SRC_ALLOW_RESTRICTED=false'
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ -f "$SRC/etc/conf.pnix" ]
	[ "$(cat "$SRC/etc/conf.pnix")" = "USER_CUSTOM=1" ]
}
