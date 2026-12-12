#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0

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
	export PNIX_UI=plain
	export PNIX_LOG_DIR="$BATS_TEST_TMPDIR/logs"
	STUB_DIR="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB_DIR"
	make_gum_stub
}

teardown() {
	pnix_test_assert_clean_repo
}

make_gum_stub() {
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
	spin)
		while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do
			shift
		done
		[ "$#" -gt 0 ] && shift
		"$@"
		;;
	style)
		printf '%s\n' "$*"
		;;
esac
EOF
	chmod +x "$STUB_DIR/gum"
}

@test "log: pnix_log_dir uses PNIX_LOG_DIR and falls back to /tmp/pnix-uid/logs when unwritable" {
	run bash -c '
		source "$1/utils/common.sh"
		PNIX_LOG_DIR="$2/custom-logs"
		dir="$(pnix_log_dir)"
		[ -d "$dir" ]
		printf "%s\n" "$dir"
	' _ "$PNIX_ROOT" "$BATS_TEST_TMPDIR"
	[ "$status" -eq 0 ]
	[ "$output" = "$BATS_TEST_TMPDIR/custom-logs" ]

	run bash -c '
		source "$1/utils/common.sh"
		PNIX_LOG_DIR="/proc/pnix-cannot-create/logs"
		dir="$(pnix_log_dir)"
		printf "%s\n" "$dir"
	' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "$output" = "/tmp/pnix-$(id -u)/logs" ]
	rm -rf "/tmp/pnix-$(id -u)/logs"
}

@test "log: pnix_log_init sanitizes names, creates log file, and updates latest.log symlink" {
	run bash -c '
		source "$1/utils/common.sh"
		export PNIX_LOG_DIR="$2/logs"
		log="$(pnix_log_init "xbps-src" "foo/bar@1:2")"
		[ -f "$log" ]
		[ -L "$PNIX_LOG_DIR/latest.log" ]
		[ "$(readlink -f "$PNIX_LOG_DIR/latest.log")" = "$(readlink -f "$log")" ]
		basename "$log"
	' _ "$PNIX_ROOT" "$BATS_TEST_TMPDIR"
	[ "$status" -eq 0 ]
	[[ "$output" =~ ^[0-9]{8}-[0-9]{6}-xbps-src-foo_bar_1_2\.log$ ]]
}

@test "log: pnix_log_prune keeps PNIX_LOG_KEEP newest regular files and ignores latest.log" {
	local logdir="$BATS_TEST_TMPDIR/prune-logs"
	mkdir -p "$logdir"
	touch -d '2026-01-01 00:00:01' "$logdir/20260101-000001-a.log"
	touch -d '2026-01-01 00:00:02' "$logdir/20260101-000002-b.log"
	touch -d '2026-01-01 00:00:03' "$logdir/20260101-000003-c.log"
	touch -d '2026-01-01 00:00:04' "$logdir/20260101-000004-d.log"
	touch -d '2026-01-01 00:00:05' "$logdir/20260101-000005-e.log"
	ln -sfn "$logdir/20260101-000005-e.log" "$logdir/latest.log"

	run bash -c '
		source "$1/utils/common.sh"
		export PNIX_LOG_KEEP=3
		pnix_log_prune "$2"
	' _ "$PNIX_ROOT" "$logdir"
	[ "$status" -eq 0 ]
	[ ! -e "$logdir/20260101-000001-a.log" ]
	[ ! -e "$logdir/20260101-000002-b.log" ]
	[ -f "$logdir/20260101-000003-c.log" ]
	[ -f "$logdir/20260101-000004-d.log" ]
	[ -f "$logdir/20260101-000005-e.log" ]
	[ -L "$logdir/latest.log" ]
}

@test "log: pnix_log_sanitize normalizes carriage returns, strips non-SGR control sequences, and resets SGR" {
	run bash -c '
		source "$1/utils/common.sh"
		printf "progress 10%%\rprogress 50%%\rprogress 100%%\n\033[2K\033[1A\033]0;win\007\033[31mred text\n" | pnix_log_sanitize --keep-sgr
	' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = "progress 100%" ]
	[[ "${lines[1]}" == *"red text"* ]]
	[[ "$output" == *$'\033[0m'* ]]
}

@test "ui-pager: pnix_ui_pager sanitizes input and uses gum pager when interactive, falling back to cat in plain" {
	local sample="$BATS_TEST_TMPDIR/sample.log"
	printf 'step 1\rstep 2\nline two\n' >"$sample"

	run bash -c '
		source "$1/utils/common.sh"
		export PNIX_UI=gum PNIX_ASSUME_TTY=1 PNIX_GUM_BIN="$2/gum"
		export MOCK_GUM_LOG="$3/gum.log" MOCK_GUM_PAGER_OUT="$3/pager.txt"
		pnix_ui_pager "$4"
	' _ "$PNIX_ROOT" "$STUB_DIR" "$BATS_TEST_TMPDIR" "$sample"
	[ "$status" -eq 0 ]
	grep -q '^pager ' "$BATS_TEST_TMPDIR/gum.log"
	grep -q 'step 2' "$BATS_TEST_TMPDIR/pager.txt"

	run bash -c '
		source "$1/utils/common.sh"
		export PNIX_UI=plain
		pnix_ui_pager "$2"
	' _ "$PNIX_ROOT" "$sample"
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = "step 2" ]
}

