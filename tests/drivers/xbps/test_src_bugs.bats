#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Reproduction tests for SRC_DEPS bugs (discussions/031 #2, Module 152).

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	if [ -d "$PROFILES_ROOT/cached_profiles/void/xbps-src-tools" ]; then
		cp -a "$PROFILES_ROOT/cached_profiles/void/xbps-src-tools" \
			"$PNIX_ROOT/local/cached_profiles/void/xbps-src-tools"
	fi
	export PNIX_SRC_DIR="$BATS_TEST_TMPDIR/void-packages"
	mkdir -p "$PNIX_SRC_DIR/masterdir-x86_64"
	cat >"$PNIX_SRC_DIR/xbps-src" <<'EOF'
#!/usr/bin/env bash
echo "xbps-src $*" >>"$BATS_TEST_TMPDIR/src-calls"
if [ "$1" = "-c" ]; then
	shift 2
fi
case "$1" in
show)
	printf 'version:\t1.15.1\n'
	printf 'revision:\t1\n'
	;;
pkg)
	pkg="$2"
	mkdir -p "$PNIX_SRC_DIR/hostdir/binpkgs"
	touch "$PNIX_SRC_DIR/hostdir/binpkgs/${pkg}-1.15.1_1.x86_64.xbps"
	;;
clean|clean-repocache|zap)
	exit 0
	;;
esac
EOF
	chmod +x "$PNIX_SRC_DIR/xbps-src"
}

teardown() {
	pnix_test_assert_clean_repo
}

make_src_profile() {
	local dir="$WORK/ngosen"
	mkdir -p "$dir"
	cat >"$dir/ngosen.conf" <<'EOF'
NAME="ngosen"
VERSION="1.0_1"
DESC="ngosen profile"
SRC_DEPS="fcitx5-ngosen"
DEPS="fcitx5"
TAGS="pnix"
EOF
	printf '%s\n' "$dir/ngosen.conf"
}

# Real Void Linux `xbps-query -p pkgver <pkg>` outputs `<pkg>-<version>_<rev>`,
# e.g. `fcitx5-ngosen-1.15.1_1`, NOT bare `1.15.1_1`.
setup_real_pkgver_xbps_mocks() {
	local stub="$BATS_TEST_TMPDIR/real_xbps_bin"
	mkdir -p "$stub"
	: >"$BATS_TEST_TMPDIR/installed_pkgvers"
	: >"$BATS_TEST_TMPDIR/auto_pkgs"

	cat >"$stub/xbps-install" <<'EOF'
#!/usr/bin/env bash
echo "xbps-install $*" >>"$BATS_TEST_TMPDIR/backend-args"
pkg="${!#}"
if [ "$pkg" = "fcitx5-ngosen" ]; then
	printf '%s\n' "fcitx5-ngosen=fcitx5-ngosen-1.15.1_1" >>"$BATS_TEST_TMPDIR/installed_pkgvers"
else
	printf '%s\n' "${pkg}=${pkg}-1.0.1700000000_1" >>"$BATS_TEST_TMPDIR/installed_pkgvers"
fi
exit 0
EOF

	cat >"$stub/xbps-pkgdb" <<'EOF'
#!/usr/bin/env bash
echo "xbps-pkgdb $*" >>"$BATS_TEST_TMPDIR/backend-args"
if [ "$1" = "-m" ] && [ "$2" = "auto" ]; then
	shift 2
	for p in "$@"; do
		printf '%s\n' "$p" >>"$BATS_TEST_TMPDIR/auto_pkgs"
	done
fi
exit 0
EOF

	cat >"$stub/xbps-query" <<'EOF'
#!/usr/bin/env bash
case "$1" in
-l)
	while IFS='=' read -r p pv; do
		[ -n "$p" ] && printf 'ii %s test package\n' "$pv"
	done <"$BATS_TEST_TMPDIR/installed_pkgvers"
	;;
-p)
	pkg="${3:-}"
	if [ "$2" = "automatic-install" ]; then
		if grep -qxF "$pkg" "$BATS_TEST_TMPDIR/auto_pkgs"; then
			printf 'yes\n'
		fi
		exit 0
	fi
	[ "$2" = "pkgver" ] || exit 1
	line="$(grep -E "^${pkg}=" "$BATS_TEST_TMPDIR/installed_pkgvers" | tail -n 1 || true)"
	if [ -n "$line" ]; then
		printf '%s\n' "${line#*=}"
		exit 0
	fi
	exit 1
	;;
