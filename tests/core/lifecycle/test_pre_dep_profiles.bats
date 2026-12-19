#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Module 166: PRE_DEP_PROFILES & INSTALL_ORIGIN in snapshot meta.

load helper

bats_require_minimum_version 1.5.0

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export HOME="$BATS_TEST_TMPDIR/home"
	mkdir -p "$HOME"
	export PNIX_UI=plain
	export PNIX_NO_PROMPT=1
	export PNIX_LANG=en
	export PNIX_NO_SELF_UPDATE_CHECK=1
	export PNIX_DISTRO=void
	export PNIX_BACKEND=xbps
	export PNIX_STATE_DIR="$BATS_TEST_TMPDIR/state"
	unset PNIX_STATE_FILE
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/profile.sh
	source "$PNIX_ROOT/utils/profile.sh"
	# shellcheck source=../utils/snapshot.sh
	source "$PNIX_ROOT/utils/snapshot.sh"
}

teardown() {
	chmod -R u+w "$PNIX_STATE_DIR" 2>/dev/null || true
	pnix_test_assert_clean_repo
}

make_local_profile() {
	local name="$1" extra="${2:-}"
	local dir="$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/${name}"
	mkdir -p "$dir"
	cat >"${dir}/${name}.conf" <<EOF
NAME="${name}"
VERSION="1.0_1"
DESC="Test profile ${name}"
DEPS="pkg-${name}"
TAGS="pnix test"
${extra}
EOF
	printf '%s\n' "${dir}/${name}.conf"
}

# Stateful xbps mocks backed by $BATS_TEST_TMPDIR/installed_pkgs so tests can
# observe install order, force flags, and installed metapackages.
setup_stateful_xbps_mocks() {
	local stub="$BATS_TEST_TMPDIR/stateful_bin"
	mkdir -p "$stub"
	: >"$BATS_TEST_TMPDIR/installed_pkgs"
	: >"$BATS_TEST_TMPDIR/installed_pkgvers"
	: >"$BATS_TEST_TMPDIR/install_log"

	cat >"$stub/xbps-create" <<EOF
#!/usr/bin/env bash
pkgver=""
while [ \$# -gt 0 ]; do
	case "\$1" in
	-n) pkgver="\$2"; shift 2 ;;
	*) shift ;;
	esac
done
if [ -n "\$pkgver" ]; then
	: >"\${pkgver}.noarch.xbps"
	pkg="\${pkgver%-*}"
	grep -v "^\${pkg} " "$BATS_TEST_TMPDIR/installed_pkgvers" >"$BATS_TEST_TMPDIR/installed_pkgvers.tmp" 2>/dev/null || true
	printf '%s %s\n' "\$pkg" "\$pkgver" >>"$BATS_TEST_TMPDIR/installed_pkgvers.tmp"
	mv "$BATS_TEST_TMPDIR/installed_pkgvers.tmp" "$BATS_TEST_TMPDIR/installed_pkgvers"
fi
exit 0
EOF

	cat >"$stub/xbps-rindex" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

	cat >"$stub/xbps-install" <<EOF
#!/usr/bin/env bash
pkg="\${!#}"
printf '%s\n' "\$*" >>"$BATS_TEST_TMPDIR/install_log"
if ! grep -qxF "\$pkg" "$BATS_TEST_TMPDIR/installed_pkgs"; then
	printf '%s\n' "\$pkg" >>"$BATS_TEST_TMPDIR/installed_pkgs"
fi
exit 0
EOF

	cat >"$stub/xbps-remove" <<EOF
#!/usr/bin/env bash
for arg in "\$@"; do
	case "\$arg" in
	-*) continue ;;
	*)
		grep -vxF "\$arg" "$BATS_TEST_TMPDIR/installed_pkgs" >"$BATS_TEST_TMPDIR/installed_pkgs.tmp" || true
		mv "$BATS_TEST_TMPDIR/installed_pkgs.tmp" "$BATS_TEST_TMPDIR/installed_pkgs"
		;;
	esac
done
exit 0
EOF

	cat >"$stub/xbps-query" <<EOF
