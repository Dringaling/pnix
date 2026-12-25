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
	export MOCK_INSTALLED="pnix-deadbeef00-myapp"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-myapp"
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
	local name="$1" extra="${2:-}" hook="${3:-true}"
	local dir="$PNIX_ROOT/cached_profiles/void/$name"
	mkdir -p "$dir"
	cat >"$dir/$name.conf" <<EOF
NAME="$name"
VERSION="1.0_1"
DESC="Test profile"
DEPS=""
$extra
TAGS="pkg"
EOF
	printf '%s\n' "$hook" >"$dir/$name-hooks.sh"
	printf '%s\n' "$dir/$name.conf"
}

make_snapshot() {
	local conf="$1" name="$2"
	pnix_snapshot_write "$conf" "pnix-deadbeef00-$name" deadbeef00 0
	pnix_snapshot_commit "$name"
}

@test "remove snapshot: hooks come from the installed snapshot" {
	conf="$(make_profile myapp 'OWNED_PATHS="~/.local/bin/tool"' \
		'post_remove() { touch "$BATS_TEST_TMPDIR/snapshot_hook"; }')"
	mkdir -p "$HOME/.local/bin"
	printf 'x\n' >"$HOME/.local/bin/tool"
	make_snapshot "$conf" myapp
	d="$(pnix_snapshot_installed_dir myapp)"
	printf 'post_remove() { touch "$BATS_TEST_TMPDIR/definition_hook"; }\n' \
		>"$PNIX_ROOT/cached_profiles/void/myapp/myapp-hooks.sh"
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp -y
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/snapshot_hook" ]
	[ ! -e "$BATS_TEST_TMPDIR/definition_hook" ]
	[ ! -e "$HOME/.local/bin/tool" ]
	[ ! -e "$(pnix_snapshot_installed_dir myapp)" ]
}

@test "remove snapshot: works after the definition is deleted" {
	conf="$(make_profile myapp)"
	make_snapshot "$conf" myapp
	rm -rf "$PNIX_ROOT/cached_profiles/void/myapp"
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp -y
	[ "$status" -eq 0 ]
	[ ! -e "$(pnix_snapshot_installed_dir myapp)" ]
	grep -q 'xbps-remove -y pnix-deadbeef00-myapp' "$BATS_TEST_TMPDIR/backend-args"
}

@test "remove snapshot: cleans up when the package is already gone" {
	conf="$(make_profile myapp '' \
		'post_remove() { touch "$BATS_TEST_TMPDIR/hook_ran"; }')"
	make_snapshot "$conf" myapp
	export MOCK_INSTALLED=""
	export MOCK_MANUAL_PKGS=""
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp -y
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/hook_ran" ]
	[ ! -e "$(pnix_snapshot_installed_dir myapp)" ]
}

@test "remove snapshot: missing snapshot with a package installed refuses" {
	make_profile myapp >/dev/null
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp
	[ "$status" -ne 0 ]
	[[ "$output" == *"Snapshot missing"* ]]
}

@test "remove snapshot: --no-cleanup removes only the package" {
	make_profile myapp '' 'post_remove() { touch "$BATS_TEST_TMPDIR/hook_ran"; }' >/dev/null
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp --no-cleanup
	[ "$status" -eq 0 ]
	grep -q 'xbps-remove -y pnix-deadbeef00-myapp' "$BATS_TEST_TMPDIR/backend-args"
	[ ! -e "$BATS_TEST_TMPDIR/hook_ran" ]
	[ ! -e "$(pnix_snapshot_installed_dir myapp)" ]
}

@test "remove snapshot: backend failure keeps the snapshot" {
	conf="$(make_profile myapp)"
	make_snapshot "$conf" myapp
	export MOCK_BACKEND_FAIL=1
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp -y
	[ "$status" -ne 0 ]
	[ -d "$(pnix_snapshot_installed_dir myapp)" ]
}

@test "remove snapshot: --no-hooks keeps the snapshot" {
	conf="$(make_profile myapp)"
	make_snapshot "$conf" myapp
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp --no-hooks
	[ "$status" -eq 0 ]
	[ -d "$(pnix_snapshot_installed_dir myapp)" ]
}