*)
	if grep -qE "^${1}=" "$BATS_TEST_TMPDIR/installed_pkgvers"; then
		exit 0
	fi
	exit 1
	;;
esac
EOF

	cat >"$stub/xbps-remove" <<'EOF'
#!/usr/bin/env bash
echo "xbps-remove $*" >>"$BATS_TEST_TMPDIR/backend-args"
exit 0
EOF

	chmod +x "$stub/xbps-install" "$stub/xbps-pkgdb" "$stub/xbps-query" "$stub/xbps-remove"
	export PATH="$stub:$PATH"
}

@test "SRC_DEPS bug 2.1: mark_src_dependencies marks built package automatic when xbps-query -p pkgver returns <pkg>-<ver>" {
	local conf
	conf="$(make_src_profile)"
	setup_real_pkgver_xbps_mocks

	run "$PNIX_ROOT/drivers/xbps/xbpsix-install.sh" "$conf"
	[ "$status" -eq 0 ]

	grep -q 'xbps-pkgdb -m auto fcitx5-ngosen' "$BATS_TEST_TMPDIR/backend-args"
	grep -qxF 'fcitx5-ngosen' "$BATS_TEST_TMPDIR/auto_pkgs"
}

@test "SRC_DEPS bug 2.1b: xbpsix-src run skips rebuild when already installed with matching <pkg>-<ver>" {
	. "$PNIX_ROOT/utils/state.sh"
	setup_real_pkgver_xbps_mocks
	printf '%s\n' "fcitx5-ngosen=fcitx5-ngosen-1.15.1_1" >"$BATS_TEST_TMPDIR/installed_pkgvers"
	pnix_src_record_set "fcitx5-ngosen" "1.15.1_1" "$PNIX_SRC_DIR/hostdir/binpkgs"

	run "$PNIX_ROOT/drivers/xbps/xbpsix-src.sh" run fcitx5-ngosen
	[ "$status" -eq 0 ]
	! grep -q 'pkg fcitx5-ngosen' "$BATS_TEST_TMPDIR/src-calls" || return 1
}

@test "SRC_DEPS bug 2.2: xbpsix-src run reuses existing binpkg in xbps-binpkgs matching version_revision" {
	setup_real_pkgver_xbps_mocks
	export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
	mkdir -p "$XDG_CACHE_HOME/pnix/xbps-binpkgs"
	touch "$XDG_CACHE_HOME/pnix/xbps-binpkgs/fcitx5-ngosen-1.15.1_1.x86_64.xbps"

	run "$PNIX_ROOT/drivers/xbps/xbpsix-src.sh" run fcitx5-ngosen
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/src-calls" ]
	! grep -q 'pkg fcitx5-ngosen' "$BATS_TEST_TMPDIR/src-calls" || return 1
	grep -q 'xbps-install -y --repository=.*xbps-binpkgs fcitx5-ngosen' "$BATS_TEST_TMPDIR/backend-args"
}

@test "SRC_DEPS bug 2.2b: PNIX_SRC_FORCE=1 rebuilds even when a matching binpkg exists" {
	setup_real_pkgver_xbps_mocks
	export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
	mkdir -p "$XDG_CACHE_HOME/pnix/xbps-binpkgs"
	touch "$XDG_CACHE_HOME/pnix/xbps-binpkgs/fcitx5-ngosen-1.15.1_1.x86_64.xbps"
	export PNIX_SRC_FORCE=1

	run "$PNIX_ROOT/drivers/xbps/xbpsix-src.sh" run fcitx5-ngosen
	[ "$status" -eq 0 ]
	grep -q 'pkg fcitx5-ngosen' "$BATS_TEST_TMPDIR/src-calls"
}

@test "SRC_DEPS bug 2.1c: pnix-gc cleans source packages once marked automatic" {
	local conf
	conf="$(make_src_profile)"
	setup_real_pkgver_xbps_mocks

	run "$PNIX_ROOT/drivers/xbps/xbpsix-install.sh" "$conf"
	[ "$status" -eq 0 ]
	grep -qxF 'fcitx5-ngosen' "$BATS_TEST_TMPDIR/auto_pkgs"

	run "$PNIX_ROOT/bin/pnix-gc.sh" --assume-no
	[ "$status" -eq 0 ]
	grep -q 'xbps-remove -yoO' "$BATS_TEST_TMPDIR/backend-args"
	! grep -Eq 'xbps-remove .*-R' "$BATS_TEST_TMPDIR/backend-args" || return 1
}
