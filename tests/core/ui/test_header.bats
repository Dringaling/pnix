#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Brand header shown once at the start of a pnix command.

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
	STUB="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB"
	cat >"$STUB/gum" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_GUM_LOG:?}"
[ "${MOCK_GUM_FAIL:-0}" = "1" ] && exit 1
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
	*) exit 1 ;;
esac
EOF
	chmod +x "$STUB/gum"
	export PNIX_GUM_BIN="$STUB/gum"
	export MOCK_GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	export PNIX_UI=gum
	export PNIX_HEADER=always
	unset PNIX_ASSUME_TTY
	unset PNIX_NO_PROMPT
	unset PNIX_HEADER_SHOWN
	unset MOCK_GUM_FAIL
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "header: gum style renders the three brand lines" {
	run bash -c 'source "$1/utils/common.sh"; pnix_header_show' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" == *"PNIX — A Poor Man's Nix"* ]]
	[[ "$output" == *"Your distro, weaponized with ready-to-use installers."* ]]
	[[ "$output" == *"Plain text. Transparent. Never a black box."* ]]
	grep -q '^style' "$MOCK_GUM_LOG"
}

@test "header: uses the SLS08 foreground and border colors" {
	run bash -c 'source "$1/utils/common.sh"; pnix_header_show' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	grep -q -- '--foreground #ffecd6' "$MOCK_GUM_LOG"
	grep -q -- '--border-foreground #d08159' "$MOCK_GUM_LOG"
	grep -q -- '--border rounded' "$MOCK_GUM_LOG"
	grep -q -- '--margin 1 1' "$MOCK_GUM_LOG"
}

@test "header: plain fallback prints three lines without gum" {
	unset PNIX_GUM_BIN
	run bash -c 'source "$1/utils/common.sh"; pnix_header_show' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "$(printf '%s\n' "$output" | wc -l | tr -d ' ')" -eq 3 ]
	[ ! -s "$MOCK_GUM_LOG" ]
}

@test "header: PNIX_UI=plain skips gum" {
	export PNIX_UI=plain
	run bash -c 'source "$1/utils/common.sh"; pnix_header_show' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" == *"PNIX — A Poor Man's Nix"* ]]
	[ ! -s "$MOCK_GUM_LOG" ]
}

@test "header: a failing gum falls back to text" {
	export MOCK_GUM_FAIL=1
	run bash -c 'source "$1/utils/common.sh"; pnix_header_show' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" == *"PNIX — A Poor Man's Nix"* ]]
}

@test "header: non-TTY stays silent in auto mode" {
	export PNIX_HEADER=auto
	run bash -c 'source "$1/utils/common.sh"; pnix_header_show' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ -z "$output" ]
	[ ! -s "$MOCK_GUM_LOG" ]
}

@test "header: PNIX_HEADER=off disables it" {
	export PNIX_HEADER=off
	run bash -c 'source "$1/utils/common.sh"; pnix_header_show' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ -z "$output" ]
}

@test "header: PNIX_HEADER=always prints without a TTY" {
	unset PNIX_ASSUME_TTY
	export PNIX_HEADER=always
	run bash -c 'source "$1/utils/common.sh"; pnix_header_show' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" == *"PNIX — A Poor Man's Nix"* ]]
}

@test "header: PNIX_NO_PROMPT wins over always" {
	unset PNIX_ASSUME_TTY
	export PNIX_HEADER=always
	export PNIX_NO_PROMPT=1
	run bash -c 'source "$1/utils/common.sh"; pnix_header_show' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ -z "$output" ]
}

@test "header: PNIX_HEADER_SHOWN suppresses a second render" {
	export PNIX_HEADER_SHOWN=1
	run bash -c 'source "$1/utils/common.sh"; pnix_header_show' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ -z "$output" ]
}

