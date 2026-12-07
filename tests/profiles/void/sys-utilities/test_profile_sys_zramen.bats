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
	export PNIX_ZRAMEN_CONF="$BATS_TEST_TMPDIR/zramen/conf"
	export PNIX_ZRAMEN_NO_PAUSE=1
	export PNIX_UI=plain
	export PNIX_NO_PROMPT=1
	export MOCK_SUDO_LOG="$BATS_TEST_TMPDIR/sudo.log"
	export MOCK_SV_LOG="$BATS_TEST_TMPDIR/sv.log"
	export MOCK_ZRAMCTL_LOG="$BATS_TEST_TMPDIR/zramctl.log"
	export MOCK_DESKTOP_LOG="$BATS_TEST_TMPDIR/desktop.log"
	export MOCK_SV_STATUS=0
	export MOCK_DESKTOP_STATUS=0
	STUB="$BATS_TEST_TMPDIR/bin"
	export STUB
	mkdir -p "$STUB"
	make_stubs
	export PATH="$STUB:$PATH"
	export PNIX_SUDO_BIN="$STUB/sudo"
	export PNIX_SV_BIN="$STUB/sv"
	export PNIX_SYS_DESKTOP_DB_BIN="$STUB/update-desktop-database"

	mkdir -p "$(dirname "$PNIX_ZRAMEN_CONF")"
	cat >"$PNIX_ZRAMEN_CONF" <<'EOF'
#export ZRAM_COMP_ALGORITHM=lz4
#export ZRAM_SIZE=25
#export ZRAM_PRIORITY=32767
EOF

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
	cat >"$STUB/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"${MOCK_SUDO_LOG:?}"
"$@"
EOF
	cat >"$STUB/sv" <<'EOF'
#!/usr/bin/env bash
printf 'sv %s\n' "$*" >>"${MOCK_SV_LOG:?}"
exit "${MOCK_SV_STATUS:-0}"
EOF
	cat >"$STUB/zramctl" <<'EOF'
#!/usr/bin/env bash
printf 'zramctl\n' >>"${MOCK_ZRAMCTL_LOG:?}"
printf 'NAME       ALGORITHM DISKSIZE\n'
printf '/dev/zram0 lz4         2.8G\n'
EOF
	cat >"$STUB/update-desktop-database" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_DESKTOP_LOG:?}"
