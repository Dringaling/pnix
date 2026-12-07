#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	PROFILE_SRC="$PROFILES_ROOT/local/cached_profiles/void/sys-utilities"
	PROFILE_DIR="$PNIX_ROOT/local/cached_profiles/void/sys-utilities"
	cp -a "$PROFILE_SRC" "$PROFILE_DIR"

	export HOME="$BATS_TEST_TMPDIR/home"
	mkdir -p "$HOME"
	export PNIX_SYS_BIN_DIR="$HOME/.local/bin"
	export PNIX_SYS_APPLICATIONS_DIR="$HOME/.local/share/applications"
	export PNIX_SYS_SERVICE_LINK_DIR="$BATS_TEST_TMPDIR/service"
	export PNIX_SYS_SERVICE_DIR="$BATS_TEST_TMPDIR/sv"
	export PNIX_SYS_ZONEINFO_DIR="$BATS_TEST_TMPDIR/zoneinfo"
	export PNIX_SYS_LOCALTIME="$BATS_TEST_TMPDIR/localtime"
	export PNIX_UI=plain
	export PNIX_NO_PROMPT=1
	export MOCK_XLOCATE_LOG="$BATS_TEST_TMPDIR/xlocate.log"
	export MOCK_SPIN_LOG="$BATS_TEST_TMPDIR/spin.log"
	export MOCK_XLOCATE_STATUS=0
	STUB="$BATS_TEST_TMPDIR/bin"
	export STUB
	mkdir -p "$STUB"
	make_stubs
	export PATH="$STUB:$PATH"

	export PNIX_PROFILE_DIR="$PROFILE_DIR"
	export PNIX_CONF_FILE="$PROFILE_DIR/sys-utilities.conf"
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/hook.sh
	source "$PNIX_ROOT/utils/hook.sh"
	# shellcheck source=/dev/null
	source "$PROFILE_DIR/sys-utilities-hooks.sh"

	pnix_hook_spin() {
		printf 'spin %s\n' "$*" >>"$MOCK_SPIN_LOG"
		local title="$1"
		shift
		[ "${1:-}" = "--" ] && shift
		"$@"
	}
}

teardown() {
	pnix_test_assert_clean_repo
}

make_stubs() {
	cat >"$STUB/xlocate" <<'EOF'
#!/usr/bin/env bash
printf 'xlocate %s\n' "$*" >>"${MOCK_XLOCATE_LOG:?}"
exit "${MOCK_XLOCATE_STATUS:-0}"
EOF
	chmod +x "$STUB"/*
}

@test "xlocate: --assume-yes runs the update with a spinner" {
	export PNIX_ASSUME_YES=1
	run sys_update_xlocate
	[ "$status" -eq 0 ]
	grep -q 'xlocate -S' "$MOCK_XLOCATE_LOG"
	grep -q 'spin' "$MOCK_SPIN_LOG"
	[[ "$output" == *"Updated the xlocate index"* ]]
}

@test "xlocate: --assume-no skips and prints the command" {
	export PNIX_ASSUME_NO=1
	run sys_update_xlocate
	[ "$status" -eq 0 ]
	[ ! -s "$MOCK_XLOCATE_LOG" ]
	[[ "$output" == *"xlocate -S"* ]]
}

@test "xlocate: a non-interactive run skips and prints the command" {
	export PNIX_NO_PROMPT=1
	run sys_update_xlocate
	[ "$status" -eq 0 ]
	[ ! -s "$MOCK_XLOCATE_LOG" ]
	[[ "$output" == *"xlocate -S"* ]]
}

@test "xlocate: interactive no skips the update" {
	unset PNIX_NO_PROMPT
	export PNIX_ASSUME_TTY=1
	printf 'n\n' | sys_update_xlocate
	[ ! -s "$MOCK_XLOCATE_LOG" ]
}

@test "xlocate: interactive yes runs the update" {
	unset PNIX_NO_PROMPT
	export PNIX_ASSUME_TTY=1
	printf 'y\n' | sys_update_xlocate
	grep -q 'xlocate -S' "$MOCK_XLOCATE_LOG"
}

@test "xlocate: the skipped message follows the hook language" {
	export PNIX_ASSUME_NO=1
	export PNIX_HOOK_LANG=vi
	run sys_update_xlocate
	[ "$status" -eq 0 ]
	[[ "$output" == *"Đã bỏ qua"* ]]

	export PNIX_HOOK_LANG=en
	run sys_update_xlocate
	[ "$status" -eq 0 ]
	[[ "$output" == *"Skipped"* ]]
}

@test "xlocate: a missing xlocate only warns" {
	export PNIX_XLOCATE_BIN="pnix-missing-xlocate"
	run sys_update_xlocate
	[ "$status" -eq 0 ]
	[[ "$output" == *"xlocate"* ]]
}

@test "xlocate: a failed update only warns" {
	export PNIX_ASSUME_YES=1
	export MOCK_XLOCATE_STATUS=1
	run sys_update_xlocate
	[ "$status" -eq 0 ]
	[[ "$output" == *"failed"* ]]
}

@test "xlocate: sys_apply_setup calls the update helper" {
	local called="$BATS_TEST_TMPDIR/apply-called"
	sys_enable_services() { :; }
	sys_set_timezone() { :; }
	sys_sync_clock() { :; }
	sys_install_helpers() { :; }
	sys_update_xlocate() { printf 'called\n' >"$called"; }
	run sys_apply_setup
	[ "$status" -eq 0 ]
	[ -f "$called" ]
}

@test "xlocate: post_remove leaves the xlocate cache alone" {
	mkdir -p "$HOME/.cache/xlocate.git"
	printf 'cache\n' >"$HOME/.cache/xlocate.git/HEAD"
	run post_remove
	[ "$status" -eq 0 ]
	[ -f "$HOME/.cache/xlocate.git/HEAD" ]
}
