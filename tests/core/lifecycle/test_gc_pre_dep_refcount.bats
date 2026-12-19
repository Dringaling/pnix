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
	export HOME="$BATS_TEST_TMPDIR/home"
	mkdir -p "$HOME"
	export PNIX_UI=plain
	export PNIX_NO_PROMPT=1
	export PNIX_DISTRO=void
	export PNIX_BACKEND=xbps
	unset PNIX_STATE_FILE
	export PNIX_STATE_DIR="$BATS_TEST_TMPDIR/state"
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/snapshot.sh
	source "$PNIX_ROOT/utils/snapshot.sh"
}

teardown() {
	chmod -R u+w "$PNIX_STATE_DIR" 2>/dev/null || true
	pnix_test_assert_clean_repo
}

make_profile() {
	local name="$1" extra="${2:-}"
	local dir="$PNIX_ROOT/cached_profiles/void/$name"
	mkdir -p "$dir"
	cat >"$dir/$name.conf" <<EOF
NAME="$name"
VERSION="1.0_1"
DESC="Test profile $name"
DEPS=""
$extra
TAGS="pkg"
EOF
	mkdir -p "$PNIX_ROOT/profiles/void"
	ln -sfn "$dir" "$PNIX_ROOT/profiles/void/$name"
	printf '%s\n' "$dir/$name.conf"
}

make_snapshot() {
	local conf="$1" name="$2" origin="${3:-manual}"
	PNIX_INSTALL_ORIGIN="$origin" pnix_snapshot_write "$conf" "pnix-deadbeef00-$name" deadbeef00 0
	pnix_snapshot_commit "$name"
}

@test "gc pre_dep: --dry-run lists unused pre_dep without removing it" {
	conf_helper="$(make_profile helper-tools)"
	make_snapshot "$conf_helper" helper-tools pre_dep
	export MOCK_INSTALLED="pnix-deadbeef00-helper-tools"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-helper-tools"

	run "$PNIX_ROOT/bin/pnix-gc.sh" --dry-run
	[ "$status" -eq 0 ]
	[[ "$output" == *"helper-tools"* ]]
	[ -d "$(pnix_snapshot_installed_dir helper-tools)" ]
	! grep -q 'xbps-remove -y pnix-deadbeef00-helper-tools' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc pre_dep: non-interactive safe default preserves unused pre_dep" {
	conf_helper="$(make_profile helper-tools)"
	make_snapshot "$conf_helper" helper-tools pre_dep
	export MOCK_INSTALLED="pnix-deadbeef00-helper-tools"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-helper-tools"

	run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"helper-tools"* ]]
	[ -d "$(pnix_snapshot_installed_dir helper-tools)" ]
	! grep -q 'xbps-remove -y pnix-deadbeef00-helper-tools' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc pre_dep: --assume-no wins over -y and preserves unused pre_dep" {
	conf_helper="$(make_profile helper-tools)"
	make_snapshot "$conf_helper" helper-tools pre_dep
	export MOCK_INSTALLED="pnix-deadbeef00-helper-tools"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-helper-tools"

	run "$PNIX_ROOT/bin/pnix-gc.sh" -y --assume-no
	[ "$status" -eq 0 ]
	[ -d "$(pnix_snapshot_installed_dir helper-tools)" ]
	! grep -q 'xbps-remove -y pnix-deadbeef00-helper-tools' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc pre_dep: -y removes unused pre_dep via pnix-remove without recursive GC" {
	conf_helper="$(make_profile helper-tools)"
	make_snapshot "$conf_helper" helper-tools pre_dep
	export MOCK_INSTALLED="pnix-deadbeef00-helper-tools"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-helper-tools"

	run "$PNIX_ROOT/bin/pnix-gc.sh" -y
	[ "$status" -eq 0 ]
	[ ! -e "$(pnix_snapshot_installed_dir helper-tools)" ]
	grep -q 'xbps-remove -y pnix-deadbeef00-helper-tools' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc pre_dep: -y preserves manual and still-referenced pre_dep" {
	conf_app="$(make_profile myapp 'PRE_DEP_PROFILES="helper-tools"')"
	conf_helper="$(make_profile helper-tools)"
	make_snapshot "$conf_app" myapp manual
	make_snapshot "$conf_helper" helper-tools pre_dep
	export MOCK_INSTALLED="pnix-deadbeef00-myapp pnix-deadbeef00-helper-tools"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-myapp pnix-deadbeef00-helper-tools"

	run "$PNIX_ROOT/bin/pnix-gc.sh" -y
	[ "$status" -eq 0 ]
	[ -d "$(pnix_snapshot_installed_dir myapp)" ]
	[ -d "$(pnix_snapshot_installed_dir helper-tools)" ]
	! grep -q 'xbps-remove -y pnix-deadbeef00-helper-tools' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc pre_dep: legacy snapshot without INSTALL_ORIGIN is treated as manual" {
	conf_legacy="$(make_profile legacy-tools)"
	make_snapshot "$conf_legacy" legacy-tools manual
	# Strip INSTALL_ORIGIN from meta to simulate pre-Module-166 snapshot.
	local snap_dir
	snap_dir="$(pnix_snapshot_installed_dir legacy-tools)"
	chmod u+w "$snap_dir" "$snap_dir/meta"
	grep -v '^INSTALL_ORIGIN=' "$snap_dir/meta" >"$snap_dir/meta.tmp"
	mv "$snap_dir/meta.tmp" "$snap_dir/meta"
	chmod 400 "$snap_dir/meta"
	chmod 500 "$snap_dir"

	export MOCK_INSTALLED="pnix-deadbeef00-legacy-tools"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-legacy-tools"

	run "$PNIX_ROOT/bin/pnix-gc.sh" -y
	[ "$status" -eq 0 ]
	[ -d "$(pnix_snapshot_installed_dir legacy-tools)" ]
	! grep -q 'xbps-remove -y pnix-deadbeef00-legacy-tools' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc pre_dep: -y removes 2-level unused pre_dep chain in reverse topo order" {
	conf_mid="$(make_profile mid-tools 'PRE_DEP_PROFILES="leaf-tools"')"
	conf_leaf="$(make_profile leaf-tools)"
	make_snapshot "$conf_mid" mid-tools pre_dep
	make_snapshot "$conf_leaf" leaf-tools pre_dep
	export MOCK_INSTALLED="pnix-deadbeef00-leaf-tools pnix-deadbeef00-mid-tools"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-leaf-tools pnix-deadbeef00-mid-tools"

	run "$PNIX_ROOT/bin/pnix-gc.sh" -y
	[ "$status" -eq 0 ]
	[ ! -e "$(pnix_snapshot_installed_dir mid-tools)" ]
	[ ! -e "$(pnix_snapshot_installed_dir leaf-tools)" ]
	mid_line="$(grep -n 'xbps-remove -y pnix-deadbeef00-mid-tools' "$BATS_TEST_TMPDIR/backend-args" | head -n1 | cut -d: -f1)"
	leaf_line="$(grep -n 'xbps-remove -y pnix-deadbeef00-leaf-tools' "$BATS_TEST_TMPDIR/backend-args" | head -n1 | cut -d: -f1)"
	[ -n "$mid_line" ] && [ -n "$leaf_line" ]
	[ "$mid_line" -lt "$leaf_line" ]
}
