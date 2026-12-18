#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# fzf-based pnix_ui_menu (--with-desc) and clean Esc (rc=130) handling.

load helper

bats_require_minimum_version 1.5.0

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../../../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../../../utils/ui.sh
	source "$PNIX_ROOT/utils/ui.sh"

	STUB="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB"

	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "---CALL---" >>"${MOCK_FZF_LOG:?}"
for arg in "$@"; do
	printf '%s\n' "$arg" >>"${MOCK_FZF_LOG:?}"
done
case "${MOCK_FZF_MODE:-first}" in
	esc) exit 130 ;;
	nomatch) exit 1 ;;
	last) tail -n 1 ;;
	*) head -n 1 ;;
esac
EOF
	chmod +x "$STUB/fzf"

	cat >"$STUB/gum" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_GUM_LOG:?}"
sub="${1:-}"
case "$sub" in
	confirm) exit "${MOCK_GUM_CONFIRM_RC:-0}" ;;
	input)
		if [ "${MOCK_GUM_INPUT_RC:-0}" -ne 0 ]; then
			exit "$MOCK_GUM_INPUT_RC"
		fi
		printf '%s\n' "${MOCK_GUM_INPUT_VAL:-typed}"
		;;
	*) exit 0 ;;
esac
EOF
	chmod +x "$STUB/gum"

	export PNIX_FZF_BIN="$STUB/fzf"
	export PNIX_GUM_BIN="$STUB/gum"
	export MOCK_FZF_LOG="$BATS_TEST_TMPDIR/fzf.log"
	export MOCK_GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	export PNIX_UI=auto
	export PNIX_ASSUME_TTY=1
	unset PNIX_NO_PROMPT
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "ui menu: fzf Esc (rc=130) returns 1 immediately without plain fallback or retry" {
	export MOCK_FZF_MODE=esc
	run --separate-stderr bash -c '
		source "$1/utils/common.sh"
		printf "1\n" | pnix_ui_menu -- "Alpha" "Beta"
	' _ "$PNIX_ROOT"
	[ "$status" -eq 1 ]
	[ -z "$output" ]
	[ "$(grep -c '^---CALL---$' "$MOCK_FZF_LOG")" -eq 1 ]
	[ ! -s "$MOCK_GUM_LOG" ]
	[[ "$stderr" != *"1) Alpha"* ]]
}

@test "ui confirm: gum Esc (rc=130) returns 130 without falling back to stdin" {
	export MOCK_GUM_CONFIRM_RC=130
	run --separate-stderr bash -c '
		source "$1/utils/common.sh"
		printf "y\n" | pnix_ui_confirm --default yes --prompt "Continue?"
	' _ "$PNIX_ROOT"
	[ "$status" -eq 130 ]
	[ -s "$MOCK_GUM_LOG" ]
	[[ "$stderr" != *"[?]"* ]]
}

@test "ui confirm: gum No (rc=1) is distinct from Esc (rc=130)" {
	export MOCK_GUM_CONFIRM_RC=1
	run --separate-stderr bash -c '
		source "$1/utils/common.sh"
		printf "y\n" | pnix_ui_confirm --default yes --prompt "Continue?"
	' _ "$PNIX_ROOT"
	[ "$status" -eq 1 ]
	[[ "$stderr" != *"[?]"* ]]
}

@test "ui ask: gum Esc (rc=130) returns 130 without falling back to stdin" {
	export MOCK_GUM_INPUT_RC=130
	run --separate-stderr bash -c '
		source "$1/utils/common.sh"
		printf "fallback\n" | pnix_ui_ask --prompt "Name" --default "def"
	' _ "$PNIX_ROOT"
	[ "$status" -eq 130 ]
	[ -z "$output" ]
	[ -s "$MOCK_GUM_LOG" ]
	[[ "$stderr" != *"[?]"* ]]
}

@test "ui menu: without --with-desc uses fzf and omits --preview" {
	run --separate-stderr pnix_ui_menu --header "Actions" -- "Install" "Cancel"
	[ "$status" -eq 0 ]
	[ "$output" = "Install" ]
	[ ! -s "$MOCK_GUM_LOG" ]
	grep -qx -- '--layout=reverse' "$MOCK_FZF_LOG"
	grep -qx -- '~40%' "$MOCK_FZF_LOG"
	! grep -q -- '--preview' "$MOCK_FZF_LOG"
}

@test "ui menu: --with-desc configures fzf preview safely and returns only column 1" {
	local item1 item2
	item1=$'Tạo profile\tTạo profile mới với 100% gói từ draft (hỗ trợ %s tiếng Việt)'
	item2="Cancel"
	run --separate-stderr pnix_ui_menu --with-desc -- "$item1" "$item2"
	[ "$status" -eq 0 ]
	[ "$output" = "Tạo profile" ]
	[ ! -s "$MOCK_GUM_LOG" ]
	grep -Fqx -- $'--delimiter=\t' "$MOCK_FZF_LOG"
	grep -Fqx -- '--with-nth=1' "$MOCK_FZF_LOG"
	grep -Fqx -- '--nth=1' "$MOCK_FZF_LOG"
	grep -Fqx -- '--preview=printf "%s\n" {2}' "$MOCK_FZF_LOG"
	! grep -Fq -- '"{2}"' "$MOCK_FZF_LOG"
	grep -Fqx -- '--preview-window=right:50%:wrap,<80(down:4:wrap)' "$MOCK_FZF_LOG"
	grep -Fqx -- '~40%' "$MOCK_FZF_LOG"
	grep -Fqx -- '--layout=reverse' "$MOCK_FZF_LOG"
}

@test "ui menu: --with-desc handles items without tab cleanly" {
	export MOCK_FZF_MODE=last
	local item1
	item1=$'Install\tInstall selected profiles'
	run --separate-stderr pnix_ui_menu --with-desc -- "$item1" "Cancel"
	[ "$status" -eq 0 ]
	[ "$output" = "Cancel" ]
}

@test "ui menu: --with-desc in --plain mode formats descriptions and returns only column 1" {
	run --separate-stderr bash -c '
		source "$1/utils/common.sh"
		printf "1\n" | pnix_ui_menu --plain --with-desc -- \
			"$(printf "%s\t%s" "Remove" "Remove metapackage only")" \
			"Cancel"
	' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "$output" = "Remove" ]
	[[ "$stderr" == *"1) Remove"*"Remove metapackage only"* ]]
	[[ "$stderr" == *"2) Cancel"* ]]
	[[ "$stderr" != *"2) Cancel —"* ]]
}
