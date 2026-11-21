#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Picker choice: gum by default, optional fzf preview, exit.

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
		if [ -n "${MOCK_GUM_SELECT:-}" ]; then
			found=0
			for line in "${lines[@]}"; do
				case "$line" in
					*"$MOCK_GUM_SELECT"*)
						printf '%s\n' "$line"
						found=1
						;;
				esac
			done
			[ "$found" -eq 1 ] || exit 1
		else
			printf '%s\n' "${lines[0]}"
		fi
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

@test "picker choice: the default menu offers gum, fzf and exit" {
	run pnix_search_choose_picker
	[ "$status" -eq 0 ]
	[ "$output" = "gum" ]
	grep -q 'Choose quickly with gum' "$MOCK_GUM_LOG"
	grep -q 'Filter and preview with fzf' "$MOCK_GUM_LOG"
	grep -q 'Exit without choosing' "$MOCK_GUM_LOG"
}

@test "picker choice: choosing fzf returns fzf" {
	export MOCK_GUM_SELECT="preview with fzf"
	run pnix_search_choose_picker
	[ "$status" -eq 0 ]
	[ "$output" = "fzf" ]
}

@test "picker choice: choosing exit returns nothing" {
	export MOCK_GUM_SELECT="Exit without choosing"
	run pnix_search_choose_picker
	[ "$status" -eq 0 ]
	[ -z "$output" ]
}

@test "picker choice: PNIX_UI_PICKER=fzf skips the menu" {
	export PNIX_UI_PICKER=fzf
	run pnix_search_choose_picker
	[ "$status" -eq 0 ]
	[ "$output" = "fzf" ]
	[ ! -s "$MOCK_GUM_LOG" ]
}

@test "picker choice: PNIX_UI_PICKER=gum shows the menu" {
	export PNIX_UI_PICKER=gum
	run pnix_search_choose_picker
	[ "$status" -eq 0 ]
	[ "$output" = "gum" ]
	grep -q 'Choose quickly with gum' "$MOCK_GUM_LOG"
}

@test "picker choice: PNIX_UI_PICKER=auto returns auto" {
	export PNIX_UI_PICKER=auto
	run pnix_search_choose_picker
	[ "$status" -eq 0 ]
	[ "$output" = "auto" ]
	[ ! -s "$MOCK_GUM_LOG" ]
}

@test "picker choice: the fzf item is hidden when fzf is missing" {
	unset PNIX_FZF_BIN
	run pnix_search_choose_picker
	[ "$status" -eq 0 ]
	[ "$output" = "gum" ]
	grep -q 'Choose quickly with gum' "$MOCK_GUM_LOG"
	! grep -q 'Filter and preview with fzf' "$MOCK_GUM_LOG"
}

@test "picker choice: a missing gum falls back to fzf for the menu" {
	unset PNIX_GUM_BIN
	run pnix_search_choose_picker
	[ "$status" -eq 0 ]
	[ "$output" = "gum" ]
	grep -q -- '--layout=reverse' "$MOCK_FZF_LOG"
}

@test "picker choice: search uses the menu before the picker" {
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
	[[ "$output" == *"office"* ]]
	grep -q 'Choose quickly with gum' "$MOCK_GUM_LOG"
}

@test "picker choice: select uses the menu before the picker" {
	mkdir -p "$PNIX_ROOT/catalog"
	printf 'office\tlibreoffice\tOffice suite\toffice\t-\t-\n' >"$PNIX_ROOT/catalog/void-catalog.tsv"
	run "$PNIX_ROOT/bin/pnix-select.sh" --yes
	grep -q 'Choose quickly with gum' "$MOCK_GUM_LOG"
}

@test "picker choice: --plain skips the menu" {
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
	[ ! -s "$MOCK_GUM_LOG" ]
}

@test "picker choice: no results skips the menu" {
	run "$PNIX_ROOT/bin/pnix-search.sh" --yes khongtontai
	[ "$status" -eq 1 ]
	[ ! -s "$MOCK_GUM_LOG" ]
}
