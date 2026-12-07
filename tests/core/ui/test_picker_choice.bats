#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Picker choice: fzf by default, plain when PNIX_UI=plain.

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
	# shellcheck source=../utils/list.sh
	source "$PNIX_ROOT/utils/list.sh"
	# shellcheck source=../utils/catalog.sh
	source "$PNIX_ROOT/utils/catalog.sh"
	# shellcheck source=../utils/keyword.sh
	source "$PNIX_ROOT/utils/keyword.sh"
	# shellcheck source=../utils/search.sh
	source "$PNIX_ROOT/utils/search.sh"
	STUB="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB"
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
	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_FZF_LOG:?}"
mapfile -t lines
[ ${#lines[@]} -gt 0 ] || exit 1
printf '%s\n' "${lines[0]}"
EOF
	chmod +x "$STUB/gum" "$STUB/fzf"
	export PNIX_GUM_BIN="$STUB/gum"
	export PNIX_FZF_BIN="$STUB/fzf"
	export MOCK_GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	export MOCK_FZF_LOG="$BATS_TEST_TMPDIR/fzf.log"
	export PNIX_UI=auto
	export PNIX_ASSUME_TTY=1
	export PNIX_LANG=en
	unset PNIX_UI_PICKER PNIX_NO_PROMPT
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "picker choice: fzf is the default and no menu is shown" {
	run pnix_search_choose_picker
	[ "$status" -eq 0 ]
	[ "$output" = "fzf" ]
	[ ! -s "$MOCK_GUM_LOG" ]
}

@test "picker choice: PNIX_UI_PICKER=fzf keeps fzf" {
	export PNIX_UI_PICKER=fzf
	run pnix_search_choose_picker
	[ "$status" -eq 0 ]
	[ "$output" = "fzf" ]
}

@test "picker choice: PNIX_UI_PICKER=gum is ignored and keeps fzf" {
	export PNIX_UI_PICKER=gum
	run pnix_search_choose_picker
	[ "$status" -eq 0 ]
	[ "$output" = "fzf" ]
	[ ! -s "$MOCK_GUM_LOG" ]
}

@test "picker choice: PNIX_UI_PICKER=auto falls back to fzf" {
	export PNIX_UI_PICKER=auto
	run pnix_search_choose_picker
	[ "$status" -eq 0 ]
	[ "$output" = "fzf" ]
}

@test "picker choice: a forced fzf UI keeps fzf" {
	export PNIX_UI=fzf
	run pnix_search_choose_picker
	[ "$status" -eq 0 ]
	[ "$output" = "fzf" ]
}

@test "picker choice: a forced gum UI still picks with fzf" {
	export PNIX_UI=gum
	run pnix_search_choose_picker
	[ "$status" -eq 0 ]
	[ "$output" = "fzf" ]
}

@test "picker choice: PNIX_UI=plain returns plain" {
	export PNIX_UI=plain
	run pnix_search_choose_picker
	[ "$status" -eq 0 ]
	[ "$output" = "plain" ]
}

@test "picker choice: search goes straight to fzf without a menu" {
	mkdir -p "$PNIX_ROOT/profiles/void/office"
	cat >"$PNIX_ROOT/profiles/void/office/office.conf" <<'EOF'
NAME="office"
VERSION="1.0_1"
DESC="Office profile"
DEPS=""
TAGS="office"
EOF
	run "$PNIX_ROOT/bin/pnix-search.sh" --yes --no-install office
	[ "$status" -eq 0 ]
	grep -q -- '--multi' "$MOCK_FZF_LOG"
	! grep -q 'choose' "$MOCK_GUM_LOG"
}

@test "picker choice: --plain skips the picker" {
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

@test "picker choice: no results skips the picker" {
	run "$PNIX_ROOT/bin/pnix-search.sh" --yes khongtontai
	[ "$status" -eq 1 ]
	[ ! -s "$MOCK_FZF_LOG" ]
}
