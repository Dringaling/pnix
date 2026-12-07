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
	export PNIX_UI=plain
	export PNIX_NO_PROMPT=1
	export MOCK_FASTFETCH_LOG="$BATS_TEST_TMPDIR/fastfetch.log"
	export MOCK_DESKTOP_LOG="$BATS_TEST_TMPDIR/desktop.log"
	export MOCK_FASTFETCH_STATUS=0
	export MOCK_FASTFETCH_OUTPUT="System info"
	export MOCK_DESKTOP_STATUS=0
	STUB="$BATS_TEST_TMPDIR/bin"
	export STUB
	mkdir -p "$STUB"
	make_stubs
	export PATH="$STUB:$PATH"
	export PNIX_SYS_DESKTOP_DB_BIN="$STUB/update-desktop-database"

	export PNIX_PROFILE_DIR="$PROFILE_DIR"
	export PNIX_CONF_FILE="$PROFILE_DIR/sys-utilities.conf"
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/hook.sh
	source "$PNIX_ROOT/utils/hook.sh"
	# shellcheck source=/dev/null
	source "$PROFILE_DIR/sys-utilities-hooks.sh"
}

teardown() {
	pnix_test_assert_clean_repo
}

make_stubs() {
	cat >"$STUB/fastfetch" <<'EOF'
#!/usr/bin/env bash
printf 'fastfetch %s\n' "$*" >>"${MOCK_FASTFETCH_LOG:?}"
printf '%s\n' "${MOCK_FASTFETCH_OUTPUT:-System info}"
exit "${MOCK_FASTFETCH_STATUS:-0}"
EOF
	cat >"$STUB/update-desktop-database" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_DESKTOP_LOG:?}"
exit "${MOCK_DESKTOP_STATUS:-0}"
EOF
	chmod +x "$STUB"/*
}

@test "fastfetch: installs the wrapper and desktop entry" {
	run sys_helper_fastfetch_install
	[ "$status" -eq 0 ]
	[ -x "$PNIX_SYS_BIN_DIR/pnix-sysinfo" ]
	[ "$(stat -c %a "$PNIX_SYS_BIN_DIR/pnix-sysinfo")" = "755" ]
	[ -f "$PNIX_SYS_APPLICATIONS_DIR/pnix-sysinfo.desktop" ]
	grep -q '^Name=Fastfetch - System Info$' "$PNIX_SYS_APPLICATIONS_DIR/pnix-sysinfo.desktop"
	grep -q '^Terminal=true$' "$PNIX_SYS_APPLICATIONS_DIR/pnix-sysinfo.desktop"
	grep -q '^Icon=utilities-system-monitor$' "$PNIX_SYS_APPLICATIONS_DIR/pnix-sysinfo.desktop"
	grep -q "^Exec=\"$PNIX_SYS_BIN_DIR/pnix-sysinfo\"$" "$PNIX_SYS_APPLICATIONS_DIR/pnix-sysinfo.desktop"
}

@test "fastfetch: install refreshes the desktop database" {
	run sys_helper_fastfetch_install
	[ "$status" -eq 0 ]
	grep -q "$PNIX_SYS_APPLICATIONS_DIR" "$MOCK_DESKTOP_LOG"
}

@test "fastfetch: missing desktop tool only warns" {
	export PNIX_SYS_DESKTOP_DB_BIN="pnix-missing-desktop-tool"
	run sys_helper_fastfetch_install
	[ "$status" -eq 0 ]
	[ -x "$PNIX_SYS_BIN_DIR/pnix-sysinfo" ]
	[[ "$output" == *"update-desktop-database"* ]]
}

@test "fastfetch: missing asset aborts install" {
	rm -f "$PROFILE_DIR/assets/pnix-sysinfo"
	run sys_helper_fastfetch_install
	[ "$status" -ne 0 ]
	[ ! -e "$PNIX_SYS_BIN_DIR/pnix-sysinfo" ]
	[ ! -e "$PNIX_SYS_APPLICATIONS_DIR/pnix-sysinfo.desktop" ]
}

@test "fastfetch: wrapper forwards arguments and the exit status" {
	sys_helper_fastfetch_install >/dev/null
	export MOCK_FASTFETCH_STATUS=3
	run bash "$PNIX_SYS_BIN_DIR/pnix-sysinfo" --logo none
	[ "$status" -eq 3 ]
	[[ "$output" == *"System info"* ]]
	grep -q 'fastfetch --logo none' "$MOCK_FASTFETCH_LOG"
}

@test "fastfetch: wrapper reports a missing fastfetch" {
	sys_helper_fastfetch_install >/dev/null
	mkdir -p "$BATS_TEST_TMPDIR/emptybin"
	run env PATH="$BATS_TEST_TMPDIR/emptybin" "$BASH" "$PNIX_SYS_BIN_DIR/pnix-sysinfo"
	[ "$status" -eq 1 ]
	[[ "$output" == *"fastfetch"* ]]
}

@test "fastfetch: wrapper does not pause without a TTY" {
	sys_helper_fastfetch_install >/dev/null
	run bash "$PNIX_SYS_BIN_DIR/pnix-sysinfo"
	[ "$status" -eq 0 ]
	[[ "$output" != *"Press Enter"* ]]
}

@test "fastfetch: PNIX_SYSINFO_NO_PAUSE skips the prompt on a TTY" {
	command -v script >/dev/null 2>&1 || skip "script is not available"
	sys_helper_fastfetch_install >/dev/null
	run env PNIX_SYSINFO_NO_PAUSE=1 script -qec "bash '$PNIX_SYS_BIN_DIR/pnix-sysinfo'" /dev/null
	[ "$status" -eq 0 ]
	[[ "$output" != *"Press Enter"* ]]
}

@test "fastfetch: remove deletes the wrapper and desktop entry" {
	sys_helper_fastfetch_install >/dev/null
	run sys_helper_fastfetch_remove
	[ "$status" -eq 0 ]
	[ ! -e "$PNIX_SYS_BIN_DIR/pnix-sysinfo" ]
	[ ! -e "$PNIX_SYS_APPLICATIONS_DIR/pnix-sysinfo.desktop" ]
}

@test "fastfetch: remove leaves files for pnix-remove" {
	sys_helper_fastfetch_install >/dev/null
	export PNIX_OWNED_CLEANUP=1
	run sys_helper_fastfetch_remove
	[ "$status" -eq 0 ]
	[ -x "$PNIX_SYS_BIN_DIR/pnix-sysinfo" ]
	[ -f "$PNIX_SYS_APPLICATIONS_DIR/pnix-sysinfo.desktop" ]
}

@test "fastfetch: sys_install_helpers deploys the menu" {
	run sys_install_helpers
	[ "$status" -eq 0 ]
	[ -x "$PNIX_SYS_BIN_DIR/pnix-sysinfo" ]
}

@test "fastfetch: sys_remove_helpers removes the menu" {
	sys_install_helpers >/dev/null
	run sys_remove_helpers
	[ "$status" -eq 0 ]
	[ ! -e "$PNIX_SYS_BIN_DIR/pnix-sysinfo" ]
}
