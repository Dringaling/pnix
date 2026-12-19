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
	export MOCK_INSTALLED=""
	export MOCK_MANUAL_PKGS=""
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/snapshot.sh
	source "$PNIX_ROOT/utils/snapshot.sh"
	rm -f "$BATS_TEST_TMPDIR/backend-args"
}

teardown() {
	chmod -R u+w "$PNIX_STATE_DIR" 2>/dev/null || true
	pnix_test_assert_clean_repo
}

register_pkg() {
	local pkg="$1"
	MOCK_INSTALLED="${MOCK_INSTALLED:+$MOCK_INSTALLED }$pkg"
	MOCK_MANUAL_PKGS="${MOCK_MANUAL_PKGS:+$MOCK_MANUAL_PKGS }$pkg"
	export MOCK_INSTALLED MOCK_MANUAL_PKGS
}

write_meta() {
	local pkg="$1" name="$2" token="$3" uid="$4" user="$5"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/${pkg}.meta" \
		"$pkg" "$name" "$token" "$uid" "$user" \
		"2024-01-01T00:00:00Z" "2024-01-01T00:00:00Z" void
}

make_installed() {
	local name="$1" token="$2" uid="${3:-$(id -u)}" user="${4:-$(id -un)}"
	local dir="$PNIX_ROOT/local/cached_profiles/void/$name"
	mkdir -p "$dir"
	cat >"$dir/$name.conf" <<EOF
NAME="$name"
VERSION="1.0_1"
DESC="Test profile"
DEPS=""
TAGS="pkg"
EOF
	pnix_snapshot_write "$dir/$name.conf" "pnix-$token-$name" "$token" 0
	pnix_snapshot_commit "$name"
	write_meta "pnix-$token-$name" "$name" "$token" "$uid" "$user"
	register_pkg "pnix-$token-$name"
}

state_token() {
	sed -n 's/^PNIX_TOKEN=//p' "$PNIX_STATE_FILE"
}

rotate() {
	run "$PNIX_ROOT/bin/pnix-recover.sh" --rotate-token "$@"
}

@test "rotate: generates a token that no installed package uses" {
	local used="$BATS_TEST_TMPDIR/random-used"
	write_meta pnix-1111111111-other other 1111111111 9999 other
	write_meta pnix-deadbeef00-mine mine deadbeef00 "$(id -u)" "$(id -un)"
	unset PNIX_TOKEN
	rm -f "$PNIX_STATE_FILE" "$used"
	_pnix_token_random() {
		if [ -e "$BATS_TEST_TMPDIR/random-used" ]; then
			printf 'cafebabe12\n'
		else
			: >"$BATS_TEST_TMPDIR/random-used"
			printf '1111111111\n'
		fi
	}
	run pnix_token_ensure
	[ "$status" -eq 0 ]
	[ "$output" = "cafebabe12" ]
	[ "$(state_token)" = "cafebabe12" ]
}

@test "rotate: Case D conflict moves only the current user's package" {
	make_installed foo deadbeef00
	make_installed bar deadbeef00 9999 other
	rotate -y
	[ "$status" -eq 0 ]
	new="$(state_token)"
	[ -n "$new" ]
	[ "$new" != "deadbeef00" ]
	grep -q "xbps-remove .*pnix-deadbeef00-foo" "$BATS_TEST_TMPDIR/backend-args"
	! grep -q "xbps-remove .*pnix-deadbeef00-bar" "$BATS_TEST_TMPDIR/backend-args"
	grep -q "xbps-install .*pnix-$new-foo" "$BATS_TEST_TMPDIR/backend-args"
	[ -f "$PNIX_PKG_META_DIR/pnix-deadbeef00-bar.meta" ]
	installed="$(pnix_snapshot_installed_dir foo)"
	[ "$(pnix_snapshot_meta "$installed" TOKEN)" = "$new" ]
	[ "$(pnix_snapshot_meta "$installed" PKG_NAME)" = "pnix-$new-foo" ]
	[ "$(pnix_snapshot_status foo "$new")" = "valid" ]
}

@test "rotate: --from-token moves a legacy package and its stage helper" {
	make_installed foo aaaa111122
	write_meta pnix-aaaa111122-foo-r1 foo aaaa111122 "$(id -u)" "$(id -un)"
	register_pkg pnix-aaaa111122-foo-r1
	rotate --from-token aaaa111122 -y
	[ "$status" -eq 0 ]
	new="$(state_token)"
	[ "$new" != "aaaa111122" ]
	grep -q "xbps-remove .*pnix-aaaa111122-foo-r1" "$BATS_TEST_TMPDIR/backend-args"
	grep -q "xbps-remove .*pnix-aaaa111122-foo" "$BATS_TEST_TMPDIR/backend-args"
	grep -q "xbps-install .*pnix-$new-foo" "$BATS_TEST_TMPDIR/backend-args"
}

