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
	local dir="$PNIX_ROOT/cached_profiles/void/myapp"
	mkdir -p "$dir/assets"
	cat >"$dir/myapp.conf" <<'EOF'
NAME="myapp"
VERSION="1.0_1"
DESC="Test profile"
DEPS=""
TAGS="pkg"
EOF
	cat >"$dir/myapp-hooks.sh" <<'EOF'
post_install() { :; }
EOF
	printf 'hook.done|Done\n' >"$dir/myapp-hooks.en.log"
	printf 'hook.done|Xong\n' >"$dir/myapp-hooks.vi.log"
	printf '#!/bin/sh\n' >"$dir/assets/tool"
	chmod +x "$dir/assets/tool"
	printf 'commit=abcdef1\npath=cached_profiles/void/myapp/myapp.conf\n' >"$dir/.pnix-origin"
	printf '%s\n' "$dir/myapp.conf"
}

write_snapshot() {
	local conf="$1" adopted="${2:-0}"
	pnix_snapshot_write "$conf" "pnix-deadbeef00-myapp" "deadbeef00" "$adopted"
}

@test "snapshot: directory profile copies conf, hooks, logs and assets" {
	conf="$(make_profile)"
	run write_snapshot "$conf"
	[ "$status" -eq 0 ]
	staging="$(pnix_snapshot_staging_dir myapp)"
	[ -f "$staging/myapp.conf" ]
	[ -f "$staging/myapp-hooks.sh" ]
	[ -f "$staging/myapp-hooks.en.log" ]
	[ -f "$staging/myapp-hooks.vi.log" ]
	[ -f "$staging/assets/tool" ]
	[ ! -e "$staging/.pnix-origin" ]
	[ "$(pnix_snapshot_meta "$staging" PKG_NAME)" = "pnix-deadbeef00-myapp" ]
	[ "$(pnix_snapshot_meta "$staging" TOKEN)" = "deadbeef00" ]
	[ "$(pnix_snapshot_meta "$staging" LAYOUT)" = "dir" ]
	[ "$(pnix_snapshot_meta "$staging" ADOPTED)" = "0" ]
	[ -n "$(pnix_snapshot_meta "$staging" DIGEST)" ]
	[ -n "$(pnix_snapshot_meta "$staging" SNAPSHOT_HASH)" ]
}

@test "snapshot: flat profile has no assets" {
	conf="$PNIX_ROOT/cached_profiles/void/flat.conf"
	cat >"$conf" <<'EOF'
NAME="flat"
VERSION="1.0_1"
DESC="Flat"
DEPS=""
EOF
	run pnix_snapshot_write "$conf" pnix-deadbeef00-flat deadbeef00 0
	[ "$status" -eq 0 ]
	staging="$(pnix_snapshot_staging_dir flat)"
	[ "$(pnix_snapshot_meta "$staging" LAYOUT)" = "flat" ]
	[ ! -e "$staging/assets" ]
}

@test "snapshot: asset symlink is rejected" {
	conf="$(make_profile)"
	ln -s /etc/hostname "$PNIX_ROOT/cached_profiles/void/myapp/assets/link"
	run write_snapshot "$conf"
	[ "$status" -ne 0 ]
}

@test "snapshot: binary asset is rejected" {
	conf="$(make_profile)"
	printf '\0\1\2' >"$PNIX_ROOT/cached_profiles/void/myapp/assets/blob"
	run write_snapshot "$conf"
	[ "$status" -ne 0 ]
}

@test "snapshot: hash is stable for identical content" {
	conf="$(make_profile)"
	write_snapshot "$conf"
	first="$(pnix_snapshot_meta "$(pnix_snapshot_staging_dir myapp)" SNAPSHOT_HASH)"
	write_snapshot "$conf"
	second="$(pnix_snapshot_meta "$(pnix_snapshot_staging_dir myapp)" SNAPSHOT_HASH)"
	[ "$first" = "$second" ]
}

@test "snapshot: commit seals permissions and removes staging" {
	conf="$(make_profile)"
	write_snapshot "$conf"
	run pnix_snapshot_commit myapp
	[ "$status" -eq 0 ]
	installed="$(pnix_snapshot_installed_dir myapp)"
	[ -d "$installed" ]
	[ ! -e "$(pnix_snapshot_staging_dir myapp)" ]
	[ "$(stat -c '%a' "$installed")" = "500" ]
	[ "$(stat -c '%a' "$installed/myapp.conf")" = "400" ]
}

@test "snapshot: validate accepts a fresh snapshot" {
	conf="$(make_profile)"
	write_snapshot "$conf"
	pnix_snapshot_commit myapp
	run pnix_snapshot_validate "$(pnix_snapshot_installed_dir myapp)"
	[ "$status" -eq 0 ]
}

@test "snapshot: validate rejects a modified file" {
	conf="$(make_profile)"
	write_snapshot "$conf"
	pnix_snapshot_commit myapp
	installed="$(pnix_snapshot_installed_dir myapp)"
	chmod u+w "$installed/myapp.conf"
	printf '\n# changed\n' >>"$installed/myapp.conf"
	run pnix_snapshot_validate "$installed"
	[ "$status" -ne 0 ]
}

