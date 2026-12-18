#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Shared five-step flow: banner, select, action, confirm, run, result.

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
		case "${MOCK_GUM_CHOOSE_MODE:-first}" in
			cancel) exit 130 ;;
			all) printf '%s\n' "${lines[@]}" ;;
			*) printf '%s\n' "${lines[0]}" ;;
		esac
		;;
	confirm) exit "${MOCK_GUM_CONFIRM_RC:-0}" ;;
	input) printf '%s\n' "${MOCK_GUM_INPUT:-value}" ;;
	spin)
		while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do
			shift
		done
		[ "$#" -gt 0 ] && shift
		"$@"
		;;
	*) exit 1 ;;
esac
EOF
	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_FZF_LOG:?}"
[ "${MOCK_FZF_CANCEL:-0}" = "1" ] && exit 130
mapfile -t lines
[ ${#lines[@]} -gt 0 ] || exit 1
printf '%s\n' "${lines[0]}"
EOF
	chmod +x "$STUB/gum" "$STUB/fzf"
	export PNIX_GUM_BIN="$STUB/gum"
	export PNIX_FZF_BIN="$STUB/fzf"
	export MOCK_GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	export MOCK_FZF_LOG="$BATS_TEST_TMPDIR/fzf.log"
	export PNIX_UI=gum
	export PNIX_ASSUME_TTY=1
	export PNIX_LANG=en
	unset PNIX_NO_PROMPT
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "flow: helpers run in banner, select, action, confirm, run, result order" {
	export PNIX_UI=auto
	run bash -c '
		source "$1/utils/common.sh"
		pnix_ui_banner "pnix-search" "pdf"
		printf "a\nb\n" | pnix_ui_pick --tool fzf
		pnix_ui_menu -- one two
		pnix_ui_confirm --default no --prompt "Proceed?"
		pnix_ui_spin "Working" -- sh -c "true"
		pnix_ui_ok "Finished"
	' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "$(cut -d' ' -f1 "$MOCK_GUM_LOG" | paste -sd, -)" = "style,confirm,spin,style" ]
	[ "$(wc -l <"$MOCK_FZF_LOG")" -eq 2 ]
}

@test "flow: cancelling select returns failure" {
	export MOCK_FZF_CANCEL=1
	run bash -c 'source "$1/utils/common.sh"; printf "a\n" | pnix_ui_pick --tool fzf' _ "$PNIX_ROOT"
	[ "$status" -eq 1 ]
}

@test "flow: refusing confirm returns failure" {
	export MOCK_GUM_CONFIRM_RC=1
	run pnix_ui_confirm --default no --prompt "Proceed?"
	[ "$status" -eq 1 ]
}

@test "flow: a failing run keeps the status and prints the log" {
	run bash -c 'source "$1/utils/common.sh"; pnix_ui_spin "Working" -- sh -c "echo boom; exit 3"' _ "$PNIX_ROOT"
	[ "$status" -eq 3 ]
	[[ "$output" == *"boom"* ]]
	[[ "$output" == *"Full log"* ]]
}

@test "flow: plain mode prints text and never calls gum" {
	run bash -c 'source "$1/utils/common.sh"; export PNIX_UI=plain; pnix_ui_banner "pnix-search" "sub"; pnix_ui_ok "done"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = "pnix-search: sub" ]
	[ "${lines[1]}" = "[OK] done" ]
	[ ! -s "$MOCK_GUM_LOG" ]
}

@test "flow: missing gum falls back to text" {
	unset PNIX_GUM_BIN
	run bash -c 'source "$1/utils/common.sh"; pnix_ui_banner "pnix-search" "sub"; pnix_ui_err "bad"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = "pnix-search: sub" ]
	[ "${lines[1]}" = "[ERROR] bad" ]
}

@test "flow: action works without gum and fzf" {
	unset PNIX_GUM_BIN PNIX_FZF_BIN
	run --separate-stderr bash -c 'source "$1/utils/common.sh"; printf "1\n" | pnix_ui_menu -- a b' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "$output" = "a" ]
}

@test "flow: --plain search skips the flow" {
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

@test "flow: search shows the banner before the picker" {
	mkdir -p "$PNIX_ROOT/profiles/void/office"
	cat >"$PNIX_ROOT/profiles/void/office/office.conf" <<'EOF'
NAME="office"
VERSION="1.0_1"
DESC="Office profile"
DEPS=""
TAGS="office"
EOF
	export PNIX_UI=auto
	run "$PNIX_ROOT/bin/pnix-search.sh" --yes --no-install office
	[ "$status" -eq 0 ]
	[ "$(head -n 1 "$MOCK_GUM_LOG" | cut -d' ' -f1)" = "style" ]
	! grep -q '^choose' "$MOCK_GUM_LOG"
	[ -s "$MOCK_FZF_LOG" ]
}
