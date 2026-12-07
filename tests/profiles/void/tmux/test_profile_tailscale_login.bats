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
	export HOME="$BATS_TEST_TMPDIR/home"
	mkdir -p "$HOME"
	export PNIX_UI=plain
	export PNIX_NO_PROMPT=1
	export PNIX_TAILSCALE_LOGIN_NO_PAUSE=1
	export TAILSCALE_LOGIN_BIN="$HOME/.local/bin/pnix-tailscale-login"
	export TAILSCALE_LOGIN_DESKTOP="$HOME/.local/share/applications/pnix-tailscale-login.desktop"
	export TAILSCALE_LOGIN_AUTOSTART="$HOME/.config/autostart/pnix-tailscale-login.desktop"
	export TAILSCALE_KEY_WARN_DAYS=7
	export MOCK_TAILSCALE_STATE="$BATS_TEST_TMPDIR/tailscale-state"
	export MOCK_TAILSCALE_LOG="$BATS_TEST_TMPDIR/tailscale.log"
	export MOCK_SUDO_LOG="$BATS_TEST_TMPDIR/sudo.log"
	export MOCK_NOTIFY_LOG="$BATS_TEST_TMPDIR/notify.log"
	export MOCK_LOGGER_LOG="$BATS_TEST_TMPDIR/logger.log"
	mkdir -p "$MOCK_TAILSCALE_STATE"
	STUB="$BATS_TEST_TMPDIR/bin"
	export STUB
	mkdir -p "$STUB"
	make_stubs
	export PATH="$STUB:$PATH"

	cp -a "$PROFILES_ROOT/cached_profiles/void/tmux" \
		"$PNIX_ROOT/cached_profiles/void/tmux"
	export PNIX_PROFILE_DIR="$PNIX_ROOT/cached_profiles/void/tmux"
	export PNIX_CONF_FILE="$PNIX_PROFILE_DIR/tmux.conf"
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/hook.sh
	source "$PNIX_ROOT/utils/hook.sh"
	# shellcheck source=/dev/null
	source "$PNIX_PROFILE_DIR/tmux-hooks.sh"
}

teardown() {
	pnix_test_assert_clean_repo
}

make_stubs() {
	cat >"$STUB/tailscale" <<'EOF'
#!/usr/bin/env bash
printf 'tailscale %s\n' "$*" >>"${MOCK_TAILSCALE_LOG:?}"
state="${MOCK_TAILSCALE_STATE:?}"
case "$1" in
  status)
    [ "${MOCK_STATUS_FAIL:-0}" = "1" ] && exit 1
    backend="$(cat "$state/backend" 2>/dev/null || echo NeedsLogin)"
    expiry="$(cat "$state/expiry" 2>/dev/null || true)"
    printf '{"BackendState":"%s","Self":{"KeyExpiry":"%s"}}\n' "$backend" "$expiry"
    ;;
  debug)
    printf '{"RunSSH": %s}\n' "${MOCK_RUN_SSH:-true}"
    ;;
  up)
    printf 'Running\n' >"$state/backend"
    printf '%s\n' "${MOCK_AFTER_UP_EXPIRY:-}" >"$state/expiry"
    ;;
esac
EOF
	cat >"$STUB/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"${MOCK_SUDO_LOG:?}"
"$@"
EOF
	cat >"$STUB/notify-send" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_NOTIFY_LOG:?}"
EOF
	cat >"$STUB/logger" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_LOGGER_LOG:?}"
