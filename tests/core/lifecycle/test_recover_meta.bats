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
	export PNIX_TOKEN="deadbeef00"
	export MOCK_INSTALLED=""
	export MOCK_MANUAL_PKGS=""
	export MOCK_LOG="$BATS_TEST_TMPDIR/mock.log"
	: >"$MOCK_LOG"
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/snapshot.sh
	source "$PNIX_ROOT/utils/snapshot.sh"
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
		"2024-01-01T00:00:00Z" "2024-01-01T00:00:00Z" "$PNIX_DISTRO"
}

write_profile_def() {
	local name="$1" version="${2:-1.0_1}" extra="${3:-}"
	local dir="$PNIX_ROOT/local/cached_profiles/$PNIX_DISTRO/$name"
	mkdir -p "$dir"
	cat >"$dir/$name.conf" <<EOF
NAME="$name"
VERSION="$version"
DESC="Test profile $name"
DEPS=""
TAGS="pkg"
$extra
EOF
	printf '%s\n' "$dir/$name.conf"
}

make_snapshot() {
	local name="$1" token="$2" conf="$3"
	pnix_snapshot_write "$conf" "pnix-$token-$name" "$token" 0
	pnix_snapshot_commit "$name"
}

make_meta_stub_driver() {
	local driver="$PNIX_ROOT/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-install.sh"
	mkdir -p "$(dirname "$driver")"
	cat >"$driver" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
{
  printf 'CONF=%s\n' "${1:-}"
  printf 'PNIX_META_ONLY=%s\n' "${PNIX_META_ONLY:-}"
  printf 'PNIX_TOKEN=%s\n' "${PNIX_TOKEN:-}"
  printf 'PNIX_NO_HOOKS=%s\n' "${PNIX_NO_HOOKS:-}"
  printf 'PNIX_PRESERVE_SNAPSHOT=%s\n' "${PNIX_PRESERVE_SNAPSHOT:-}"
} >>"$MOCK_LOG"
# Simulate creating the package-owned .meta file.
name="$(basename "${1%.conf}")"
pkg="pnix-${PNIX_TOKEN}-${name}"
mkdir -p "$PNIX_PKG_META_DIR"
printf 'SCHEMA=1\nPKG_NAME=%s\nPROFILE=%s\nTOKEN=%s\nOWNER_UID=%s\n' \
  "$pkg" "$name" "$PNIX_TOKEN" "$(id -u)" >"$PNIX_PKG_META_DIR/${pkg}.meta"
EOF
	chmod +x "$driver"
}

@test "recover: --snapshot and --meta conflict" {
	run "$PNIX_ROOT/bin/pnix-recover.sh" --snapshot --meta -y foo
	[ "$status" -ne 0 ]
	[[ "$output" == *"--snapshot"* ]]
	[[ "$output" == *"--meta"* ]]
}

@test "recover: --meta and --rotate-token conflict" {
	run "$PNIX_ROOT/bin/pnix-recover.sh" --meta --rotate-token -y
	[ "$status" -ne 0 ]
}

@test "recover: --snapshot and --rotate-token conflict" {
	run "$PNIX_ROOT/bin/pnix-recover.sh" --snapshot --rotate-token -y
	[ "$status" -ne 0 ]
}

@test "recover: no-meta dry-run plans meta recovery from snapshot without modifying disk" {
	local conf
	conf="$(write_profile_def app "2.0_1")"
	make_snapshot app "$PNIX_TOKEN" "$conf"
	register_pkg "pnix-${PNIX_TOKEN}-app"
	# Replace live profile definition so we can prove snapshot .conf is used.
	write_profile_def app "9.9_1" >/dev/null
	local snap_dir
	snap_dir="$(pnix_snapshot_installed_dir app)"

	run "$PNIX_ROOT/bin/pnix-recover.sh" -n app
	[ "$status" -eq 0 ]
	[[ "$output" == *"$snap_dir/app.conf"* ]]
	[ ! -f "$PNIX_PKG_META_DIR/pnix-${PNIX_TOKEN}-app.meta" ]
}