@test "snapshot: validate rejects a symlink" {
	conf="$(make_profile)"
	write_snapshot "$conf"
	pnix_snapshot_commit myapp
	installed="$(pnix_snapshot_installed_dir myapp)"
	chmod -R u+w "$installed"
	rm -f "$installed/myapp.conf"
	ln -s /etc/hostname "$installed/myapp.conf"
	run pnix_snapshot_validate "$installed"
	[ "$status" -ne 0 ]
}

@test "snapshot: commit replaces the old snapshot without leftovers" {
	conf="$(make_profile)"
	write_snapshot "$conf"
	pnix_snapshot_commit myapp
	printf '\n# v2\n' >>"$conf"
	write_snapshot "$conf"
	run pnix_snapshot_commit myapp
	[ "$status" -eq 0 ]
	installed="$(pnix_snapshot_installed_dir myapp)"
	grep -q '# v2' "$installed/myapp.conf"
	! find "$(dirname "$installed")" -name 'myapp.old.*' -print -quit | grep -q .
}

@test "snapshot: prepare sets ADOPTED when the package is recorded but the snapshot is gone" {
	conf="$(make_profile)"
	pnix_record_set pnix-deadbeef00-myapp abc 1
	run pnix_snapshot_prepare "$conf" myapp pnix-deadbeef00-myapp deadbeef00
	[ "$status" -eq 0 ]
	[ "$(pnix_snapshot_meta "$(pnix_snapshot_staging_dir myapp)" ADOPTED)" = "1" ]
}

@test "snapshot: prepare refuses a snapshot from another backend" {
	conf="$(make_profile)"
	PNIX_BACKEND=apt write_snapshot "$conf"
	pnix_snapshot_commit myapp
	export PNIX_BACKEND=xbps
	run pnix_snapshot_prepare "$conf" myapp pnix-deadbeef00-myapp deadbeef00
	[ "$status" -ne 0 ]
}

@test "snapshot: finalize keeps an identical installed snapshot" {
	conf="$(make_profile)"
	write_snapshot "$conf"
	pnix_snapshot_commit myapp
	installed="$(pnix_snapshot_installed_dir myapp)"
	before="$(stat -c '%i' "$installed/meta")"
	write_snapshot "$conf"
	run pnix_snapshot_finalize myapp
	[ "$status" -eq 0 ]
	[ "$(stat -c '%i' "$installed/meta")" = "$before" ]
	[ ! -e "$(pnix_snapshot_staging_dir myapp)" ]
}

@test "snapshot: pnix-install creates the snapshot" {
	make_profile >/dev/null
	run "$PNIX_ROOT/bin/pnix-install.sh" myapp
	[ "$status" -eq 0 ]
	installed="$(pnix_snapshot_installed_dir myapp)"
	[ -f "$installed/meta" ]
	[ -f "$installed/myapp.conf" ]
	[ ! -e "$installed/.pnix-origin" ]
}

@test "snapshot: failed install keeps the staging draft" {
	make_profile >/dev/null
	export MOCK_BACKEND_FAIL=1
	run "$PNIX_ROOT/bin/pnix-install.sh" myapp
	[ "$status" -ne 0 ]
	[ -d "$(pnix_snapshot_staging_dir myapp)" ]
	[ ! -e "$(pnix_snapshot_installed_dir myapp)" ]
}

@test "snapshot: quarantine avoids nesting on same-second directory collision" {
	conf="$(make_profile)"
	write_snapshot "$conf"
	pnix_snapshot_commit myapp
	broken_root="$(pnix_snapshot_broken_root)"
	mkdir -p "$broken_root"
	ts="$(date +%s)"
	mkdir -p "$broken_root/myapp.${ts}" "$broken_root/myapp.$((ts + 1))"
	run pnix_snapshot_quarantine myapp
	[ "$status" -eq 0 ]
	[[ "$output" == "${broken_root}/myapp."*.1 ]]
	[ -d "$output" ]
	[ -f "$output/myapp.conf" ]
	[ ! -e "$broken_root/myapp.${ts}/myapp" ]
	[ ! -e "$broken_root/myapp.$((ts + 1))/myapp" ]
}

@test "snapshot: quarantine avoids collision with dangling symlink" {
	conf="$(make_profile)"
	write_snapshot "$conf"
	pnix_snapshot_commit myapp
	broken_root="$(pnix_snapshot_broken_root)"
	mkdir -p "$broken_root"
	ts="$(date +%s)"
	ln -s /nonexistent/target "$broken_root/myapp.${ts}"
	ln -s /nonexistent/target "$broken_root/myapp.$((ts + 1))"
	run pnix_snapshot_quarantine myapp
	[ "$status" -eq 0 ]
	[[ "$output" == "${broken_root}/myapp."*.1 ]]
	[ -d "$output" ]
	[ -f "$output/myapp.conf" ]
	[ -L "$broken_root/myapp.${ts}" ]
}