EOF
	chmod +x "$STUB"/*
}

set_state() {
	printf '%s\n' "$1" >"$MOCK_TAILSCALE_STATE/backend"
	printf '%s\n' "$2" >"$MOCK_TAILSCALE_STATE/expiry"
}

expiry_in_days() {
	date -u -d "+$1 days" +%Y-%m-%dT%H:%M:%SZ
}

run_login() {
	bash "$PNIX_PROFILE_DIR/assets/pnix-tailscale-login" "$@"
}

@test "tailscale login: installs script and desktop entries" {
	run tailscale_login_install
	[ "$status" -eq 0 ]
	[ -x "$TAILSCALE_LOGIN_BIN" ]
	[ "$(stat -c %a "$TAILSCALE_LOGIN_BIN")" = "755" ]
	grep -q '^Terminal=true$' "$TAILSCALE_LOGIN_DESKTOP"
	grep -q -- '--interactive' "$TAILSCALE_LOGIN_DESKTOP"
	grep -q '^Terminal=false$' "$TAILSCALE_LOGIN_AUTOSTART"
	grep -q '^NoDisplay=true$' "$TAILSCALE_LOGIN_AUTOSTART"
	grep -q -- '--autostart' "$TAILSCALE_LOGIN_AUTOSTART"
}

@test "tailscale login: install honours configured paths" {
	export TAILSCALE_LOGIN_BIN="$BATS_TEST_TMPDIR/custom/bin/login"
	export TAILSCALE_LOGIN_DESKTOP="$BATS_TEST_TMPDIR/custom/applications/login.desktop"
	export TAILSCALE_LOGIN_AUTOSTART="$BATS_TEST_TMPDIR/custom/autostart/login.desktop"
	run tailscale_login_install
	[ "$status" -eq 0 ]
	[ -x "$TAILSCALE_LOGIN_BIN" ]
	[ -f "$TAILSCALE_LOGIN_DESKTOP" ]
	[ -f "$TAILSCALE_LOGIN_AUTOSTART" ]
}

@test "tailscale login: remove deletes helper files" {
	tailscale_login_install >/dev/null
	run tailscale_login_remove
	[ "$status" -eq 0 ]
	[ ! -e "$TAILSCALE_LOGIN_BIN" ]
	[ ! -e "$TAILSCALE_LOGIN_DESKTOP" ]
	[ ! -e "$TAILSCALE_LOGIN_AUTOSTART" ]
}

@test "tailscale login: remove leaves files for pnix-remove" {
	tailscale_login_install >/dev/null
	export PNIX_OWNED_CLEANUP=1
	run tailscale_login_remove
	[ "$status" -eq 0 ]
	[ -x "$TAILSCALE_LOGIN_BIN" ]
	[ -f "$TAILSCALE_LOGIN_DESKTOP" ]
	[ -f "$TAILSCALE_LOGIN_AUTOSTART" ]
}

@test "tailscale login: tmux.conf declares owned helper paths" {
	grep -q '^OWNED_PATHS=' "$PNIX_PROFILE_DIR/tmux.conf"
	grep -q 'pnix-tailscale-login' "$PNIX_PROFILE_DIR/tmux.conf"
	grep -q '^TAILSCALE_KEY_WARN_DAYS=' "$PNIX_PROFILE_DIR/tmux.conf"
}

@test "tailscale login: check reports Running" {
	set_state Running "$(expiry_in_days 30)"
	run run_login --check
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -q 'need_login=0'
}

@test "tailscale login: check reports NeedsLogin" {
	set_state NeedsLogin ""
	run run_login --check
	[ "$status" -eq 1 ]
	printf '%s\n' "$output" | grep -q 'need_login=1'
}

@test "tailscale login: check reports expiring key" {
	set_state Running "$(expiry_in_days 2)"
	run run_login --check
	[ "$status" -eq 1 ]
}

@test "tailscale login: autostart is quiet when Running" {
	set_state Running "$(expiry_in_days 30)"
	run run_login --autostart
	[ "$status" -eq 0 ]
	[ ! -s "$MOCK_NOTIFY_LOG" ]
	[ ! -s "$MOCK_SUDO_LOG" ]
}

@test "tailscale login: autostart notifies when NeedsLogin" {
	set_state NeedsLogin ""
	run run_login --autostart
	[ "$status" -eq 0 ]
	grep -q 'Tailscale' "$MOCK_NOTIFY_LOG"
	[ ! -s "$MOCK_SUDO_LOG" ]
}

@test "tailscale login: interactive runs sudo with --ssh" {
	set_state NeedsLogin ""
	export MOCK_RUN_SSH=true
	export MOCK_AFTER_UP_EXPIRY="$(expiry_in_days 30)"
	run run_login --interactive
	[ "$status" -eq 0 ]
	grep -q 'sudo tailscale up --ssh' "$MOCK_SUDO_LOG"
	printf '%s\n' "$output" | grep -q 'đã kết nối lại'
}

@test "tailscale login: interactive omits --ssh when RunSSH is false" {
	set_state NeedsLogin ""
	export MOCK_RUN_SSH=false
	export MOCK_AFTER_UP_EXPIRY="$(expiry_in_days 30)"
	run run_login --interactive
	[ "$status" -eq 0 ]
	grep -q 'sudo tailscale up$' "$MOCK_SUDO_LOG"
	! grep -q -- '--ssh' "$MOCK_SUDO_LOG"
}

@test "tailscale login: interactive is a no-op when Running" {
	set_state Running "$(expiry_in_days 30)"
	run run_login --interactive
	[ "$status" -eq 0 ]
	[ ! -s "$MOCK_SUDO_LOG" ]
}

@test "tailscale login: missing tailscale is an error" {
	NOSTUB="$BATS_TEST_TMPDIR/nostub"
	mkdir -p "$NOSTUB"
	for cmd in bash sed date head grep sleep; do
		ln -s "$(command -v "$cmd")" "$NOSTUB/$cmd"
	done
	ln -s "$STUB/sudo" "$NOSTUB/sudo"
	ln -s "$STUB/notify-send" "$NOSTUB/notify-send"
	ln -s "$STUB/logger" "$NOSTUB/logger"
	PATH="$NOSTUB" run bash "$PNIX_PROFILE_DIR/assets/pnix-tailscale-login" --check
	[ "$status" -eq 2 ]
}

@test "tailscale login: status failure is an error" {
	export MOCK_STATUS_FAIL=1
	run run_login --check
	[ "$status" -eq 2 ]
}