@test "recover: no-meta calls driver with PNIX_META_ONLY=1 and preserves snapshot" {
	local conf snap_dir hash_before hash_after
	conf="$(write_profile_def app "1.0_1")"
	make_snapshot app "$PNIX_TOKEN" "$conf"
	register_pkg "pnix-${PNIX_TOKEN}-app"
	snap_dir="$(pnix_snapshot_installed_dir app)"
	hash_before="$(pnix_snapshot_meta "$snap_dir" SNAPSHOT_HASH)"
	# Update live definition to confirm driver gets snapshot .conf instead.
	write_profile_def app "9.0_1" >/dev/null
	make_meta_stub_driver

	run "$PNIX_ROOT/bin/pnix-recover.sh" -y app
	[ "$status" -eq 0 ]
	hash_after="$(pnix_snapshot_meta "$snap_dir" SNAPSHOT_HASH)"
	[ "$hash_before" = "$hash_after" ]
	grep -qx "CONF=$snap_dir/app.conf" "$MOCK_LOG"
	grep -qx "PNIX_META_ONLY=1" "$MOCK_LOG"
	grep -qx "PNIX_TOKEN=$PNIX_TOKEN" "$MOCK_LOG"
	grep -qx "PNIX_NO_HOOKS=1" "$MOCK_LOG"
	grep -qx "PNIX_PRESERVE_SNAPSHOT=1" "$MOCK_LOG"
	[ -f "$PNIX_PKG_META_DIR/pnix-${PNIX_TOKEN}-app.meta" ]
}

@test "recover: --meta fails immediately when snapshot is missing (no fallback)" {
	write_profile_def app "1.0_1" >/dev/null
	register_pkg "pnix-${PNIX_TOKEN}-app"
	make_meta_stub_driver

	run "$PNIX_ROOT/bin/pnix-recover.sh" --meta -y app
	[ "$status" -ne 0 ]
	[ ! -s "$MOCK_LOG" ]
	[ ! -d "$(pnix_snapshot_installed_dir app)" ]
	[ ! -f "$PNIX_PKG_META_DIR/pnix-${PNIX_TOKEN}-app.meta" ]
}

@test "recover: no state recovers snapshot first then meta from rebuilt snapshot" {
	write_profile_def app "1.0_1" >/dev/null
	register_pkg "pnix-${PNIX_TOKEN}-app"
	make_meta_stub_driver
	local snap_dir
	snap_dir="$(pnix_snapshot_installed_dir app)"

	run "$PNIX_ROOT/bin/pnix-recover.sh" -y app
	[ "$status" -eq 0 ]
	[ "$(pnix_snapshot_status app "$PNIX_TOKEN")" = "valid" ]
	grep -qx "CONF=$snap_dir/app.conf" "$MOCK_LOG"
	grep -qx "PNIX_META_ONLY=1" "$MOCK_LOG"
	[ -f "$PNIX_PKG_META_DIR/pnix-${PNIX_TOKEN}-app.meta" ]
}

@test "recover: no state with missing definition skips meta recovery" {
	register_pkg "pnix-${PNIX_TOKEN}-ghost"
	make_meta_stub_driver

	run "$PNIX_ROOT/bin/pnix-recover.sh" -y ghost
	[ "$status" -ne 0 ]
	[ ! -s "$MOCK_LOG" ]
}

@test "recover: --snapshot on no state only rebuilds snapshot and skips meta" {
	write_profile_def app "1.0_1" >/dev/null
	register_pkg "pnix-${PNIX_TOKEN}-app"
	make_meta_stub_driver

	run "$PNIX_ROOT/bin/pnix-recover.sh" --snapshot -y app
	[ "$status" -eq 0 ]
	[ "$(pnix_snapshot_status app "$PNIX_TOKEN")" = "valid" ]
	[ ! -s "$MOCK_LOG" ]
	[ ! -f "$PNIX_PKG_META_DIR/pnix-${PNIX_TOKEN}-app.meta" ]
}

@test "recover: yes state skips cleanly without calling driver" {
	local conf
	conf="$(write_profile_def app "1.0_1")"
	make_snapshot app "$PNIX_TOKEN" "$conf"
	write_meta "pnix-${PNIX_TOKEN}-app" app "$PNIX_TOKEN" "$(id -u)" "$(id -un)"
	register_pkg "pnix-${PNIX_TOKEN}-app"
	make_meta_stub_driver

	run "$PNIX_ROOT/bin/pnix-recover.sh" -y app
	[ "$status" -eq 0 ]
	[ ! -s "$MOCK_LOG" ]
}

