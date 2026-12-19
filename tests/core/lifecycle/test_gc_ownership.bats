#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Module 136: pnix-gc ownership matrix (A-F), per-package filtering, managed B/E protection, and snapshots.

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
	export PNIX_NO_SELF_UPDATE_CHECK=1
	export PNIX_DISTRO=void
	export PNIX_FORCE_DISTRO=void
	export PNIX_BACKEND=xbps
	export PNIX_FORCE_BACKEND=xbps
	export PNIX_STATE_DIR="$BATS_TEST_TMPDIR/state"
	unset PNIX_STATE_FILE
	export PNIX_TOKEN=deadbeef00
	export PNIX_FAKE_UID=1001
	export PNIX_FAKE_USER=userb

	# shellcheck source=../../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../../utils/snapshot.sh
	source "$PNIX_ROOT/utils/snapshot.sh"
}

teardown() {
	chmod -R u+w "$PNIX_STATE_DIR" 2>/dev/null || true
	pnix_test_assert_clean_repo
}

make_profile() {
	local name="$1" extra="${2:-}" hook="${3:-}"
	local dir="$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/$name"
	mkdir -p "$dir"
	cat >"$dir/$name.conf" <<EOF
NAME="$name"
VERSION="1.0_1"
DESC="Test profile $name"
DEPS="curl"
$extra
TAGS="pkg"
EOF
	if [ -n "$hook" ]; then
		printf '%s\n' "$hook" >"$dir/$name-hooks.sh"
	fi
	mkdir -p "$PNIX_LOCAL_PROFILES_ROOT/profiles/void"
	ln -sfn "$dir" "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/$name"
	printf '%s\n' "$dir/$name.conf"
}

write_meta() {
	local pkg="$1" profile="$2" tok="$3" uid="$4" user="$5" stage="${6:-}" parent="${7:-}"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/${pkg}.meta" \
		"$pkg" "$profile" "$tok" "$uid" "$user" \
		"2026-01-01T00:00:00Z" "2026-01-01T00:00:00Z" "void" "$stage" "$parent"
}

@test "gc guard: normal GC never removes Case D matching PNIX_TOKEN (even if unmanaged or referenced)" {
	make_profile shared >/dev/null
	export MOCK_INSTALLED="pnix-deadbeef00-shared pnix-deadbeef00-stray"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-shared-1.0_1 pnix-deadbeef00-stray-1.0_1"
	write_meta pnix-deadbeef00-shared shared deadbeef00 1000 usera
	write_meta pnix-deadbeef00-stray stray deadbeef00 1000 usera

	run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]
	! grep -q 'pnix-deadbeef00-shared' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-deadbeef00-stray' "$BATS_TEST_TMPDIR/backend-args"
	[[ "$output" == *"other-user:usera(1000)"* ]]
	[[ "$output" == *"xbps-remove -y pnix-deadbeef00-stray"* ]]
}

@test "gc guard: --token <HEX> -y rejects pure Case C and prints native root hint" {
	export MOCK_INSTALLED="pnix-a1b2c3d4e5-theirapp"
	export MOCK_MANUAL_PKGS="pnix-a1b2c3d4e5-theirapp-1.0_1"
	write_meta pnix-a1b2c3d4e5-theirapp theirapp a1b2c3d4e5 1000 usera

	run "$PNIX_ROOT/bin/pnix-gc.sh" --token a1b2c3d4e5 -y
	[ "$status" -eq 0 ]
	! grep -q 'pnix-a1b2c3d4e5-theirapp' "$BATS_TEST_TMPDIR/backend-args"
	[[ "$output" == *"other-user:usera(1000)"* ]]
	[[ "$output" == *"xbps-remove -y pnix-a1b2c3d4e5-theirapp"* ]]
}

