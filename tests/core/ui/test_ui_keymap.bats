#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Shared keymap: gum and fzf use the same selection keys.

load helper

bats_require_minimum_version 1.5.0

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/ui.sh
	source "$PNIX_ROOT/utils/ui.sh"
	STUB="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB"
	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_FZF_LOG:?}"
mapfile -t lines
[ ${#lines[@]} -gt 0 ] || exit 1
printf '%s\n' "${lines[0]}"
EOF
	cat >"$STUB/gum" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_GUM_LOG:?}"
cmd="${1:-}"
shift || true
case "$cmd" in
	style)
		sep=0
		for arg in "$@"; do
			if [ "$sep" -eq 1 ]; then
				printf '%s\n' "$arg"
			elif [ "$arg" = "--" ]; then
				sep=1
			fi
		done
		;;
	choose)
		lines=()
		sep=0
		for arg in "$@"; do
			if [ "$sep" -eq 1 ]; then
				lines+=("$arg")
			elif [ "$arg" = "--" ]; then
				sep=1
			fi
		done
		[ ${#lines[@]} -gt 0 ] || exit 1
		printf '%s\n' "${lines[0]}"
		;;
	*) exit 1 ;;
esac
EOF
	chmod +x "$STUB/fzf" "$STUB/gum"
	export PNIX_FZF_BIN="$STUB/fzf"
	export PNIX_GUM_BIN="$STUB/gum"
	export MOCK_FZF_LOG="$BATS_TEST_TMPDIR/fzf.log"
	export MOCK_GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	export PNIX_UI=fzf
	export PNIX_LANG=en
	unset PNIX_NO_PROMPT
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "keymap: shared key constants match the convention" {
	[ "$PNIX_UI_KEY_TOGGLE" = "tab" ]
	[ "$PNIX_UI_KEY_SELECT_ALL" = "ctrl+a" ]
	[ "$PNIX_UI_KEY_CONFIRM" = "enter" ]
	[ "$PNIX_UI_KEY_CANCEL" = "esc" ]
}

@test "keymap: multi fzf binds Tab to toggle" {
	run bash -c 'source "$1/utils/common.sh"; printf "a\nb\n" | pnix_ui_pick --multi --tool fzf' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	grep -q -- '--bind tab:toggle+down' "$MOCK_FZF_LOG"
}

@test "keymap: multi fzf binds ctrl+a to select all" {
	run bash -c 'source "$1/utils/common.sh"; printf "a\nb\n" | pnix_ui_pick --multi --tool fzf' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	grep -q -- '--bind ctrl-a:select-all' "$MOCK_FZF_LOG"
}

@test "keymap: fzf binds enter and esc from the shared constants" {
	run bash -c 'source "$1/utils/common.sh"; printf "a\n" | pnix_ui_pick --tool fzf' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	grep -q -- '--bind enter:accept' "$MOCK_FZF_LOG"
	grep -q -- '--bind esc:abort' "$MOCK_FZF_LOG"
}

@test "keymap: multi fzf leaves x free for filtering" {
	run bash -c 'source "$1/utils/common.sh"; printf "a\nb\n" | pnix_ui_pick --multi --tool fzf' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	! grep -q 'x:toggle' "$MOCK_FZF_LOG"
	! grep -q 'space:toggle' "$MOCK_FZF_LOG"
}

@test "keymap: single select has no toggle binding" {
	run bash -c 'source "$1/utils/common.sh"; printf "a\nb\n" | pnix_ui_pick --tool fzf' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	! grep -q -- '--multi' "$MOCK_FZF_LOG"
	! grep -q 'tab:toggle+down' "$MOCK_FZF_LOG"
}

@test "keymap: multi header shows title, hint and columns in English" {
	run bash -c 'source "$1/utils/common.sh"; printf "a\nb\n" | pnix_ui_pick --multi --tool fzf --instruction "Select packages to install:" --header "Source / name"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	grep -q 'Select packages to install:' "$MOCK_FZF_LOG"
	grep -q -- '--border-label' "$MOCK_FZF_LOG"
	grep -q 'Tab: select' "$MOCK_FZF_LOG"
	grep -q 'Ctrl+A: select all' "$MOCK_FZF_LOG"
	grep -q 'Source / name' "$MOCK_FZF_LOG"
}

@test "keymap: multi header is localized in Vietnamese" {
	run bash -c 'source "$1/utils/common.sh"; export PNIX_LANG=vi; printf "a\nb\n" | pnix_ui_pick --multi --tool fzf --instruction "$(pnix_msg msg.ui_pick_multi_title)"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	grep -q 'Chọn các gói muốn cài:' "$MOCK_FZF_LOG"
	grep -q 'Ctrl+A: chọn hết' "$MOCK_FZF_LOG"
}

@test "keymap: gum choose receives the same multi header" {
	run bash -c 'source "$1/utils/common.sh"; printf "a\nb\n" | pnix_ui_pick --multi --tool gum --instruction "Select packages to install:" --header "Source / name"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	grep -q 'Select packages to install:' "$MOCK_GUM_LOG"
	grep -q 'Tab: select' "$MOCK_GUM_LOG"
	grep -q 'Source / name' "$MOCK_GUM_LOG"
}

@test "keymap: search keeps multi and the shared instruction" {
	mkdir -p "$PNIX_ROOT/profiles/void/office"
	cat >"$PNIX_ROOT/profiles/void/office/office.conf" <<'EOF'
NAME="office"
VERSION="1.0_1"
DESC="Office profile"
DEPS=""
TAGS="office"
EOF
	export PNIX_UI_PICKER=fzf
	run "$PNIX_ROOT/bin/pnix-search.sh" --yes --no-install office
	[ "$status" -eq 0 ]
	grep -q -- '--multi' "$MOCK_FZF_LOG"
	grep -q 'Select packages to install:' "$MOCK_FZF_LOG"
}

@test "keymap: --plain search does not call fzf" {
	mkdir -p "$PNIX_ROOT/profiles/void/office"
	cat >"$PNIX_ROOT/profiles/void/office/office.conf" <<'EOF'
NAME="office"
VERSION="1.0_1"
DESC="Office profile"
DEPS=""
TAGS="office"
EOF
	run "$PNIX_ROOT/bin/pnix-search.sh" --plain office
	[ "$status" -eq 0 ]
	[ ! -s "$MOCK_FZF_LOG" ]
}

@test "keymap: fzf scrolls the preview with Shift+arrows, Ctrl+U/D and Alt+arrows" {
	run bash -c 'source "$1/utils/common.sh"; printf "a\n" | pnix_ui_pick --tool fzf --preview "echo hi"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	grep -q -- '--bind shift-up:preview-up' "$MOCK_FZF_LOG"
	grep -q -- '--bind shift-down:preview-down' "$MOCK_FZF_LOG"
	grep -q -- '--bind shift-page-up:preview-page-up' "$MOCK_FZF_LOG"
	grep -q -- '--bind shift-page-down:preview-page-down' "$MOCK_FZF_LOG"
	grep -q -- '--bind ctrl-u:preview-half-page-up' "$MOCK_FZF_LOG"
	grep -q -- '--bind ctrl-d:preview-half-page-down' "$MOCK_FZF_LOG"
	grep -q -- '--bind alt-up:preview-up' "$MOCK_FZF_LOG"
	grep -q -- '--bind alt-down:preview-down' "$MOCK_FZF_LOG"
	grep -q -- '--preview-label Ctrl+U/D · Alt+↑↓ · Shift+↑↓: scroll preview' "$MOCK_FZF_LOG"
}

@test "keymap: plain menu fallback still works" {
	run --separate-stderr bash -c 'source "$1/utils/common.sh"; printf "1\n" | pnix_ui_menu --plain -- a b' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "$output" = "a" ]
}