#!/usr/bin/env bash
if [ "\${1:-}" = "-l" ]; then
	while IFS= read -r p; do
		[ -n "\$p" ] && printf 'ii %s-1.0_1 Test\n' "\$p"
	done <"$BATS_TEST_TMPDIR/installed_pkgs"
	exit 0
fi
if [ "\${1:-}" = "-p" ] && [ "\${2:-}" = "pkgver" ]; then
	pkg="\${3:-}"
	if grep -qxF "\$pkg" "$BATS_TEST_TMPDIR/installed_pkgs"; then
		pv="\$(awk -v p="\$pkg" '\$1 == p { print \$2; exit }' "$BATS_TEST_TMPDIR/installed_pkgvers")"
		printf '%s\n' "\${pv:-\${pkg}-1.0_1}"
		exit 0
	fi
	exit 2
fi
if [ "\${1:-}" = "-p" ] && [ "\${2:-}" = "automatic-install" ]; then
	exit 0
fi
pkg="\${!#}"
if grep -qxF "\$pkg" "$BATS_TEST_TMPDIR/installed_pkgs"; then
	exit 0
fi
exit 2
EOF

	cat >"$stub/xbps-pkgdb" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

	cat >"$stub/xbps-uhelper" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "getpkgname" ]; then
	printf '%s\n' "${2%-*}"
fi
exit 0
EOF

	chmod +x "$stub"/xbps-*
	export PATH="$stub:$PATH"
}

# ------------------------------------------------------------------------------
# 1. Parse & validate PRE_DEP_PROFILES
# ------------------------------------------------------------------------------

@test "1. pnix_conf_pre_dep_profiles parses multiline list, strips comments and whitespace" {
	local conf
	conf="$(make_local_profile app-a 'PRE_DEP_PROFILES="
  # comment line
  dep-one
  dep-two   # inline comment

    dep-three
"')"
	run pnix_conf_pre_dep_profiles "$conf"
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = "dep-one" ]
	[ "${lines[1]}" = "dep-two" ]
	[ "${lines[2]}" = "dep-three" ]
	[ "${#lines[@]}" -eq 3 ]
}

@test "2. pnix_conf_pre_dep_profiles rejects invalid profile names" {
	local bad conf
	for bad in "foo/bar" "../escape" "UpperCase" "stage-r1"; do
		conf="$(make_local_profile app-bad "PRE_DEP_PROFILES=\"${bad}\"")"
		run pnix_conf_pre_dep_profiles "$conf"
		[ "$status" -ne 0 ]
	done
}

@test "3. check-profiles.sh accepts valid PRE_DEP_PROFILES and rejects invalid entries" {
	local root="$BATS_TEST_TMPDIR/profiles_root"
	mkdir -p "$root/cached_profiles/void/good-app"
	cat >"$root/cached_profiles/void/good-app/good-app.conf" <<'EOF'
NAME="good-app"
VERSION="1.0_1"
DESC="Good app"
PRE_DEP_PROFILES="
  dep-base
"
DEPS="pkg-good"
TAGS="pkg"
EOF
	run "$PNIX_ROOT/scripts/check-profiles.sh" "$root"
	[ "$status" -eq 0 ]

	mkdir -p "$root/cached_profiles/void/bad-app"
	cat >"$root/cached_profiles/void/bad-app/bad-app.conf" <<'EOF'
NAME="bad-app"
VERSION="1.0_1"
DESC="Bad app"
PRE_DEP_PROFILES="Invalid/Name"
DEPS="pkg-bad"
TAGS="pkg"
EOF
	run "$PNIX_ROOT/scripts/check-profiles.sh" "$root"
	[ "$status" -ne 0 ]
}

# ------------------------------------------------------------------------------
# 2. PRE_DEP_PROFILES install flow in bin/pnix-install.sh
# ------------------------------------------------------------------------------