@test "recover: Case B/E preserves old token when recovering meta" {
	local old_tok="aaaa111122" conf
	unset PNIX_TOKEN
	conf="$(write_profile_def legacy "1.0_1")"
	make_snapshot legacy "$old_tok" "$conf"
	register_pkg "pnix-${old_tok}-legacy"
	make_meta_stub_driver

	run "$PNIX_ROOT/bin/pnix-recover.sh" -y legacy
	[ "$status" -eq 0 ]
	grep -qx "PNIX_TOKEN=$old_tok" "$MOCK_LOG"
	[ -f "$PNIX_PKG_META_DIR/pnix-${old_tok}-legacy.meta" ]
}

@test "recover: -a discovers no-meta packages" {
	local conf
	conf="$(write_profile_def app "1.0_1")"
	make_snapshot app "$PNIX_TOKEN" "$conf"
	register_pkg "pnix-${PNIX_TOKEN}-app"
	make_meta_stub_driver

	run "$PNIX_ROOT/bin/pnix-recover.sh" -a -y
	[ "$status" -eq 0 ]
	grep -qx "PNIX_META_ONLY=1" "$MOCK_LOG"
	[ -f "$PNIX_PKG_META_DIR/pnix-${PNIX_TOKEN}-app.meta" ]
}

@test "xbpsix-install: PNIX_META_ONLY=1 skips -Suy, hooks, record, and existing .meta stages" {
	local conf hook_log="$BATS_TEST_TMPDIR/hooks.log"
	conf="$(write_profile_def staged "1.0_1" 'PRE_DEPS="pkg-a
---
pkg-b"')"
	cat >"$(dirname "$conf")/staged-hooks.sh" <<EOF
pre_install() { echo pre_install >>"$hook_log"; }
post_install() { echo post_install >>"$hook_log"; }
pre_upgrade() { echo pre_upgrade >>"$hook_log"; }
post_upgrade() { echo post_upgrade >>"$hook_log"; }
final_cleanup() { echo final_cleanup >>"$hook_log"; }
EOF
	local pkg="pnix-${PNIX_TOKEN}-staged"
	register_pkg "$pkg"
	register_pkg "${pkg}-r1"
	register_pkg "${pkg}-r2"
	# Stage 1 already has .meta; stage 2 and main package are missing .meta.
	write_meta "${pkg}-r1" staged "$PNIX_TOKEN" "$(id -u)" "$(id -un)"

	# Mock xbps-query to return installed version 0.9_1 (different from conf 1.0_1).
	mkdir -p "$BATS_TEST_TMPDIR/bin"
	cat >"$BATS_TEST_TMPDIR/bin/xbps-query" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "-p" ] && [ "${2:-}" = "pkgver" ]; then
  echo "${3}-0.9_1"
  exit 0
fi
if [ "${1:-}" = "-f" ] || [ "${1:-}" = "-S" ]; then
  exit 0
fi
if [ "${1:-}" = "-l" ]; then
  for p in ${MOCK_INSTALLED:-}; do
    echo "ii ${p}-0.9_1 test"
  done
  exit 0
fi
if [ "${1:-}" = "-m" ]; then
  for p in ${MOCK_MANUAL_PKGS:-}; do
    echo "${p}-0.9_1"
  done
  exit 0
fi
exit 0
EOF
	chmod +x "$BATS_TEST_TMPDIR/bin/xbps-query"
	cat >"$BATS_TEST_TMPDIR/bin/xbps-create" <<'EOF'
#!/usr/bin/env bash
echo "xbps-create $*" >>"$MOCK_LOG"
# Capture generated pkgver from -n argument
while [ "$#" -gt 0 ]; do
  if [ "$1" = "-n" ]; then
    touch "${2}.xbps"
    break
  fi
  shift
done
EOF
	chmod +x "$BATS_TEST_TMPDIR/bin/xbps-create"
	cat >"$BATS_TEST_TMPDIR/bin/xbps-rindex" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
	chmod +x "$BATS_TEST_TMPDIR/bin/xbps-rindex"
	cat >"$BATS_TEST_TMPDIR/bin/xbps-install" <<'EOF'
#!/usr/bin/env bash
echo "xbps-install $*" >>"$MOCK_LOG"
exit 0
EOF
	chmod +x "$BATS_TEST_TMPDIR/bin/xbps-install"
	cat >"$BATS_TEST_TMPDIR/bin/elevate" <<'EOF'