@test "ui-run: persists log on success, prints log path, sets NO_COLOR=1, and updates latest.log" {
	run bash -c '
		source "$1/utils/common.sh"
		export PNIX_UI=gum PNIX_GUM_BIN="$2/gum" PNIX_LOG_DIR="$3/logs"
		pnix_ui_run --op xbps-src --target demo --title "Building demo" -- sh -c "printf \"no_color=%s\n\" \"\${NO_COLOR:-}\"; echo done"
	' _ "$PNIX_ROOT" "$STUB_DIR" "$BATS_TEST_TMPDIR"
	[ "$status" -eq 0 ]
	[[ "$output" == *"$BATS_TEST_TMPDIR/logs/"* ]]
	[ -L "$BATS_TEST_TMPDIR/logs/latest.log" ]
	local log
	log="$(readlink -f "$BATS_TEST_TMPDIR/logs/latest.log")"
	[ -f "$log" ]
	grep -q "no_color=1" "$log"
	grep -q "done" "$log"
}

@test "ui-run: failure preserves exit code, prints sanitized tail and log path, skips pager in non-TTY" {
	run bash -c '
		source "$1/utils/common.sh"
		export PNIX_UI=gum PNIX_GUM_BIN="$2/gum" PNIX_LOG_DIR="$3/logs"
		export MOCK_GUM_LOG="$3/gum.log"
		pnix_ui_run --op xbps-src --target broken --tail 5 -- sh -c "printf \"step 1\rstep 2\n\"; echo fatal error; exit 42"
	' _ "$PNIX_ROOT" "$STUB_DIR" "$BATS_TEST_TMPDIR"
	[ "$status" -eq 42 ]
	[[ "$output" == *"step 2"* ]]
	[[ "$output" == *"fatal error"* ]]
	[[ "$output" == *"$BATS_TEST_TMPDIR/logs/"* ]]
	run ! grep -q '^pager' "$BATS_TEST_TMPDIR/gum.log"
}

@test "ui-run: failure on TTY prompts and opens gum pager with sanitized log, preserving exit code" {
	run bash -c '
		source "$1/utils/common.sh"
		export PNIX_UI=gum PNIX_ASSUME_TTY=1 PNIX_GUM_BIN="$2/gum" PNIX_LOG_DIR="$3/logs"
		export MOCK_GUM_LOG="$3/gum.log" MOCK_GUM_CONFIRM_RC=0 MOCK_GUM_PAGER_OUT="$3/pager.txt"
		pnix_ui_run --op xbps-src --target broken -- sh -c "printf \"old\rnew\n\"; echo boom; exit 17"
	' _ "$PNIX_ROOT" "$STUB_DIR" "$BATS_TEST_TMPDIR"
	[ "$status" -eq 17 ]
	grep -q '^confirm ' "$BATS_TEST_TMPDIR/gum.log"
	grep -q '^pager ' "$BATS_TEST_TMPDIR/gum.log"
	grep -q 'new' "$BATS_TEST_TMPDIR/pager.txt"
	grep -q 'boom' "$BATS_TEST_TMPDIR/pager.txt"
}

@test "ui-run: PNIX_UI=plain and --plain bypass spinner and stream directly" {
	run bash -c '
		source "$1/utils/common.sh"
		export PNIX_UI=gum PNIX_GUM_BIN="$2/gum" MOCK_GUM_LOG="$3/gum.log"
		pnix_ui_run --plain --title "Plain build" -- sh -c "echo streamed-directly"
	' _ "$PNIX_ROOT" "$STUB_DIR" "$BATS_TEST_TMPDIR"
	[ "$status" -eq 0 ]
	[[ "$output" == *"streamed-directly"* ]]
	if [ -f "$BATS_TEST_TMPDIR/gum.log" ]; then
		run ! grep -q '^spin ' "$BATS_TEST_TMPDIR/gum.log"
	fi
}

@test "ui-run: elevate runs in plain mode via pnix_ui_run_plain with title/status and never uses gum spin" {
	run bash -c '
		source "$1/utils/common.sh"
		export PNIX_UI=gum PNIX_GUM_BIN="$2/gum" MOCK_GUM_LOG="$3/gum.log"
		elevate() { echo "elevated:$*"; return 9; }
		pnix_ui_run --title "Install pkg" -- elevate xbps-install -y foo
	' _ "$PNIX_ROOT" "$STUB_DIR" "$BATS_TEST_TMPDIR"
	[ "$status" -eq 9 ]
	[[ "$output" == *"Install pkg"* ]]
	[[ "$output" == *"elevated:xbps-install -y foo"* ]]
	if [ -f "$BATS_TEST_TMPDIR/gum.log" ]; then
		run ! grep -q '^spin ' "$BATS_TEST_TMPDIR/gum.log"
	fi
}

@test "ui-run: pnix_ui_run_plain prints separator header, runs directly, and prints status" {
	run bash -c '
		source "$1/utils/common.sh"
		export PNIX_UI=plain
		pnix_ui_run_plain --title "Updating system" -- sh -c "echo direct-tty-output; exit 5"
	' _ "$PNIX_ROOT"
	[ "$status" -eq 5 ]
	[[ "$output" == *"Updating system"* ]]
	[[ "$output" == *"direct-tty-output"* ]]
}

@test "xbpsix-src: build invokes pnix_ui_run for xbps-src" {
	grep -q 'pnix_ui_run' "$PNIX_ROOT/drivers/xbps/xbpsix-src.sh"
}
