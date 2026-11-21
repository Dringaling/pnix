#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Picker backend selection: gum first, fzf fallback.

load helper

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
[ "$sep" -eq 1 ] || mapfile -t lines
[ ${#lines[@]} -gt 0 ] || exit 1
printf '%s\n' "${lines[0]}"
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
	export PNIX_UI=auto
	export PNIX_ASSUME_TTY=1
	export MOCK_GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	export MOCK_FZF_LOG="$BATS_TEST_TMPDIR/fzf.log"
	unset PNIX_NO_PROMPT
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "picker: --tool gum calls gum" {
	run bash -c 'source "$1/utils/common.sh"; source "$1/utils/ui.sh"; printf "a\nb\n" | pnix_ui_pick --multi --tool gum' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "$output" = "a" ]
	grep -q 'choose' "$MOCK_GUM_LOG"
	[ ! -s "$MOCK_FZF_LOG" ]
}

@test "picker: --tool gum falls back to fzf when gum is unavailable" {
	unset PNIX_GUM_BIN
	run bash -c 'source "$1/utils/common.sh"; source "$1/utils/ui.sh"; printf "a\nb\n" | pnix_ui_pick --multi --tool gum' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "$output" = "a" ]
	[ ! -s "$MOCK_GUM_LOG" ]
	grep -q -- '--multi' "$MOCK_FZF_LOG"
}

@test "picker: --tool fzf calls fzf" {
	run bash -c 'source "$1/utils/common.sh"; source "$1/utils/ui.sh"; printf "a\nb\n" | pnix_ui_pick --multi --tool fzf' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "$output" = "a" ]
	[ ! -s "$MOCK_GUM_LOG" ]
	grep -q -- '--marker' "$MOCK_FZF_LOG"
}
