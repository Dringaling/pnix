#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# gum choose receives candidates as arguments and keeps stdin on the TTY.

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
case "${MOCK_GUM_MODE:-first}" in
	cancel) exit 130 ;;
	all) printf '%s\n' "${lines[@]}" ;;
	*) printf '%s\n' "${lines[0]}" ;;
esac
EOF
	chmod +x "$STUB/gum"
	export PNIX_GUM_BIN="$STUB/gum"
	export PNIX_UI=gum
	export LINES=40 PNIX_UI_HEIGHT=40%
	export MOCK_GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	unset PNIX_NO_PROMPT
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "gum choose: candidates arrive as arguments after --" {
	run bash -c 'source "$1/utils/common.sh"; source "$1/utils/ui.sh"; _pnix_ui_gum_choose 1 Head "" alpha beta </dev/null' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "$output" = "alpha" ]
	grep -q -- '-- alpha beta' "$MOCK_GUM_LOG"
}

@test "gum choose: multi returns every candidate" {
	export MOCK_GUM_MODE=all
	run bash -c 'source "$1/utils/common.sh"; source "$1/utils/ui.sh"; _pnix_ui_gum_choose 1 "" "" a b c </dev/null' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = "a" ]
	[ "${lines[1]}" = "b" ]
	[ "${lines[2]}" = "c" ]
	grep -q -- '--no-limit' "$MOCK_GUM_LOG"
}

@test "gum choose: header and converted height are forwarded" {
	run bash -c 'source "$1/utils/common.sh"; source "$1/utils/ui.sh"; _pnix_ui_gum_choose 0 "Pick one" "" a </dev/null' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	grep -q -- '--header Pick one' "$MOCK_GUM_LOG"
	grep -q -- '--height 16' "$MOCK_GUM_LOG"
	grep -q -- '--limit 1' "$MOCK_GUM_LOG"
}

@test "gum choose: a candidate starting with a dash is not a flag" {
	run bash -c 'source "$1/utils/common.sh"; source "$1/utils/ui.sh"; _pnix_ui_gum_choose 0 "" "" -n foo </dev/null' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "$output" = "-n" ]
	grep -q -- '-- -n foo' "$MOCK_GUM_LOG"
}

@test "gum choose: cancel returns the cancel status" {
	export MOCK_GUM_MODE=cancel
	run bash -c 'source "$1/utils/common.sh"; source "$1/utils/ui.sh"; _pnix_ui_gum_choose 0 "" "" a </dev/null' _ "$PNIX_ROOT"
	[ "$status" -eq 130 ]
}

@test "gum choose: help and select-if-one are always enabled" {
	run bash -c 'source "$1/utils/common.sh"; source "$1/utils/ui.sh"; _pnix_ui_gum_choose 0 "" "" only </dev/null' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "$output" = "only" ]
	grep -q -- '--show-help' "$MOCK_GUM_LOG"
	grep -q -- '--select-if-one' "$MOCK_GUM_LOG"
}

@test "gum choose: a missing gum binary returns 127" {
	unset PNIX_GUM_BIN
	run -127 bash -c 'source "$1/utils/common.sh"; source "$1/utils/ui.sh"; _pnix_ui_gum_choose 0 "" "" a </dev/null' _ "$PNIX_ROOT"
}

@test "gum choose: the menu wrapper uses fzf and keeps working without stdin" {
	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_FZF_LOG:?}"
mapfile -t lines
[ "${#lines[@]}" -gt 0 ] || exit 1
printf '%s\n' "${lines[0]}"
EOF
	chmod +x "$STUB/fzf"
	export PNIX_FZF_BIN="$STUB/fzf"
	export MOCK_FZF_LOG="$BATS_TEST_TMPDIR/fzf.log"
	export PNIX_UI=fzf
	run bash -c 'source "$1/utils/common.sh"; source "$1/utils/ui.sh"; pnix_ui_menu -- first second </dev/null' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "$output" = "first" ]
	[ -s "$MOCK_FZF_LOG" ]
	[ ! -s "$MOCK_GUM_LOG" ]
}
