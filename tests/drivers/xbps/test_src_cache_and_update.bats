#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Fail-first tests for Module 160 (xbpsix-src binpkgs cache, auto-pull/dirty handling, SRC_DEPS upgrade, SRC_CLEAN=clean).

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
	export BINPKGS_DIR="$XDG_CACHE_HOME/pnix/xbps-binpkgs"
	SRC="$PNIX_SRC_DIR"
	ARGS="$BATS_TEST_TMPDIR/src-args"
	if [ -d "$PROFILES_ROOT/cached_profiles/void/xbps-src-tools" ]; then
		cp -a "$PROFILES_ROOT/cached_profiles/void/xbps-src-tools" \
			"$PNIX_ROOT/local/cached_profiles/void/xbps-src-tools"
	fi
}

teardown() {
	pnix_test_assert_clean_repo
}

make_checkout() {
	local dir="$1"
	mkdir -p "$dir/etc" "$dir/masterdir-x86_64"
	cp "$PNIX_TESTS_DIR/mocks/xbps-src" "$dir/xbps-src"
	chmod +x "$dir/xbps-src"
}

make_git_remote_and_clone() {
	local remote="$BATS_TEST_TMPDIR/remote-void-packages"
	mkdir -p "$remote/etc"
	cp "$PNIX_TESTS_DIR/mocks/xbps-src" "$remote/xbps-src"
	chmod +x "$remote/xbps-src"
	git -C "$remote" init -q
	git -C "$remote" add .
	git -C "$remote" -c user.email=test@example.com -c user.name=test commit -qm "init"
	git clone -q "file://$remote" "$SRC"
	mkdir -p "$SRC/masterdir-x86_64"
	# Add a newer commit on remote after cloning.
	printf 'updated\n' >"$remote/REMOTE_UPDATE"
	git -C "$remote" add REMOTE_UPDATE
	git -C "$remote" -c user.email=test@example.com -c user.name=test commit -qm "update"
	export PNIX_SRC_REPO="file://$remote"
}

make_conf() {
	local path="$1" name="${2:-myapp}" extra="${3:-}"
	cat >"$path" <<EOF
NAME="$name"
VERSION="1.0_1"
DESC="test profile"
DEPS="base-pkg"
TAGS="pnix"
$extra
EOF
}

@test "Module 160 fail-first: always git pulls on clean tree even when SRC_UPDATE=false" {
	make_git_remote_and_clone
	export SRC_UPDATE=false PNIX_SRC_UPDATE=false

	run "$PNIX_ROOT/drivers/xbps/xbpsix-src.sh" run brave-bin
	[ "$status" -eq 0 ]
	[ -f "$SRC/REMOTE_UPDATE" ]
}

@test "Module 160 fail-first: dirty tree with non-conflicting edits pulls --ff-only in place without temp clone" {
	make_git_remote_and_clone
	printf 'local edit\n' >"$SRC/LOCAL_DIRTY"

	run "$PNIX_ROOT/drivers/xbps/xbpsix-src.sh" run brave-bin
	[ "$status" -eq 0 ]
	# Dirty file in user's checkout stays untouched and remote update is pulled.
	[ -f "$SRC/LOCAL_DIRTY" ]
	[ -f "$SRC/REMOTE_UPDATE" ]
	[[ "$output" != *"xbps-src-tmp"* ]]
	[ -f "$BINPKGS_DIR/brave-bin-1.2.3_1.x86_64.xbps" ]
}

@test "Module 160 fail-first: conflicting dirty tree non-interactive clones temp copy into XDG_CACHE_HOME and cleans up" {
	make_git_remote_and_clone
	printf 'local conflict\n' >"$SRC/REMOTE_UPDATE"

	run "$PNIX_ROOT/drivers/xbps/xbpsix-src.sh" run brave-bin
	[ "$status" -eq 0 ]
	# Conflicting local file in user's checkout stays untouched.
	grep -qxF 'local conflict' "$SRC/REMOTE_UPDATE"
	[[ "$output" == *"xbps-src-tmp"* ]]
	# Built .xbps was copied into flat xbps-binpkgs cache.
	[ -f "$BINPKGS_DIR/brave-bin-1.2.3_1.x86_64.xbps" ]
	# Temp clone directory in cache was cleaned up by trap.
	[ -z "$(find "$XDG_CACHE_HOME/pnix" -maxdepth 1 -name 'xbps-src-tmp*' 2>/dev/null)" ]
}