@test "4. single-level PRE_DEP_PROFILES (A -> B) installs B then A as independent packages" {
	setup_stateful_xbps_mocks
	make_local_profile prof-b >/dev/null
	make_local_profile prof-a 'PRE_DEP_PROFILES="prof-b"' >/dev/null

	run "$PNIX_ROOT/bin/pnix-install.sh" -y prof-a
	[ "$status" -eq 0 ]

	local tok
	tok="$(pnix_token)"
	grep -qxF "pnix-${tok}-prof-b" "$BATS_TEST_TMPDIR/installed_pkgs"
	grep -qxF "pnix-${tok}-prof-a" "$BATS_TEST_TMPDIR/installed_pkgs"
	# No -r1 stage helper should be created
	! grep -qE -- "-r[0-9]+$" "$BATS_TEST_TMPDIR/installed_pkgs"

	# Order: prof-b before prof-a
	local line_b line_a
	line_b="$(grep -n "pnix-${tok}-prof-b" "$BATS_TEST_TMPDIR/install_log" | head -n1 | cut -d: -f1)"
	line_a="$(grep -n "pnix-${tok}-prof-a" "$BATS_TEST_TMPDIR/install_log" | head -n1 | cut -d: -f1)"
	[ "$line_b" -lt "$line_a" ]
}

@test "5. multi-level PRE_DEP_PROFILES (A -> B -> C) installs in order C -> B -> A" {
	setup_stateful_xbps_mocks
	make_local_profile prof-c >/dev/null
	make_local_profile prof-b 'PRE_DEP_PROFILES="prof-c"' >/dev/null
	make_local_profile prof-a 'PRE_DEP_PROFILES="prof-b"' >/dev/null

	run "$PNIX_ROOT/bin/pnix-install.sh" -y prof-a
	[ "$status" -eq 0 ]

	local tok line_c line_b line_a
	tok="$(pnix_token)"
	line_c="$(grep -n "pnix-${tok}-prof-c" "$BATS_TEST_TMPDIR/install_log" | head -n1 | cut -d: -f1)"
	line_b="$(grep -n "pnix-${tok}-prof-b" "$BATS_TEST_TMPDIR/install_log" | head -n1 | cut -d: -f1)"
	line_a="$(grep -n "pnix-${tok}-prof-a" "$BATS_TEST_TMPDIR/install_log" | head -n1 | cut -d: -f1)"
	[ "$line_c" -lt "$line_b" ]
	[ "$line_b" -lt "$line_a" ]
}

@test "6. shared PRE_DEP_PROFILES (A -> C, B -> C) installs C only once" {
	setup_stateful_xbps_mocks
	make_local_profile prof-c >/dev/null
	make_local_profile prof-a 'PRE_DEP_PROFILES="prof-c"' >/dev/null
	make_local_profile prof-b 'PRE_DEP_PROFILES="prof-c"' >/dev/null

	run "$PNIX_ROOT/bin/pnix-install.sh" -y prof-a prof-b
	[ "$status" -eq 0 ]

	local tok count_c
	tok="$(pnix_token)"
	count_c="$(grep -c "pnix-${tok}-prof-c" "$BATS_TEST_TMPDIR/install_log")"
	[ "$count_c" -eq 1 ]
}

@test "7. cycle detection (A -> A and A -> B -> A) fails cleanly without installing" {
	setup_stateful_xbps_mocks
	make_local_profile self-loop 'PRE_DEP_PROFILES="self-loop"' >/dev/null

	run "$PNIX_ROOT/bin/pnix-install.sh" -y self-loop
	[ "$status" -ne 0 ]
	[ ! -s "$BATS_TEST_TMPDIR/installed_pkgs" ]

	make_local_profile cyc-a 'PRE_DEP_PROFILES="cyc-b"' >/dev/null
	make_local_profile cyc-b 'PRE_DEP_PROFILES="cyc-a"' >/dev/null

	run "$PNIX_ROOT/bin/pnix-install.sh" -y cyc-a
	[ "$status" -ne 0 ]
	[ ! -s "$BATS_TEST_TMPDIR/installed_pkgs" ]
}

@test "8. missing PRE_DEP_PROFILES target fails and aborts main profile install" {
	setup_stateful_xbps_mocks
	make_local_profile prof-a 'PRE_DEP_PROFILES="nonexistent-dep"' >/dev/null

	run "$PNIX_ROOT/bin/pnix-install.sh" -y prof-a
	[ "$status" -ne 0 ]
	[ ! -s "$BATS_TEST_TMPDIR/installed_pkgs" ]
}

