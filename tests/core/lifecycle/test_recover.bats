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
	export MOCK_INSTALLED="pnix-deadbeef00-myapp"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-myapp"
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

make_definition() {
	local name="$1" deps="${2:-}" dir="$PNIX_ROOT/cached_profiles/void/$1"
	mkdir -p "$dir"
	cat >"$dir/$name.conf" <<EOF
NAME="$name"
VERSION="1.0_1"
DESC="Test profile"
DEPS=""
$deps
TAGS="pkg"
EOF
	printf '%s\n' "$dir/$name.conf"
}

recover() {
	run "$PNIX_ROOT/bin/pnix-recover.sh" "$@"
}

@test "recover: rebuilds a missing snapshot from the definition" {
	conf="$(make_definition myapp)"
	recover myapp --yes
	[ "$status" -eq 0 ]
	installed="$(pnix_snapshot_installed_dir myapp)"
	[ -f "$installed/meta" ]
	[ "$(pnix_snapshot_meta "$installed" ADOPTED)" = "1" ]
	[ "$(pnix_snapshot_meta "$installed" PKG_NAME)" = "pnix-deadbeef00-myapp" ]
	pnix_snapshot_validate "$installed"
}

@test "recover: quarantines a broken snapshot" {
	conf="$(make_definition myapp)"
	pnix_snapshot_write "$conf" pnix-deadbeef00-myapp deadbeef00 1
	pnix_snapshot_commit myapp
	installed="$(pnix_snapshot_installed_dir myapp)"
	chmod u+w "$installed/myapp.conf"
	printf '\n# broken\n' >>"$installed/myapp.conf"
	recover myapp --yes
	[ "$status" -eq 0 ]
	[ -d "$(pnix_snapshot_broken_root)/myapp."* ]
	pnix_snapshot_validate "$installed"
}

@test "recover: skips a valid snapshot" {
	conf="$(make_definition myapp)"
	pnix_snapshot_write "$conf" pnix-deadbeef00-myapp deadbeef00 0
	pnix_snapshot_commit myapp
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-deadbeef00-myapp.meta" \
		pnix-deadbeef00-myapp myapp deadbeef00 "$(id -u)" "$(id -un)" \
		"2024-01-01T00:00:00Z" "2024-01-01T00:00:00Z" void
	recover myapp --yes
	[ "$status" -eq 0 ]
	[[ "$output" == *"already has a valid snapshot"* ]]
}

@test "recover: skips a package that is not installed" {
	make_definition ghost >/dev/null
	export MOCK_INSTALLED=""
	export MOCK_MANUAL_PKGS=""
	recover ghost --yes
	[ "$status" -eq 0 ]
	[ ! -e "$(pnix_snapshot_installed_dir ghost)" ]
}

@test "recover: fails when the definition is missing" {
	recover myapp --yes
	[ "$status" -ne 0 ]
	[[ "$output" == *"No profile definition"* ]]
}

@test "recover: --all rebuilds every installed profile" {
	make_definition myapp >/dev/null
	make_definition otherapp >/dev/null
	export MOCK_INSTALLED="pnix-deadbeef00-myapp pnix-deadbeef00-otherapp"
	export MOCK_MANUAL_PKGS="$MOCK_INSTALLED"
	recover --all --yes
	[ "$status" -eq 0 ]
	[ -f "$(pnix_snapshot_installed_dir myapp)/meta" ]
	[ -f "$(pnix_snapshot_installed_dir otherapp)/meta" ]
}

@test "recover: --dry-run writes nothing" {
	make_definition myapp >/dev/null
	recover myapp --dry-run
	[ "$status" -eq 0 ]
	[[ "$output" == *"Would rebuild"* ]]
	[ ! -e "$(pnix_snapshot_installed_dir myapp)" ]
	[ ! -e "$(pnix_snapshot_staging_dir myapp)" ]
}

@test "recover: non-interactive without --yes refuses" {
	make_definition myapp >/dev/null
	recover myapp
	[ "$status" -ne 0 ]
	[[ "$output" == *"--yes"* ]]
	[ ! -e "$(pnix_snapshot_installed_dir myapp)" ]
}

@test "recover: refuses a duplicate OWNED_PATHS path" {
	conf="$(make_definition myapp 'OWNED_PATHS="~/.local/bin/shared"')"
	other="$(make_definition otherapp 'OWNED_PATHS="~/.local/bin/shared"')"
	pnix_snapshot_write "$other" pnix-deadbeef00-otherapp deadbeef00 0
	pnix_snapshot_commit otherapp
	recover myapp --yes
	[ "$status" -ne 0 ]
	[[ "$output" == *"another snapshot"* ]]
	[ ! -e "$(pnix_snapshot_installed_dir myapp)" ]
}

@test "recover: flat definition becomes a flat snapshot" {
	conf="$PNIX_ROOT/cached_profiles/void/flat.conf"
	cat >"$conf" <<'EOF'
NAME="flat"
VERSION="1.0_1"
DESC="Flat"
DEPS=""
EOF
	export MOCK_INSTALLED="pnix-deadbeef00-flat"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-flat"
	recover flat --yes
	[ "$status" -eq 0 ]
	[ "$(pnix_snapshot_meta "$(pnix_snapshot_installed_dir flat)" LAYOUT)" = "flat" ]
}

@test "recover: help exits 0" {
	run "$PNIX_ROOT/bin/pnix-recover.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"--all"* ]]
	[[ "$output" == *"--dry-run"* ]]
}

@test "recover: install.sh ships the command" {
	grep -q 'SCRIPTS=.*recover' "$REAL_ROOT/install.sh"
}