exit "${MOCK_DESKTOP_STATUS:-0}"
EOF
	chmod +x "$STUB"/*
}

run_zramen_input() {
	printf '%s\n' "$@" | bash "$PNIX_SYS_BIN_DIR/pnix-zramen-config"
}

@test "zramen: installs the chooser and desktop entry" {
	run sys_helper_zramen_install
	[ "$status" -eq 0 ]
	[ -x "$PNIX_SYS_BIN_DIR/pnix-zramen-config" ]
	[ "$(stat -c %a "$PNIX_SYS_BIN_DIR/pnix-zramen-config")" = "755" ]
	[ -f "$PNIX_SYS_APPLICATIONS_DIR/pnix-zramen-config.desktop" ]
	grep -q '^Name=Zramen - RAM Compression$' "$PNIX_SYS_APPLICATIONS_DIR/pnix-zramen-config.desktop"
	grep -q '^Terminal=true$' "$PNIX_SYS_APPLICATIONS_DIR/pnix-zramen-config.desktop"
	grep -q "^Exec=\"$PNIX_SYS_BIN_DIR/pnix-zramen-config\"$" "$PNIX_SYS_APPLICATIONS_DIR/pnix-zramen-config.desktop"
}

@test "zramen: missing asset aborts install" {
	rm -f "$PROFILE_DIR/assets/pnix-zramen-config"
	run sys_helper_zramen_install
	[ "$status" -ne 0 ]
	[ ! -e "$PNIX_SYS_BIN_DIR/pnix-zramen-config" ]
}

@test "zramen: choosing 35 writes the size and restarts the service" {
	sys_helper_zramen_install >/dev/null
	run run_zramen_input 3
	[ "$status" -eq 0 ]
	grep -q '^export ZRAM_SIZE=35$' "$PNIX_ZRAMEN_CONF"
	grep -q '^#export ZRAM_COMP_ALGORITHM=lz4$' "$PNIX_ZRAMEN_CONF"
	grep -q 'sv restart zramen' "$MOCK_SV_LOG"
	grep -q 'zramctl' "$MOCK_ZRAMCTL_LOG"
}

@test "zramen: all five levels map to the expected percentage" {
	sys_helper_zramen_install >/dev/null
	local choice percent
	for choice in 1 2 3 4 5; do
		case "$choice" in
		1) percent=25 ;;
		2) percent=30 ;;
		3) percent=35 ;;
		4) percent=40 ;;
		5) percent=45 ;;
		esac
		run run_zramen_input "$choice"
		[ "$status" -eq 0 ]
		grep -q "^export ZRAM_SIZE=${percent}$" "$PNIX_ZRAMEN_CONF"
	done
}

@test "zramen: choosing 0 exits without changes" {
	sys_helper_zramen_install >/dev/null
	local before
	before="$(cat "$PNIX_ZRAMEN_CONF")"
	run run_zramen_input 0
	[ "$status" -eq 0 ]
	[ "$(cat "$PNIX_ZRAMEN_CONF")" = "$before" ]
	[ ! -s "$MOCK_SV_LOG" ]
}

@test "zramen: empty input exits without changes" {
	sys_helper_zramen_install >/dev/null
	local before
	before="$(cat "$PNIX_ZRAMEN_CONF")"
	run run_zramen_input ""
	[ "$status" -eq 0 ]
	[ "$(cat "$PNIX_ZRAMEN_CONF")" = "$before" ]
}

@test "zramen: invalid input is asked again" {
	sys_helper_zramen_install >/dev/null
	run run_zramen_input 9 3
	[ "$status" -eq 0 ]
	grep -q '^export ZRAM_SIZE=35$' "$PNIX_ZRAMEN_CONF"
	[[ "$output" == *"không hợp lệ"* ]]
}

@test "zramen: a missing setting is appended" {
	sys_helper_zramen_install >/dev/null
	printf '#export ZRAM_PRIORITY=32767\n' >"$PNIX_ZRAMEN_CONF"
	run run_zramen_input 3
	[ "$status" -eq 0 ]
	grep -q '^export ZRAM_SIZE=35$' "$PNIX_ZRAMEN_CONF"
	grep -q '^#export ZRAM_PRIORITY=32767$' "$PNIX_ZRAMEN_CONF"
}

@test "zramen: an active setting is replaced without duplicates" {
	sys_helper_zramen_install >/dev/null
	printf 'export ZRAM_SIZE=30\n' >"$PNIX_ZRAMEN_CONF"
	run run_zramen_input 3
	[ "$status" -eq 0 ]
	[ "$(grep -c 'ZRAM_SIZE=' "$PNIX_ZRAMEN_CONF")" -eq 1 ]
	grep -q '^export ZRAM_SIZE=35$' "$PNIX_ZRAMEN_CONF"
}

@test "zramen: a missing config is reported" {
	sys_helper_zramen_install >/dev/null
	rm -f "$PNIX_ZRAMEN_CONF"
	run run_zramen_input 3
	[ "$status" -eq 1 ]
	[[ "$output" == *"zramen"* ]]
}

@test "zramen: a failing sudo command is reported" {
	sys_helper_zramen_install >/dev/null
	export PNIX_SUDO_BIN="$BATS_TEST_TMPDIR/missing-sudo"
	run run_zramen_input 3
	[ "$status" -eq 1 ]
}

@test "zramen: a failing service restart is reported" {
	sys_helper_zramen_install >/dev/null
	export MOCK_SV_STATUS=1
	run run_zramen_input 3
	[ "$status" -eq 1 ]
	[[ "$output" == *"zramen"* ]]
}

@test "zramen: remove deletes the chooser and desktop entry" {
	sys_helper_zramen_install >/dev/null
	run sys_helper_zramen_remove
	[ "$status" -eq 0 ]
	[ ! -e "$PNIX_SYS_BIN_DIR/pnix-zramen-config" ]
	[ ! -e "$PNIX_SYS_APPLICATIONS_DIR/pnix-zramen-config.desktop" ]
}

@test "zramen: remove leaves files for pnix-remove" {
	sys_helper_zramen_install >/dev/null
	export PNIX_OWNED_CLEANUP=1
	run sys_helper_zramen_remove
	[ "$status" -eq 0 ]
	[ -x "$PNIX_SYS_BIN_DIR/pnix-zramen-config" ]
	[ -f "$PNIX_SYS_APPLICATIONS_DIR/pnix-zramen-config.desktop" ]
}

@test "zramen: sys_install_helpers deploys the chooser" {
	run sys_install_helpers
	[ "$status" -eq 0 ]
	[ -x "$PNIX_SYS_BIN_DIR/pnix-zramen-config" ]
}

@test "zramen: sys_remove_helpers removes the chooser" {
	sys_install_helpers >/dev/null
	run sys_remove_helpers
	[ "$status" -eq 0 ]
	[ ! -e "$PNIX_SYS_BIN_DIR/pnix-zramen-config" ]
}