@test "remove snapshot: --force bypasses a hash mismatch only" {
	conf="$(make_profile myapp)"
	make_snapshot "$conf" myapp
	installed="$(pnix_snapshot_installed_dir myapp)"
	chmod u+w "$installed/myapp.conf"
	printf '\n# changed\n' >>"$installed/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp --force -y
	[ "$status" -eq 0 ]
	[ ! -e "$installed" ]
}

@test "remove snapshot: --force still refuses a symlinked snapshot file" {
	conf="$(make_profile myapp)"
	make_snapshot "$conf" myapp
	installed="$(pnix_snapshot_installed_dir myapp)"
	chmod -R u+w "$installed"
	rm -f "$installed/myapp.conf"
	ln -s /etc/hostname "$installed/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp --force -y
	[ "$status" -ne 0 ]
}

@test "remove snapshot: interactive recover-before-remove in remove_one (yes and no)" {
	make_profile myapp 'OWNED_PATHS="~/myapp_owned"' \
		'post_remove() { touch "'"$BATS_TEST_TMPDIR"'/myapp_hook"; }' >/dev/null
	printf 'owned\n' >"$HOME/myapp_owned"
	export PNIX_ASSUME_TTY=1
	export PNIX_UI=plain
	unset PNIX_NO_PROMPT

	# Declining recover-before-remove refuses and keeps the package
	run bash -c 'printf "n\n" | "$1/bin/pnix-remove.sh" myapp' _ "$PNIX_ROOT"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Snapshot missing"* ]]
	[ ! -f "$BATS_TEST_TMPDIR/backend-args" ] || ! grep -q 'xbps-remove' "$BATS_TEST_TMPDIR/backend-args"

	# Accepting recover-before-remove recovers snapshot and removes package + owned path
	run bash -c 'printf "y\nn\n3\n" | "$1/bin/pnix-remove.sh" myapp' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/myapp_hook" ]
	[ ! -e "$HOME/myapp_owned" ]
	[ ! -e "$(pnix_snapshot_installed_dir myapp)" ]
	grep -q 'xbps-remove -y pnix-deadbeef00-myapp' "$BATS_TEST_TMPDIR/backend-args"
}

@test "remove snapshot: picker partial-recovery fallback skips failed item when declined" {
	make_profile beta 'OWNED_PATHS="~/beta_owned"' \
		'post_remove() { touch "'"$BATS_TEST_TMPDIR"'/beta_hook"; }' >/dev/null
	printf 'owned\n' >"$HOME/beta_owned"
	export MOCK_INSTALLED="pnix-deadbeef00-beta pnix-deadbeef00-nofile"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-beta-1.0_1 pnix-deadbeef00-nofile-1.0_1"

	local stub="$BATS_TEST_TMPDIR/stub"
	mkdir -p "$stub"
	cat >"$stub/fzf" <<'EOF'
#!/usr/bin/env bash
is_menu=0
for arg in "$@"; do
  [ "$arg" = "--nth=1" ] && is_menu=1
done
if [ "$is_menu" -eq 1 ]; then
  while IFS= read -r line; do
    case "$line" in *"pnix-recover"*) printf '%s\n' "$line"; exit 0 ;; esac
  done
  exit 1
fi
cat >"${BATS_TEST_TMPDIR}/fzf-input"
awk -F'\t' '$1 ~ /^profile:(beta|nofile)(:|$)/' "${BATS_TEST_TMPDIR}/fzf-input"
EOF
	cat >"$stub/gum" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  choose)
    shift
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --header | --height | --limit) shift 2 ;;
        --*) shift ;;
        *)
          case "$1" in *"pnix-recover"*) printf '%s\n' "$1"; exit 0 ;; esac
          shift
          ;;
      esac
    done
    exit 1
    ;;
  confirm)
    exit 1
    ;;
esac
exit 0
EOF
	chmod +x "$stub/fzf" "$stub/gum"
	export PNIX_FZF_BIN="$stub/fzf"
	export PNIX_GUM_BIN="$stub/gum"
	export PNIX_UI=auto
	export PNIX_ASSUME_TTY=1
	unset PNIX_NO_PROMPT

	run "$PNIX_ROOT/bin/pnix-remove.sh"
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/beta_hook" ]
	[ ! -e "$HOME/beta_owned" ]
	grep -q 'xbps-remove -y pnix-deadbeef00-beta$' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-deadbeef00-nofile' "$BATS_TEST_TMPDIR/backend-args"
	[[ "$output" == *"Recovery failed"* ]]
	[[ "$output" == *"Skipped"* ]]
}
