#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Module 127: unified pnix-list / --installed / --all-tokens table, preview,
# scroll keys, --pkg-names and context action menu.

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
	export PNIX_LANG=en
	export PNIX_DISTRO=void
	export PNIX_BACKEND=xbps
	export PNIX_TOKEN=9f8e7d6c5b
	export PNIX_FAKE_UID=1000
	export PNIX_FAKE_USER=usera
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/ownership.sh
	source "$PNIX_ROOT/utils/ownership.sh"
	STUB="$BATS_TEST_TMPDIR/stub-bin"
	mkdir -p "$STUB"

	local cached="$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void"
	mkdir -p "$cached/tools" "$cached/alpha"
	cat >"$cached/tools/tools.conf" <<'EOF'
NAME="tools"
VERSION="1.0_1"
DESC="Everyday CLI tools"
DEPS="ripgrep fd"
TAGS="cli"
EOF
	cat >"$cached/alpha/alpha.conf" <<'EOF'
NAME="alpha"
VERSION="2.0_1"
DESC="Alpha profile"
DEPS="bat"
TAGS="cli"
EOF
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-9f8e7d6c5b-tools.meta" \
		"pnix-9f8e7d6c5b-tools" "tools" "9f8e7d6c5b" "1000" "usera" \
		"2026-01-01T00:00:00Z" "2026-01-02T00:00:00Z" "void"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-a1b2c3d4e5-chrome.meta" \
		"pnix-a1b2c3d4e5-chrome" "chrome" "a1b2c3d4e5" "1001" "userb" \
		"2026-01-01T00:00:00Z" "2026-01-02T00:00:00Z" "void"
	export MOCK_INSTALLED="pnix-9f8e7d6c5b-tools pnix-a1b2c3d4e5-chrome"
	export MOCK_MANUAL_PKGS="pnix-9f8e7d6c5b-tools-1.0_1 pnix-a1b2c3d4e5-chrome-1.0_1"
}

teardown() {
	pnix_test_assert_clean_repo
}

make_stubs() {
	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
is_menu=0
for arg in "$@"; do
  [ "$arg" = "--nth=1" ] && is_menu=1
done
if [ "$is_menu" -eq 1 ]; then
  mapfile -t opts
  : >"${BATS_TEST_TMPDIR}/menu-items"
  for o in "${opts[@]}"; do
    printf '%s\n' "${o%%$'\t'*}" >>"${BATS_TEST_TMPDIR}/menu-items"
  done
  for o in "${opts[@]}"; do
    label="${o%%$'\t'*}"
    case "$label" in *"${MOCK_MENU_PICK:-Cancel}"*) printf '%s\n' "$o"; exit 0 ;; esac
  done
  exit 130
fi
printf '%s\n' "$*" >"${BATS_TEST_TMPDIR}/fzf-args"
cat >"${BATS_TEST_TMPDIR}/fzf-input"
if [ -n "${MOCK_FZF_MATCH:-}" ]; then
  grep -F -- "$MOCK_FZF_MATCH" "${BATS_TEST_TMPDIR}/fzf-input" || true
else
  sed -n '1p' "${BATS_TEST_TMPDIR}/fzf-input"
fi
EOF
	cat >"$STUB/gum" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = "choose" ]; then
  shift
  opts=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --header | --height | --limit) shift 2 ;;
      --*) shift ;;
      *) opts+=("$1"); shift ;;
    esac
  done
  printf '%s\n' "${opts[@]}" >"${BATS_TEST_TMPDIR}/menu-items"
  for o in "${opts[@]}"; do
    case "$o" in *"${MOCK_MENU_PICK:-Cancel}"*) printf '%s\n' "$o"; exit 0 ;; esac
  done
  exit 130
fi
exit 0
EOF
	for n in install remove recover gc; do
		cat >"$STUB/pnix-$n" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"\${BATS_TEST_TMPDIR}/call-$n"
