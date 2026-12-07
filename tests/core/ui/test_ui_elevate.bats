#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix_ui_run: elevated commands bypass gum spin so sudo can prompt.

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
	chmod +x "$STUB/gum"
	export PNIX_GUM_BIN="$STUB/gum"
	export MOCK_GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	export MOCK_ELEVATE_LOG="$BATS_TEST_TMPDIR/elevate.log"
	export PNIX_UI=gum
	unset PNIX_NO_PROMPT
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "run: elevate bypasses gum spin" {
	run bash -c '
		source "$1/utils/common.sh"
		elevate() { printf "elevate|%s\n" "$*" >>"$MOCK_ELEVATE_LOG"; }
		pnix_ui_spin "Test" -- elevate true
	' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	grep -q 'elevate|true' "$MOCK_ELEVATE_LOG"
	[ ! -s "$MOCK_GUM_LOG" ]
}

@test "run: normal commands still use the spinner" {
	log="$BATS_TEST_TMPDIR/out.log"
	run bash -c 'source "$1/utils/common.sh"; pnix_ui_spin "Test" --log "$2" -- sh -c "echo hi"' _ "$PNIX_ROOT" "$log"
	[ "$status" -eq 0 ]
	grep -q 'spin' "$MOCK_GUM_LOG"
	grep -q 'hi' "$log"
}

@test "run: elevate failure keeps the exit status" {
	run bash -c 'source "$1/utils/common.sh"; elevate() { return 7; }; pnix_ui_spin "Test" -- elevate true' _ "$PNIX_ROOT"
	[ "$status" -eq 7 ]
	[ ! -s "$MOCK_GUM_LOG" ]
}

@test "run: PNIX_UI=plain runs elevate directly" {
	export PNIX_UI=plain
	run bash -c '
		source "$1/utils/common.sh"
		elevate() { printf "elevate|%s\n" "$*" >>"$MOCK_ELEVATE_LOG"; }
		pnix_ui_spin "Test" -- elevate true
	' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	grep -q 'elevate|true' "$MOCK_ELEVATE_LOG"
	[ ! -s "$MOCK_GUM_LOG" ]
}

@test "run: PNIX_NO_PROMPT=1 runs elevate directly" {
	export PNIX_NO_PROMPT=1
	run bash -c '
		source "$1/utils/common.sh"
		elevate() { printf "elevate|%s\n" "$*" >>"$MOCK_ELEVATE_LOG"; }
		pnix_ui_spin "Test" -- elevate true
	' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	grep -q 'elevate|true' "$MOCK_ELEVATE_LOG"
	[ ! -s "$MOCK_GUM_LOG" ]
}

@test "drivers: xbps never wraps elevate in pnix_ui_spin" {
	run grep -R -E 'pnix_ui_spin.*elevate|elevate.*pnix_ui_spin' "$PNIX_ROOT/drivers/xbps"
	[ "$status" -eq 1 ]
}

@test "drivers: xbps still elevates the package-manager calls" {
	for driver in xbpsix-install.sh xbpsix-src.sh; do
		grep -q 'elevate xbps-' "$PNIX_ROOT/drivers/xbps/$driver"
	done
	for driver in xbpsix-remove.sh xbpsix-gc.sh; do
		grep -q 'drivers/xbps/adapter.sh' "$PNIX_ROOT/drivers/xbps/$driver"
	done
	grep -q 'elevate xbps-remove' "$PNIX_ROOT/drivers/xbps/adapter.sh"
}

@test "ui: pnix_ui_run has the elevate guard" {
	run grep -q 'elevate) plain=1' "$PNIX_ROOT/utils/ui.sh"
	[ "$status" -eq 0 ]
}