@test "9. PNIX_FORCE is isolated: pnix-install -f A rebuilds A but not up-to-date B" {
	setup_stateful_xbps_mocks
	make_local_profile prof-b >/dev/null
	make_local_profile prof-a 'PRE_DEP_PROFILES="prof-b"' >/dev/null

	run "$PNIX_ROOT/bin/pnix-install.sh" -y prof-a
	[ "$status" -eq 0 ]
	: >"$BATS_TEST_TMPDIR/install_log"

	run "$PNIX_ROOT/bin/pnix-install.sh" -y -f prof-a
	[ "$status" -eq 0 ]

	local tok
	tok="$(pnix_token)"
	grep -q "pnix-${tok}-prof-a" "$BATS_TEST_TMPDIR/install_log"
	! grep -q "pnix-${tok}-prof-b" "$BATS_TEST_TMPDIR/install_log"
}

@test "10. WARNING on pre-dep profile stops install safely when non-interactive without -y" {
	setup_stateful_xbps_mocks
	make_local_profile prof-b 'WARNING="Dangerous pre-dep"' >/dev/null
	make_local_profile prof-a 'PRE_DEP_PROFILES="prof-b"' >/dev/null

	run "$PNIX_ROOT/bin/pnix-install.sh" prof-a
	[ "$status" -ne 0 ]
	[ ! -s "$BATS_TEST_TMPDIR/installed_pkgs" ]
}

# ------------------------------------------------------------------------------
# 3. INSTALL_ORIGIN in snapshot meta
# ------------------------------------------------------------------------------

@test "11. direct install records INSTALL_ORIGIN=manual in snapshot meta" {
	setup_stateful_xbps_mocks
	make_local_profile prof-a >/dev/null

	run "$PNIX_ROOT/bin/pnix-install.sh" -y prof-a
	[ "$status" -eq 0 ]

	local snap
	snap="$(pnix_snapshot_installed_dir prof-a)"
	[ "$(pnix_snapshot_meta "$snap" INSTALL_ORIGIN)" = "manual" ]
	pnix_snapshot_validate "$snap"
}

@test "12. indirect install via PRE_DEP_PROFILES records INSTALL_ORIGIN=pre_dep" {
	setup_stateful_xbps_mocks
	make_local_profile prof-b >/dev/null
	make_local_profile prof-a 'PRE_DEP_PROFILES="prof-b"' >/dev/null

	run "$PNIX_ROOT/bin/pnix-install.sh" -y prof-a
	[ "$status" -eq 0 ]

	local snap_a snap_b
	snap_a="$(pnix_snapshot_installed_dir prof-a)"
	snap_b="$(pnix_snapshot_installed_dir prof-b)"
	[ "$(pnix_snapshot_meta "$snap_a" INSTALL_ORIGIN)" = "manual" ]
	[ "$(pnix_snapshot_meta "$snap_b" INSTALL_ORIGIN)" = "pre_dep" ]
}

@test "13. manual INSTALL_ORIGIN is never downgraded to pre_dep" {
	setup_stateful_xbps_mocks
	make_local_profile prof-b >/dev/null
	make_local_profile prof-a 'PRE_DEP_PROFILES="prof-b"' >/dev/null

	run "$PNIX_ROOT/bin/pnix-install.sh" -y prof-b
	[ "$status" -eq 0 ]
	local snap_b
	snap_b="$(pnix_snapshot_installed_dir prof-b)"
	[ "$(pnix_snapshot_meta "$snap_b" INSTALL_ORIGIN)" = "manual" ]

	run "$PNIX_ROOT/bin/pnix-install.sh" -y prof-a
	[ "$status" -eq 0 ]
	[ "$(pnix_snapshot_meta "$snap_b" INSTALL_ORIGIN)" = "manual" ]
}