EOF
	done
	chmod +x "$STUB"/*
	export PNIX_FZF_BIN="$STUB/fzf" PNIX_GUM_BIN="$STUB/gum"
	export PNIX_INSTALL_BIN="$STUB/pnix-install" PNIX_REMOVE_BIN="$STUB/pnix-remove"
	export PNIX_RECOVER_BIN="$STUB/pnix-recover" PNIX_GC_BIN="$STUB/pnix-gc"
}

tty_env() {
	unset PNIX_NO_PROMPT
	export PNIX_ASSUME_TTY=1 PNIX_UI=auto PNIX_NO_SELF_UPDATE_CHECK=1
}

@test "unified-list: default plain table merges installed profile into one row" {
	run "$PNIX_ROOT/bin/pnix-list.sh" --plain
	[ "$status" -eq 0 ]
	[ "$(printf '%s\n' "$output" | grep -cE '(^|[[:space:]])tools([[:space:]]|$)')" -eq 1 ]
	printf '%s\n' "$output" | grep -E '(^|[[:space:]])tools([[:space:]]|$)' | grep -q 'installed'
	printf '%s\n' "$output" | grep -E '(^|[[:space:]])tools([[:space:]]|$)' | grep -q '9f8e7d6c5b'
	printf '%s\n' "$output" | grep -E '(^|[[:space:]])tools([[:space:]]|$)' | grep -q 'Everyday CLI tools'
	printf '%s\n' "$output" | grep -E '(^|[[:space:]])alpha([[:space:]]|$)' | grep -q 'Alpha profile'
	[[ "$output" != *"pnix-9f8e7d6c5b-tools"* ]]
}

@test "unified-list: --installed --plain shows only current-token rows with stripped names" {
	run --separate-stderr "$PNIX_ROOT/bin/pnix-list.sh" --installed --plain
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -E '(^|[[:space:]])tools([[:space:]]|$)' | grep -q 'installed'
	printf '%s\n' "$output" | grep -E '(^|[[:space:]])tools([[:space:]]|$)' | grep -q '9f8e7d6c5b'
	[[ "$output" != *"pnix-9f8e7d6c5b-tools"* ]]
	[[ "$output" != *"chrome"* ]]
	[[ "$output" != *"alpha"* ]]
	[[ "$stderr" == *"1 additional pnix package(s) belonging to other user(s)"* ]]
}

@test "unified-list: --all-tokens --plain lists both own and foreign rows" {
	run "$PNIX_ROOT/bin/pnix-list.sh" --all-tokens --plain
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -E '(^|[[:space:]])tools([[:space:]]|$)' | grep -q '9f8e7d6c5b'
	printf '%s\n' "$output" | grep -E '(^|[[:space:]])chrome([[:space:]]|$)' | grep -q 'a1b2c3d4e5'
}

@test "unified-list: --pkg-names prints full package names and --names prints profile names" {
	run "$PNIX_ROOT/bin/pnix-list.sh" --installed --pkg-names
	[ "$status" -eq 0 ]
	[ "$output" = "pnix-9f8e7d6c5b-tools" ]
	run "$PNIX_ROOT/bin/pnix-list.sh" --all-tokens --pkg-names
	[ "$status" -eq 0 ]
	[[ "${lines[0]}" == "pnix-9f8e7d6c5b-tools" ]]
	[[ "${lines[1]}" == "pnix-a1b2c3d4e5-chrome" ]]
	PNIX_UI=fzf run "$PNIX_ROOT/bin/pnix-list.sh" --installed --pkg-names
	[ "$output" = "pnix-9f8e7d6c5b-tools" ]
	run "$PNIX_ROOT/bin/pnix-list.sh" --installed --names
	[ "$output" = "tools" ]
}

@test "unified-list: --long adds a CONF PATH column before DESC without truncation" {
	run "$PNIX_ROOT/bin/pnix-list.sh" --plain --long
	[ "$status" -eq 0 ]
	[[ "${lines[0]}" == *"CONF PATH"*"DESC"* ]]
	[[ "$output" == *"/tools/tools.conf"* ]]
}

@test "unified-list: TTY picker receives stripped profile names in all three modes" {
	make_stubs
	tty_env
	local mode
	for mode in "" "--installed" "--all-tokens"; do
		rm -f "$BATS_TEST_TMPDIR/fzf-args" "$BATS_TEST_TMPDIR/fzf-input"
		# shellcheck disable=SC2086
		run "$PNIX_ROOT/bin/pnix-list.sh" $mode --no-install
		[ "$status" -eq 0 ]
		[ -s "$BATS_TEST_TMPDIR/fzf-input" ]
		grep -q 'tools' "$BATS_TEST_TMPDIR/fzf-input"
		! grep -q 'pnix-9f8e7d6c5b-' "$BATS_TEST_TMPDIR/fzf-input"
	done
}

@test "unified-list: picker binds Ctrl+U/D and Alt+arrows plus Shift+arrows for preview scroll" {
	make_stubs
	tty_env
	run "$PNIX_ROOT/bin/pnix-list.sh" --no-install
	[ "$status" -eq 0 ]
	local a
	for a in 'ctrl-u:preview-half-page-up' 'ctrl-d:preview-half-page-down' \
		'alt-up:preview-up' 'alt-down:preview-down' \
		'shift-up:preview-up' 'shift-down:preview-down'; do
		grep -q -- "$a" "$BATS_TEST_TMPDIR/fzf-args"
	done
	grep -qE -- '--preview-row|--id \{1\}' "$BATS_TEST_TMPDIR/fzf-args"
	grep -q 'Ctrl+U/D' "$BATS_TEST_TMPDIR/fzf-args"
}

@test "unified-list: preview shows metadata, details with hooks and raw conf" {
	local inst="$BATS_TEST_TMPDIR/inst.tsv"
	printf 'name\tstate\ttoken\towner_uid\ntools\tinstalled\t9f8e7d6c5b\t1000\n' >"$inst"
	run "$PNIX_ROOT/libexec/pnix-core" preview --distro void --id "profile:tools:9f8e7d6c5b" --installed-file "$inst"
	[ "$status" -eq 0 ]
	[[ "$output" == *"tools"* ]]
	[[ "$output" == *"local"* || "$output" == *"cached"* ]]
	[[ "$output" == *"installed"* ]]
	[[ "$output" == *"9f8e7d6c5b"* ]]
	[[ "$output" == *"missing"* ]]
	[[ "$output" == *"ripgrep"* ]]
	[[ "$output" == *'DEPS="ripgrep fd"'* ]]
}

@test "unified-list: preview of an uninstalled profile hides installed token and shows raw conf" {
	local inst="$BATS_TEST_TMPDIR/inst.tsv"
	printf 'name\tstate\ttoken\towner_uid\n' >"$inst"
	run "$PNIX_ROOT/libexec/pnix-core" preview --distro void --id "profile:alpha" --installed-file "$inst"
	[ "$status" -eq 0 ]
	[[ "$output" == *"alpha"* ]]
	[[ "$output" != *"9f8e7d6c5b"* ]]
	[[ "$output" == *'NAME="alpha"'* ]]
}

@test "unified-list: preview of a foreign orphan without meta does not fail" {
	local inst="$BATS_TEST_TMPDIR/inst.tsv"
	printf 'name\tstate\ttoken\towner_uid\nchrome\tother-user:userb(1001)\ta1b2c3d4e5\t1001\n' >"$inst"
	run "$PNIX_ROOT/libexec/pnix-core" preview --distro void --id "other:chrome:a1b2c3d4e5:1001" --installed-file "$inst"
	[ "$status" -eq 0 ]
	[[ "$output" == *"chrome"* ]]
	[[ "$output" == *"other-user:userb(1001)"* ]]
	[[ "$output" == *"read-only"* ]]
}

@test "unified-list: menu for an uninstalled profile offers Install and Edit but not Remove" {
	make_stubs
	tty_env
	MOCK_FZF_MATCH="alpha" MOCK_MENU_PICK="Cancel" run "$PNIX_ROOT/bin/pnix-list.sh"
	[ "$status" -eq 0 ]
	grep -qx 'Install' "$BATS_TEST_TMPDIR/menu-items"
	grep -qx 'Edit' "$BATS_TEST_TMPDIR/menu-items"
	grep -qx 'Cancel' "$BATS_TEST_TMPDIR/menu-items"
	! grep -q 'Remove' "$BATS_TEST_TMPDIR/menu-items"
	! grep -q 'Recover' "$BATS_TEST_TMPDIR/menu-items"
	! grep -q 'foreign' "$BATS_TEST_TMPDIR/menu-items"
}

@test "unified-list: menu for an installed profile offers Update, Recover (no snapshot) and Remove" {
	make_stubs
	tty_env
	MOCK_FZF_MATCH="tools" MOCK_MENU_PICK="Update" run "$PNIX_ROOT/bin/pnix-list.sh" --installed -y
	[ "$status" -eq 0 ]
	grep -q 'Update (pnix-install -u)' "$BATS_TEST_TMPDIR/menu-items"
	grep -q 'Recover snapshot' "$BATS_TEST_TMPDIR/menu-items"
	grep -qx 'Remove' "$BATS_TEST_TMPDIR/menu-items"
	grep -qx -- '-u -y tools' "$BATS_TEST_TMPDIR/call-install"
}

@test "unified-list: Recover action calls pnix-recover for installed profiles without snapshot" {
	make_stubs
	tty_env
	MOCK_FZF_MATCH="tools" MOCK_MENU_PICK="Recover" run "$PNIX_ROOT/bin/pnix-list.sh" --installed -y
	[ "$status" -eq 0 ]
	grep -qx -- '-y tools' "$BATS_TEST_TMPDIR/call-recover"
}

@test "unified-list: other-user rows are read-only while old-token rows offer pnix-gc --token" {
	make_stubs
	tty_env
	# Other user (UID 1001) is strictly read-only in --all-tokens.
	MOCK_FZF_MATCH="chrome" run "$PNIX_ROOT/bin/pnix-list.sh" --all-tokens -y
	[ "$status" -eq 0 ]
	[ ! -f "$BATS_TEST_TMPDIR/menu-items" ]
	[ ! -f "$BATS_TEST_TMPDIR/call-gc" ]
	[[ "$output" == *"read-only reference"* ]]

	# Same user under an older token offers old-token cleanup via pnix-gc --token.
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-a1b2c3d4e5-chrome.meta" \
		"pnix-a1b2c3d4e5-chrome" "chrome" "a1b2c3d4e5" "1000" "usera" \
		"2026-01-01T00:00:00Z" "2026-01-02T00:00:00Z" "void"
	MOCK_FZF_MATCH="chrome" MOCK_MENU_PICK="Clean old/legacy" run "$PNIX_ROOT/bin/pnix-list.sh" --installed -y
	[ "$status" -eq 0 ]
	grep -q 'Clean old/legacy token' "$BATS_TEST_TMPDIR/menu-items"
	! grep -qx 'Install' "$BATS_TEST_TMPDIR/menu-items"
	! grep -qx 'Remove' "$BATS_TEST_TMPDIR/menu-items"
	grep -qx -- '--token a1b2c3d4e5 -y' "$BATS_TEST_TMPDIR/call-gc"
}

@test "unified-list: --action works the same in every mode" {
	make_stubs
	tty_env
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-a1b2c3d4e5-chrome.meta" \
		"pnix-a1b2c3d4e5-chrome" "chrome" "a1b2c3d4e5" "1000" "usera" \
		"2026-01-01T00:00:00Z" "2026-01-02T00:00:00Z" "void"
	MOCK_FZF_MATCH="tools" run "$PNIX_ROOT/bin/pnix-list.sh" --installed --action update -y
	[ "$status" -eq 0 ]
	grep -qx -- '-u -y tools' "$BATS_TEST_TMPDIR/call-install"
	MOCK_FZF_MATCH="tools" run "$PNIX_ROOT/bin/pnix-list.sh" --installed --action recover -y
	[ "$status" -eq 0 ]
	grep -qx -- '-y tools' "$BATS_TEST_TMPDIR/call-recover"
	MOCK_FZF_MATCH="chrome" run "$PNIX_ROOT/bin/pnix-list.sh" --all-tokens --action gc-token -y
	[ "$status" -eq 0 ]
	grep -qx -- '--token a1b2c3d4e5 -y' "$BATS_TEST_TMPDIR/call-gc"
	run "$PNIX_ROOT/bin/pnix-list.sh" --action bogus
	[ "$status" -eq 1 ]
	[[ "$output" == *"Invalid action: bogus"* ]]
}

@test "unified-list: internal callers use --installed --pkg-names (not the human table)" {
	local root="$REAL_ROOT"
	local f
	for f in bin/pnix-gc.sh bin/pnix-recover.sh bin/pnix-remove.sh uninstall.sh utils/profile-picker.sh; do
		! grep -n "awk 'NR > 2" "$root/$f"
		grep -qE -- '--installed --pkg-names|pnix_ownership_inventory|pnix_installed_state_file' "$root/$f"
	done
}
