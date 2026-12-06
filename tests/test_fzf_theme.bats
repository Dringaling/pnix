#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# fzf theme: the SLS08 color string is shared with the gum palette.

load helper

bats_require_minimum_version 1.5.0

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "fzf theme: sets FZF_DEFAULT_OPTS from the SLS08 palette" {
	run bash -c 'unset FZF_DEFAULT_OPTS; source "$1/utils/common.sh"; printf "%s\n" "$FZF_DEFAULT_OPTS"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" == --color=* ]]
	[[ "$output" == *"fg:#ffecd6"* ]]
	[[ "$output" == *"bg:#0d2b45"* ]]
	[[ "$output" == *"hl:#ffaa5e"* ]]
}

@test "fzf theme: an existing FZF_DEFAULT_OPTS is replaced" {
	run bash -c 'export FZF_DEFAULT_OPTS="--height 40%"; source "$1/utils/common.sh"; printf "%s\n" "$FZF_DEFAULT_OPTS"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" != *"--height"* ]]
	[[ "$output" == --color=* ]]
}

@test "fzf theme: an existing --color is replaced by the pnix palette" {
	run bash -c 'export FZF_DEFAULT_OPTS="--color=fg:#000000,bg:#ffffff"; source "$1/utils/common.sh"; printf "%s\n" "$FZF_DEFAULT_OPTS"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" != *"#000000"* ]]
	[[ "$output" == *"fg:#ffecd6"* ]]
}

@test "fzf theme: PNIX_UI=plain still sources cleanly" {
	run bash -c 'export PNIX_UI=plain; source "$1/utils/common.sh"; printf "%s\n" "$PNIX_UI_FZF_COLOR"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" == *"fg:#ffecd6"* ]]
}

@test "fzf theme: the color string matches the SLS08 palette" {
	run bash -c 'source "$1/utils/common.sh"; printf "%s\n" "$PNIX_UI_FZF_COLOR"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" == *"bg:#0d2b45"* ]]
	[[ "$output" == *"fg+:#0d2b45"* ]]
	[[ "$output" == *"bg+:#ffd4a3"* ]]
	[[ "$output" == *"hl+:#d08159"* ]]
	[[ "$output" == *"header:#d08159"* ]]
	[[ "$output" == *"border:#544e68"* ]]
}

@test "fzf theme: pnix_ui_pick forwards the shared color string" {
	STUB="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB"
	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_FZF_LOG:?}"
mapfile -t lines
[ ${#lines[@]} -gt 0 ] || exit 1
printf '%s\n' "${lines[0]}"
EOF
	chmod +x "$STUB/fzf"
	unset PNIX_NO_PROMPT
	export PNIX_FZF_BIN="$STUB/fzf" PNIX_UI=fzf MOCK_FZF_LOG="$BATS_TEST_TMPDIR/fzf.log"
	run bash -c 'source "$1/utils/common.sh"; printf "a\nb\n" | pnix_ui_pick' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "$output" = "a" ]
	grep -q -- '--color=fg:#ffecd6' "$MOCK_FZF_LOG"
}

@test "fzf theme: a value exported before sourcing is overridden" {
	run bash -c 'export FZF_DEFAULT_OPTS="--color=fg:#123456"; source "$1/utils/common.sh"; printf "%s\n" "$FZF_DEFAULT_OPTS"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" != *"#123456"* ]]
	[[ "$output" == *"fg:#ffecd6"* ]]
}