@test "gc guard: --token <HEX> filters OWNER_UID per package on mixed C + B token regardless of order" {
	write_meta pnix-a1b2c3d4e5-firsttheirs firsttheirs a1b2c3d4e5 1000 usera
	write_meta pnix-a1b2c3d4e5-mymine mymine a1b2c3d4e5 1001 userb
	write_meta pnix-a1b2c3d4e5-lasttheirs lasttheirs a1b2c3d4e5 1000 usera

	export MOCK_INSTALLED="pnix-a1b2c3d4e5-firsttheirs pnix-a1b2c3d4e5-mymine pnix-a1b2c3d4e5-mymine-r1 pnix-a1b2c3d4e5-lasttheirs"
	export MOCK_MANUAL_PKGS="pnix-a1b2c3d4e5-firsttheirs-1.0_1 pnix-a1b2c3d4e5-mymine-1.0_1 pnix-a1b2c3d4e5-mymine-r1-1.0_1 pnix-a1b2c3d4e5-lasttheirs-1.0_1"

	run "$PNIX_ROOT/bin/pnix-gc.sh" --token a1b2c3d4e5 -y
	[ "$status" -eq 0 ]
	grep -q 'xbps-remove -y pnix-a1b2c3d4e5-mymine pnix-a1b2c3d4e5-mymine-r1' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-a1b2c3d4e5-firsttheirs' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-a1b2c3d4e5-lasttheirs' "$BATS_TEST_TMPDIR/backend-args"
	[[ "$output" == *"xbps-remove -y pnix-a1b2c3d4e5-firsttheirs"* ]]
	[[ "$output" == *"xbps-remove -y pnix-a1b2c3d4e5-lasttheirs"* ]]
}