@test "14. direct install upgrades INSTALL_ORIGIN from pre_dep to manual even when up-to-date" {
	setup_stateful_xbps_mocks
	make_local_profile prof-b >/dev/null
	make_local_profile prof-a 'PRE_DEP_PROFILES="prof-b"' >/dev/null

	run "$PNIX_ROOT/bin/pnix-install.sh" -y prof-a
	[ "$status" -eq 0 ]
	local snap_b
	snap_b="$(pnix_snapshot_installed_dir prof-b)"
	[ "$(pnix_snapshot_meta "$snap_b" INSTALL_ORIGIN)" = "pre_dep" ]

	run "$PNIX_ROOT/bin/pnix-install.sh" -y prof-b
	[ "$status" -eq 0 ]
	[ "$(pnix_snapshot_meta "$snap_b" INSTALL_ORIGIN)" = "manual" ]
	pnix_snapshot_validate "$snap_b"
}

@test "15. pnix_snapshot_retoken preserves INSTALL_ORIGIN" {
	local conf
	conf="$(make_local_profile prof-retok)"
	PNIX_INSTALL_ORIGIN=pre_dep pnix_snapshot_write "$conf" "pnix-aaaaaaaaaa-prof-retok" "aaaaaaaaaa" 0
	pnix_snapshot_commit prof-retok

	run pnix_snapshot_retoken prof-retok "bbbbbbbbbb" "pnix-bbbbbbbbbb-prof-retok"
	[ "$status" -eq 0 ]
	local snap
	snap="$(pnix_snapshot_installed_dir prof-retok)"
	[ "$(pnix_snapshot_meta "$snap" INSTALL_ORIGIN)" = "pre_dep" ]
	[ "$(pnix_snapshot_meta "$snap" TOKEN)" = "bbbbbbbbbb" ]
	pnix_snapshot_validate "$snap"
}

# ------------------------------------------------------------------------------
# 4. SRC_DEPS auto-provision & pnix-remove independence
# ------------------------------------------------------------------------------

@test "16. profile with SRC_DEPS auto-provisions xbps-src-tools with INSTALL_ORIGIN=pre_dep" {
	setup_stateful_xbps_mocks
	make_local_profile xbps-src-tools >/dev/null
	make_local_profile src-app 'SRC_DEPS="dummy-src-pkg"' >/dev/null

	# Mock xbpsix-src.sh via a wrapper? Instead, let's check if xbpsix-src.sh is called.
	# Since xbpsix-install.sh calls $PNIX_ROOT/drivers/xbps/xbpsix-src.sh, we can
	# verify xbps-src-tools is installed BEFORE src-app even if xbpsix-src fails,
	# or run with MOCK_BACKEND_FAIL=0 and check xbps-src-tools snapshot.
	# For a clean end-to-end test, we only need xbps-src-tools to be installed first
	# with INSTALL_ORIGIN=pre_dep.
	run "$PNIX_ROOT/bin/pnix-install.sh" -y src-app
	# xbpsix-src.sh may fail in sandbox without void-packages, which is fine —
	# xbps-src-tools MUST already be installed via PRE_DEP_PROFILES before src-app runs.
	local tok snap_tools
	tok="$(pnix_token)"
	grep -qxF "pnix-${tok}-xbps-src-tools" "$BATS_TEST_TMPDIR/installed_pkgs"
	snap_tools="$(pnix_snapshot_installed_dir xbps-src-tools)"
	[ "$(pnix_snapshot_meta "$snap_tools" INSTALL_ORIGIN)" = "pre_dep" ]
}

@test "17. pnix-remove A removes only A and keeps pre-dep B installed" {
	setup_stateful_xbps_mocks
	make_local_profile prof-b >/dev/null
	make_local_profile prof-a 'PRE_DEP_PROFILES="prof-b"' >/dev/null

	run "$PNIX_ROOT/bin/pnix-install.sh" -y prof-a
	[ "$status" -eq 0 ]

	run "$PNIX_ROOT/bin/pnix-remove.sh" -y prof-a
	[ "$status" -eq 0 ]

	local tok
	tok="$(pnix_token)"
	! grep -qxF "pnix-${tok}-prof-a" "$BATS_TEST_TMPDIR/installed_pkgs"
	grep -qxF "pnix-${tok}-prof-b" "$BATS_TEST_TMPDIR/installed_pkgs"
}