@test "header: two calls in one process render once" {
	run bash -c 'source "$1/utils/common.sh"; pnix_header_show; pnix_header_show' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "$(printf '%s\n' "$output" | grep -c "PNIX — A Poor Man's Nix")" -eq 1 ]
}

@test "header: local config can disable it" {
	unset PNIX_HEADER
	printf 'PNIX_HEADER=off\n' >"$PNIX_ROOT/.pnix.local.config"
	run bash -c 'source "$1/utils/common.sh"; pnix_header_show' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ -z "$output" ]
}

@test "header: environment wins over local config" {
	unset PNIX_ASSUME_TTY
	printf 'PNIX_HEADER=off\n' >"$PNIX_ROOT/.pnix.local.config"
	export PNIX_HEADER=always
	run bash -c 'source "$1/utils/common.sh"; pnix_header_show' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" == *"PNIX — A Poor Man's Nix"* ]]
}

@test "header: machine-readable flags skip it" {
	export PNIX_HEADER=always
	unset PNIX_ASSUME_TTY
	for flag in --names --plain --tsv --select-tsv --quiet -q; do
		run bash -c 'source "$1/utils/common.sh"; pnix_header_show "$2"' _ "$PNIX_ROOT" "$flag"
		[ "$status" -eq 0 ]
		[ -z "$output" ]
	done
	run bash -c 'source "$1/utils/common.sh"; pnix_header_show --preview-pick x' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ -z "$output" ]
}

@test "header: backend flags after -- do not skip it" {
	export PNIX_HEADER=always
	unset PNIX_ASSUME_TTY
	run bash -c 'source "$1/utils/common.sh"; pnix_header_show -- --names' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" == *"PNIX — A Poor Man's Nix"* ]]
}

@test "header: frontend prints it once before help" {
	run env -u PNIX_NO_PROMPT "$PNIX_ROOT/bin/pnix-list.sh" --help
	[ "$status" -eq 0 ]
	[[ "$output" == *"PNIX — A Poor Man's Nix"* ]]
	[ "$(grep -c '^style' "$MOCK_GUM_LOG")" -eq 1 ]
}

@test "header: PNIX_HEADER_SHOWN suppresses it in a frontend" {
	export PNIX_HEADER_SHOWN=1
	run env -u PNIX_NO_PROMPT "$PNIX_ROOT/bin/pnix-list.sh" --help
	[ "$status" -eq 0 ]
	[[ "$output" != *"PNIX — A Poor Man's Nix"* ]]
}

@test "header: --names frontend output stays clean" {
	unset PNIX_ASSUME_TTY
	export PNIX_HEADER=always
	run env -u PNIX_NO_PROMPT "$PNIX_ROOT/bin/pnix-list.sh" --names
	[ "$status" -eq 0 ]
	[[ "$output" != *"PNIX — A Poor Man's Nix"* ]]
}

@test "header: all entry points call pnix_header_show" {
	for script in "$REAL_ROOT"/bin/pnix-*.sh; do
		case "$(basename "$script")" in
		pnix-add-profile.sh) continue ;; # execs pnix-update-profile.sh directly
		esac
		grep -q 'pnix_header_show "\$@"' "$script" || {
			echo "missing header call: $script"
			return 1
		}
	done
	grep -q 'pnix_header_show "\$@"' "$REAL_ROOT/install.sh"
	grep -q 'pnix_header_show "\$@"' "$REAL_ROOT/uninstall.sh"
}

@test "header: catalogues contain the three keys in English" {
	[ "$(PNIX_LANG=en pnix_msg msg.header_title)" = "PNIX — A Poor Man's Nix" ]
	[ "$(PNIX_LANG=en pnix_msg msg.header_tagline)" = "Your distro, weaponized with ready-to-use installers." ]
	[ "$(PNIX_LANG=en pnix_msg msg.header_plain)" = "Plain text. Transparent. Never a black box." ]
	[ "$(PNIX_LANG=vi pnix_msg msg.header_title)" = "PNIX — A Poor Man's Nix" ]
}