@test "gc B/E protection: -f -y and --token skip managed B/E (snapshot or active desire + -r1) until A/F replaces" {
	local conf_snap
	conf_snap="$(make_profile snapped)"
	pnix_snapshot_write "$conf_snap" pnix-1111111111-snapped 1111111111 0
	pnix_snapshot_commit snapped
	rm -f "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/snapped"

	make_profile desired >/dev/null

	export MOCK_INSTALLED="pnix-1111111111-snapped pnix-1111111111-desired pnix-1111111111-desired-r1 pnix-1111111111-orphanbe pnix-1111111111-orphanbe-r1"
	export MOCK_MANUAL_PKGS="pnix-1111111111-snapped-1.0_1 pnix-1111111111-desired-1.0_1 pnix-1111111111-desired-r1-1.0_1 pnix-1111111111-orphanbe-1.0_1 pnix-1111111111-orphanbe-r1-1.0_1"
	write_meta pnix-1111111111-snapped snapped 1111111111 1001 userb
	write_meta pnix-1111111111-desired desired 1111111111 1001 userb
	write_meta pnix-1111111111-orphanbe orphanbe 1111111111 1001 userb

	# Only unmanaged orphanbe (+ -r1) is removed; snapped (a) and desired + desired-r1 (b) are protected.
	run "$PNIX_ROOT/bin/pnix-gc.sh" -f -y
	[ "$status" -eq 0 ]
	grep -q 'xbps-remove -y pnix-1111111111-orphanbe pnix-1111111111-orphanbe-r1' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-1111111111-snapped' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-1111111111-desired' "$BATS_TEST_TMPDIR/backend-args"

	: >"$BATS_TEST_TMPDIR/backend-args"
	run "$PNIX_ROOT/bin/pnix-gc.sh" --token 1111111111 -y
	[ "$status" -eq 0 ]
	! grep -q 'pnix-1111111111-snapped' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-1111111111-desired' "$BATS_TEST_TMPDIR/backend-args"

	# Once A/F replacement (deadbeef00-desired) is installed, desired B becomes eligible for cleanup!
	: >"$BATS_TEST_TMPDIR/backend-args"
	export MOCK_INSTALLED="pnix-deadbeef00-desired pnix-1111111111-desired pnix-1111111111-desired-r1"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-desired-1.0_1 pnix-1111111111-desired-1.0_1 pnix-1111111111-desired-r1-1.0_1"
	write_meta pnix-deadbeef00-desired desired deadbeef00 1001 userb

	run "$PNIX_ROOT/bin/pnix-gc.sh" -f -y
	[ "$status" -eq 0 ]
	grep -q 'xbps-remove -y pnix-1111111111-desired pnix-1111111111-desired-r1' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc Case E: normal and -f report legacy-token and skip; --token <HEX> -y cleans unmanaged Case E" {
	export MOCK_INSTALLED="pnix-9988776655-legacy"
	export MOCK_MANUAL_PKGS="pnix-9988776655-legacy-1.0_1"

	run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"legacy-token"* ]]
	! grep -q 'pnix-9988776655-legacy' "$BATS_TEST_TMPDIR/backend-args"

	run "$PNIX_ROOT/bin/pnix-gc.sh" -f -y
	[ "$status" -eq 0 ]
	[[ "$output" == *"legacy-token"* ]]
	! grep -q 'pnix-9988776655-legacy' "$BATS_TEST_TMPDIR/backend-args"

	run "$PNIX_ROOT/bin/pnix-gc.sh" --token 9988776655 -y
	[ "$status" -eq 0 ]
	[[ "$output" == *"legacy-token"* ]]
	grep -q 'xbps-remove -y pnix-9988776655-legacy' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc snapshots: B/E Type 1 cleans orphan snapshot/hooks (even if Case D collides) while --prune skips B/E Type 2" {
	local conf_t1 conf_t2
	# B Type 1 where Case D occupies same pkg name on system: cleans local state/hooks without removing Case D
	conf_t1="$(make_profile oldgone 'OWNED_PATHS="~/old_file"' 'post_remove() { touch "'"$BATS_TEST_TMPDIR"'/t1_hook"; }')"
	printf 'clean me\n' >"$HOME/old_file"
	pnix_snapshot_write "$conf_t1" pnix-1111111111-oldgone 1111111111 0
	pnix_snapshot_commit oldgone

	export MOCK_INSTALLED="pnix-1111111111-oldgone"
	export MOCK_MANUAL_PKGS="pnix-1111111111-oldgone-1.0_1"
	write_meta pnix-1111111111-oldgone oldgone 1111111111 1000 usera

	run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/t1_hook" ]
	[ ! -e "$HOME/old_file" ]
	[ ! -e "$(pnix_snapshot_installed_dir oldgone)" ]
	! grep -q 'pnix-1111111111-oldgone' "$BATS_TEST_TMPDIR/backend-args"

	# B Type 2: installed B package with snapshot -> --prune skips B snapshot
	conf_t2="$(make_profile oldkept)"
	pnix_snapshot_write "$conf_t2" pnix-1111111111-oldkept 1111111111 0
	pnix_snapshot_commit oldkept
	rm -f "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/oldkept"
	rm -f "$PNIX_PKG_META_DIR/pnix-1111111111-oldgone.meta"

	export MOCK_INSTALLED="pnix-1111111111-oldkept"
	export MOCK_MANUAL_PKGS="pnix-1111111111-oldkept-1.0_1"
	write_meta pnix-1111111111-oldkept oldkept 1111111111 1001 userb

	run "$PNIX_ROOT/bin/pnix-gc.sh" --prune
	[ "$status" -eq 0 ]
	[ -d "$(pnix_snapshot_installed_dir oldkept)" ]
	[[ "$output" == *"pnix-remove --token 1111111111 oldkept"* ]]
}

@test "gc meta: _pnix_gc_read_owner_meta falls back per key from partial -r1.meta to parent .meta" {
	# shellcheck source=../../utils/gc-common.sh
	source "$PNIX_ROOT/utils/gc-common.sh"

	mkdir -p "$PNIX_PKG_META_DIR"
	write_meta pnix-deadbeef00-stageapp stageapp deadbeef00 1001 userb
	printf 'OWNER_USER=userb\n' >"$PNIX_PKG_META_DIR/pnix-deadbeef00-stageapp-r1.meta"

	local owner_uid="" owner_user="" created=""
	_pnix_gc_read_owner_meta pnix-deadbeef00-stageapp-r1

	[ "$owner_uid" = "1001" ]
	[ "$owner_user" = "userb" ]
	[ "$created" = "2026-01-01T00:00:00Z" ]
}
