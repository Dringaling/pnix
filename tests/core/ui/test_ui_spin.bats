#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix_ui_spin: thin gum spinner wrapper around pnix_ui_run.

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
	export PNIX_UI=gum
	unset PNIX_NO_PROMPT
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "spin: passes the title to gum spin and runs the command" {
	log="$BATS_TEST_TMPDIR/build.log"
	run bash -c 'source "$1/utils/common.sh"; pnix_ui_spin "Building" --log "$2" -- sh -c "echo built"' _ "$PNIX_ROOT" "$log"
	[ "$status" -eq 0 ]
	grep -q 'spin' "$MOCK_GUM_LOG"
	grep -q -- '--title Building' "$MOCK_GUM_LOG"
	grep -q 'built' "$log"
}

@test "spin: success removes the default log" {
	before="$(find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'pnix-ui-run-*.log' | wc -l)"
	run bash -c 'source "$1/utils/common.sh"; pnix_ui_spin "Done" -- sh -c "true"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	after="$(find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'pnix-ui-run-*.log' | wc -l)"
	[ "$before" -eq "$after" ]
}

@test "spin: failure keeps the status, shows the tail and the log path" {
	log="$BATS_TEST_TMPDIR/fail.log"
	run bash -c 'source "$1/utils/common.sh"; pnix_ui_spin "Build" --log "$2" --tail 2 -- sh -c "echo one; echo two; echo three; exit 4"' _ "$PNIX_ROOT" "$log"
	[ "$status" -eq 4 ]
	[[ "$output" == *"two"* ]]
	[[ "$output" == *"three"* ]]
	[[ "$output" != *"one"* ]]
	[[ "$output" == *"Full log"* ]]
	[ -f "$log" ]
}

@test "spin: --plain runs the command directly" {
	run bash -c 'source "$1/utils/common.sh"; pnix_ui_spin --plain "Done" -- sh -c "echo visible"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" == *"visible"* ]]
	[ ! -s "$MOCK_GUM_LOG" ]
}

@test "spin: missing gum runs the command directly" {
	unset PNIX_GUM_BIN
	run bash -c 'source "$1/utils/common.sh"; pnix_ui_spin "Done" -- sh -c "echo visible"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" == *"visible"* ]]
}

@test "spin: no command fails" {
	run bash -c 'source "$1/utils/common.sh"; pnix_ui_spin "Nothing"' _ "$PNIX_ROOT"
	[ "$status" -eq 1 ]
}

@test "spin: elevated install commands bypass the wrapper" {
	run grep -q 'pnix_ui_spin' "$PNIX_ROOT/drivers/xbps/xbpsix-install.sh"
	[ "$status" -eq 1 ]
	run grep -q 'elevate xbps-install' "$PNIX_ROOT/drivers/xbps/xbpsix-install.sh"
	[ "$status" -eq 0 ]
}
