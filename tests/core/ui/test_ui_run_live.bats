#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix_ui_run live tail: a real PTY keeps the log, opens the pager on Ctrl+O,
# and returns the command status with the terminal restored.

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
	unset PNIX_NO_PROMPT
	unset PNIX_ASSUME_TTY
	export PNIX_UI=gum
	export PNIX_LOG_DIR="$BATS_TEST_TMPDIR/logs"
	STUB_DIR="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB_DIR"
	cat >"$STUB_DIR/gum" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_GUM_LOG:-/dev/null}"
cmd="${1:-}"
shift || true
case "$cmd" in
	confirm) exit "${MOCK_GUM_CONFIRM_RC:-1}" ;;
	pager)
		cat >"${MOCK_GUM_PAGER_OUT:-/dev/null}"
		exit 0
		;;
	style)
		printf '%s\n' "$*"
		;;
esac
EOF
	chmod +x "$STUB_DIR/gum"
	export PNIX_GUM_BIN="$STUB_DIR/gum"
	export MOCK_GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	export MOCK_GUM_PAGER_OUT="$BATS_TEST_TMPDIR/pager.txt"
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "live: Ctrl+O opens the pager mid-run, log persists, and the exit code survives" {
	command -v script >/dev/null 2>&1 || skip "script is unavailable"
	cat >"$BATS_TEST_TMPDIR/live-run.sh" <<'EOF'
#!/usr/bin/env bash
. "$PNIX_ROOT/utils/common.sh"
pnix_ui_run --title Live --op demo --target x -- sh -c 'echo early; sleep 0.4; echo done; exit 7'
EOF
	chmod +x "$BATS_TEST_TMPDIR/live-run.sh"
	run bash -c '{ printf "\017"; sleep 1; } | script -qec "$1" /dev/null' _ "$BATS_TEST_TMPDIR/live-run.sh"
	[ "$status" -eq 7 ]
	grep -q '^pager ' "$BATS_TEST_TMPDIR/gum.log"
	grep -q 'early' "$BATS_TEST_TMPDIR/pager.txt"
	[ -L "$BATS_TEST_TMPDIR/logs/latest.log" ]
	grep -q 'done' "$BATS_TEST_TMPDIR/logs/latest.log"
}