@test "Module 160 fail-first: dirty tree temp clone is cleaned up even when build fails" {
	make_git_remote_and_clone
	printf 'local conflict\n' >"$SRC/REMOTE_UPDATE"
	export MOCK_SRC_FAIL_BUILD=1

	run "$PNIX_ROOT/drivers/xbps/xbpsix-src.sh" run brave-bin
	[ "$status" -ne 0 ]
	grep -qxF 'local conflict' "$SRC/REMOTE_UPDATE"
	# Must have attempted a temporary clone in cache (not built directly in dirty $SRC) and cleaned it up.
	[[ "$output" == *"xbps-src-tmp"* ]]
	[ -z "$(find "$XDG_CACHE_HOME/pnix" -maxdepth 1 -name 'xbps-src-tmp*' 2>/dev/null)" ]
}

@test "Module 160 fail-first: copies nonfree .xbps flat into xbps-binpkgs, runs xbps-rindex -a, and installs from it" {
	make_checkout "$SRC"
	export MOCK_SRC_RESTRICTED="brave-bin"

	run "$PNIX_ROOT/drivers/xbps/xbpsix-src.sh" run brave-bin
	[ "$status" -eq 0 ]
	[ -f "$BINPKGS_DIR/brave-bin-1.2.3_1.x86_64.xbps" ]
	grep -q "xbps-rindex -a .*xbps-binpkgs/brave-bin-1.2.3_1.x86_64.xbps" "$BATS_TEST_TMPDIR/backend-args"
	grep -q "xbps-install -y --repository=${BINPKGS_DIR} brave-bin" "$BATS_TEST_TMPDIR/backend-args"
}

@test "Module 160 fail-first: building newer version removes older .xbps of same pkg but preserves prefix-similar pkg" {
	make_checkout "$SRC"
	mkdir -p "$BINPKGS_DIR"
	touch "$BINPKGS_DIR/brave-bin-1.0.0_1.x86_64.xbps"
	touch "$BINPKGS_DIR/brave-bin-extra-1.0.0_1.x86_64.xbps"

	run "$PNIX_ROOT/drivers/xbps/xbpsix-src.sh" run brave-bin
	[ "$status" -eq 0 ]
	[ ! -e "$BINPKGS_DIR/brave-bin-1.0.0_1.x86_64.xbps" ]
	[ -f "$BINPKGS_DIR/brave-bin-1.2.3_1.x86_64.xbps" ]
	[ -f "$BINPKGS_DIR/brave-bin-extra-1.0.0_1.x86_64.xbps" ]
}

@test "Module 160 fail-first: reuses cached .xbps in xbps-binpkgs after hostdir/binpkgs is wiped (without bootstrap-update)" {
	make_checkout "$SRC"
	rm -rf "$SRC/hostdir/binpkgs"
	mkdir -p "$BINPKGS_DIR"
	touch "$BINPKGS_DIR/brave-bin-1.2.3_1.x86_64.xbps"

	run "$PNIX_ROOT/drivers/xbps/xbpsix-src.sh" run brave-bin
	[ "$status" -eq 0 ]
	! grep -q 'pkg brave-bin' "$ARGS"
	! grep -q 'bootstrap-update' "$ARGS"
	grep -q "xbps-rindex -a ${BINPKGS_DIR}/brave-bin-1.2.3_1.x86_64.xbps" "$BATS_TEST_TMPDIR/backend-args"
	grep -q "xbps-install -y --repository=${BINPKGS_DIR} brave-bin" "$BATS_TEST_TMPDIR/backend-args"
}

@test "Module 160 fail-first: runs bootstrap-update once before building when reusing existing masterdir" {
	make_checkout "$SRC"

	run "$PNIX_ROOT/drivers/xbps/xbpsix-src.sh" run brave-bin
	[ "$status" -eq 0 ]
	[ "$(grep -c 'bootstrap-update' "$ARGS")" -eq 1 ]
}