@test "rotate: never runs profile hooks" {
	local marker="$BATS_TEST_TMPDIR/hook-ran"
	local dir="$PNIX_ROOT/local/cached_profiles/void/hooked"
	mkdir -p "$dir"
	cat >"$dir/hooked.conf" <<'EOF'
NAME="hooked"
VERSION="1.0_1"
DESC="Hook test"
DEPS=""
TAGS="pkg"
EOF
	cat >"$dir/hooked-hooks.sh" <<EOF
pre_remove() { echo pre_remove >>"$marker"; }
post_remove() { echo post_remove >>"$marker"; }
pre_install() { echo pre_install >>"$marker"; }
post_install() { echo post_install >>"$marker"; }
pre_upgrade() { echo pre_upgrade >>"$marker"; }
post_upgrade() { echo post_upgrade >>"$marker"; }
EOF
	pnix_snapshot_write "$dir/hooked.conf" pnix-deadbeef00-hooked deadbeef00 0
	pnix_snapshot_commit hooked
	write_meta pnix-deadbeef00-hooked hooked deadbeef00 "$(id -u)" "$(id -un)"
	register_pkg pnix-deadbeef00-hooked
	rotate -y
	[ "$status" -eq 0 ]
	[ ! -e "$marker" ]
}

@test "rotate: preserves snapshot content and only rewrites meta" {
	make_installed foo deadbeef00
	local dir="$PNIX_ROOT/local/cached_profiles/void/foo"
	printf '\n# snapshot-v1\n' >>"$dir/foo.conf"
	installed="$(pnix_snapshot_installed_dir foo)"
	pnix_snapshot_rm "$installed"
	pnix_snapshot_write "$dir/foo.conf" pnix-deadbeef00-foo deadbeef00 0
	pnix_snapshot_commit foo
	installed="$(pnix_snapshot_installed_dir foo)"
	before_inode="$(stat -c '%i' "$installed/foo.conf")"
	cat >"$dir/foo.conf" <<'EOF'
NAME="foo"
VERSION="1.0_1"
DESC="Test profile"
DEPS=""
# cached-v2
TAGS="pkg"
EOF
	rotate -y
	[ "$status" -eq 0 ]
	new="$(state_token)"
	grep -q '# snapshot-v1' "$installed/foo.conf"
	! grep -q '# cached-v2' "$installed/foo.conf"
	[ "$(stat -c '%i' "$installed/foo.conf")" = "$before_inode" ]
	[ "$(pnix_snapshot_meta "$installed" TOKEN)" = "$new" ]
	[ "$(pnix_snapshot_meta "$installed" PKG_NAME)" = "pnix-$new-foo" ]
	[ "$(pnix_snapshot_status foo "$new")" = "valid" ]
}

@test "rotate: --dry-run changes nothing" {
	make_installed foo deadbeef00
	pnix_token_write deadbeef00 "2024-01-01T00:00:00Z"
	rotate -n
	[ "$status" -eq 0 ]
	[ "$(state_token)" = "deadbeef00" ]
	[ ! -e "$BATS_TEST_TMPDIR/backend-args" ]
	installed="$(pnix_snapshot_installed_dir foo)"
	[ "$(pnix_snapshot_meta "$installed" TOKEN)" = "deadbeef00" ]
}

@test "rotate: non-interactive without --yes refuses" {
	make_installed foo deadbeef00
	pnix_token_write deadbeef00 "2024-01-01T00:00:00Z"
	rotate
	[ "$status" -ne 0 ]
	[[ "$output" == *"--yes"* ]]
	[ "$(state_token)" = "deadbeef00" ]
	[ ! -e "$BATS_TEST_TMPDIR/backend-args" ]
}

@test "rotate: token_ensure reuses a same-owner token only when interactive" {
	write_meta pnix-aaaa111122-mine mine aaaa111122 "$(id -u)" "$(id -un)"
	unset PNIX_TOKEN
	rm -f "$PNIX_STATE_FILE"
	_pnix_token_random() { printf 'cafebabe12\n'; }
	run pnix_token_ensure
	[ "$status" -eq 0 ]
	[ "$output" = "cafebabe12" ]
	[ "$output" != "aaaa111122" ]
	[ "$(state_token)" = "cafebabe12" ]
}

@test "rotate: token_ensure reuses a same-owner token on confirmation" {
	write_meta pnix-aaaa111122-mine mine aaaa111122 "$(id -u)" "$(id -un)"
	unset PNIX_TOKEN
	rm -f "$PNIX_STATE_FILE"
	export PNIX_NO_PROMPT=0
	export PNIX_ASSUME_TTY=1
	pnix_token_reuse_ask() { return 0; }
	run pnix_token_ensure
	[ "$status" -eq 0 ]
	[ "$output" = "aaaa111122" ]
	[ "$(state_token)" = "aaaa111122" ]
}