#!/usr/bin/env bash
exec "$@"
EOF
	chmod +x "$BATS_TEST_TMPDIR/bin/elevate"
	export PATH="$BATS_TEST_TMPDIR/bin:$PATH"

	# Seed a pre-existing state record to confirm PNIX_META_ONLY does not overwrite it.
	pnix_record_set "$pkg" "olddigest" "0.9_1"

	run env PNIX_META_ONLY=1 PNIX_TOKEN="$PNIX_TOKEN" \
		"$PNIX_ROOT/drivers/xbps/xbpsix-install.sh" "$conf"
	[ "$status" -eq 0 ]
	[ ! -f "$hook_log" ]
	! grep -q "xbps-install.*-Suy" "$MOCK_LOG"
	grep -q "xbps-install -y -f --repository=.* ${pkg}-r2" "$MOCK_LOG"
	grep -q "xbps-install -y -f --repository=.* ${pkg}$" "$MOCK_LOG"
	! grep -q "${pkg}-r1" "$MOCK_LOG"
	grep -q -- "-n ${pkg}-0.9_1" "$MOCK_LOG"
	[ "$(pnix_record_get "$pkg")" = "olddigest 0.9_1" ]
}

@test "pnix-update: hints when no-meta packages exist" {
	local conf
	conf="$(write_profile_def app "1.0_1")"
	make_snapshot app "$PNIX_TOKEN" "$conf"
	register_pkg "pnix-${PNIX_TOKEN}-app"

	run "$PNIX_ROOT/bin/pnix-update.sh" --no-cores --no-profiles
	[ "$status" -ne 0 ]

	run "$PNIX_ROOT/bin/pnix-update.sh" --assume-no
	# Temp test repo has no .git/MANIFEST, so update warns about source copy,
	# and must still emit the no-meta recovery hint.
	[[ "$output" == *"pnix-recover -a"* ]]
	[[ "$output" == *"1 installed profile(s) are missing package .meta descriptors"* ]]
}

@test "pnix-list: --action recover selects no-meta profile (valid snapshot, missing .meta)" {
	local conf stub="$BATS_TEST_TMPDIR/stub-bin" rec_stub="$BATS_TEST_TMPDIR/rec-stub"
	conf="$(write_profile_def app "1.0_1")"
	make_snapshot app "$PNIX_TOKEN" "$conf"
	register_pkg "pnix-${PNIX_TOKEN}-app"
	mkdir -p "$stub"
	cat >"$stub/fzf" <<'EOF'
#!/usr/bin/env bash
printf 'profile:app:%s\n' "$PNIX_TOKEN"
EOF
	chmod +x "$stub/fzf"
	cat >"$rec_stub" <<EOF
#!/usr/bin/env bash
printf 'ARGS=%s\n' "\$*" >>"$MOCK_LOG"
EOF
	chmod +x "$rec_stub"

	PNIX_FZF_BIN="$stub/fzf" PNIX_RECOVER_BIN="$rec_stub" \
		PNIX_UI=auto PNIX_ASSUME_TTY=1 PNIX_NO_PROMPT=0 \
		run "$PNIX_ROOT/bin/pnix-list.sh" --installed --action recover -y
	[ "$status" -eq 0 ]
	grep -qx "ARGS=-y app" "$MOCK_LOG"
}

@test "actions menu: shows Recover for no-meta profile and invokes pnix-recover" {
	local conf menu_log="$BATS_TEST_TMPDIR/actions-menu" rec_stub="$BATS_TEST_TMPDIR/rec-stub"
	conf="$(write_profile_def app "1.0_1")"
	make_snapshot app "$PNIX_TOKEN" "$conf"
	register_pkg "pnix-${PNIX_TOKEN}-app"
	cat >"$rec_stub" <<EOF
#!/usr/bin/env bash
printf 'PNIX_TOKEN=%s ARGS=%s\n' "\${PNIX_TOKEN:-}" "\$*" >>"$MOCK_LOG"
EOF
	chmod +x "$rec_stub"

	# shellcheck source=../utils/actions.sh
	source "$PNIX_ROOT/utils/actions.sh"
	pnix_ui_menu() {
		printf '%s\n' "$@" >"$menu_log"
		printf '%s\n' "$(pnix_msg msg.list_action_recover)"
	}

	PNIX_RECOVER_BIN="$rec_stub" run pnix_actions_menu 1 0 $'[profile]\tapp\t1.0_1\t-\tpkg\tTest'
	[ "$status" -eq 0 ]
	grep -q 'pnix-recover' "$menu_log"
	grep -qx "PNIX_TOKEN=$PNIX_TOKEN ARGS=-y app" "$MOCK_LOG"
}