@test "Module 160 fail-first: default SRC_CLEAN=clean removes hostdir/sources, repocache(-<arch>), and binpkgs while keeping masterdir" {
	make_checkout "$SRC"
	mkdir -p "$SRC/hostdir/sources/brave-bin" "$SRC/hostdir/repocache" "$SRC/hostdir/repocache-x86_64" "$SRC/hostdir/binpkgs"
	touch "$SRC/hostdir/sources/brave-bin/src.tar.gz"
	touch "$SRC/hostdir/repocache/base-1.0_1.x86_64.xbps"
	touch "$SRC/hostdir/repocache-x86_64/base-1.0_1.x86_64.xbps"

	run "$PNIX_ROOT/drivers/xbps/xbpsix-src.sh" run brave-bin
	[ "$status" -eq 0 ]
	grep -q ' clean' "$ARGS"
	[ ! -e "$SRC/hostdir/sources" ]
	[ ! -e "$SRC/hostdir/repocache" ]
	[ ! -e "$SRC/hostdir/repocache-x86_64" ]
	[ ! -e "$SRC/hostdir/binpkgs" ]
	[ -d "$SRC/masterdir-x86_64" ]
}

@test "Module 160 fail-first: SRC_CLEAN=build warns as invalid and falls back to clean" {
	make_checkout "$SRC"
	export SRC_CLEAN=build

	run "$PNIX_ROOT/drivers/xbps/xbpsix-src.sh" run brave-bin
	[ "$status" -eq 0 ]
	[[ "$output" == *"SRC_CLEAN='build'"* ]]
	[ ! -e "$SRC/hostdir/binpkgs" ]
}

@test "Module 160 fail-first: pnix-install -u rebuilds SRC_DEPS when template version advances despite unchanged digest" {
	make_checkout "$SRC"
	make_conf "$WORK/myapp.conf" myapp 'SRC_DEPS="brave-bin"'

	# Initial install at template version 1.2.3_1.
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]

	# Simulate profile & brave-bin installed at recorded versions, then template bumps to 2.0.0_1.
	. "$PNIX_ROOT/utils/state.sh"
	local tok rec rec_ver
	tok="$(pnix_token_ensure)"
	rec="$(pnix_record_get "pnix-${tok}-myapp")"
	rec_ver="${rec#* }"
	export MOCK_INSTALLED="pnix-${tok}-myapp brave-bin"
	# Override xbps-src show to return 2.0.0_1 on upgrade.
	cat >"$SRC/xbps-src" <<'EOF'
#!/usr/bin/env bash
echo "xbps-src $*" >>"$BATS_TEST_TMPDIR/src-args"
[ "$1" = "-c" ] && shift 2
case "$1" in
show) printf 'version:\t2.0.0\nrevision:\t1\n' ;;
pkg)
	mkdir -p "$PNIX_SRC_DIR/hostdir/binpkgs"
	touch "$PNIX_SRC_DIR/hostdir/binpkgs/${2}-2.0.0_1.x86_64.xbps"
	;;
esac
EOF
	chmod +x "$SRC/xbps-src"
	export MOCK_PKG_VERSION="$rec_ver"
	# Stub xbps-query so myapp returns rec_ver and brave-bin returns brave-bin-1.2.3_1.
	local stub="$BATS_TEST_TMPDIR/upgrade_stub"
	mkdir -p "$stub"
	cat >"$stub/xbps-query" <<EOF
#!/usr/bin/env bash
if [ "\$1" = "-p" ] && [ "\$2" = "pkgver" ]; then
	case "\$3" in
	brave-bin) printf 'brave-bin-1.2.3_1\n'; exit 0 ;;
	pnix-${tok}-myapp) printf 'pnix-${tok}-myapp-%s\n' "$rec_ver"; exit 0 ;;
	esac
fi
exit 1
EOF
	chmod +x "$stub/xbps-query"
	PATH="$stub:$PATH" run "$PNIX_ROOT/bin/pnix-install.sh" -u "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ -f "$BINPKGS_DIR/brave-bin-2.0.0_1.x86_64.xbps" ]
	[ ! -e "$BINPKGS_DIR/brave-bin-1.2.3_1.x86_64.xbps" ]
}

@test "Module 160 fail-first: purge keeps xbps-binpkgs while purge --binpkgs removes it" {
	make_checkout "$SRC"
	mkdir -p "$BINPKGS_DIR"
	touch "$BINPKGS_DIR/brave-bin-1.2.3_1.x86_64.xbps"

	run "$PNIX_ROOT/drivers/xbps/xbpsix-src.sh" purge
	[ "$status" -eq 0 ]
	[ -f "$BINPKGS_DIR/brave-bin-1.2.3_1.x86_64.xbps" ]

	run "$PNIX_ROOT/drivers/xbps/xbpsix-src.sh" purge --binpkgs
	[ "$status" -eq 0 ]
	[ ! -e "$BINPKGS_DIR" ]
}
