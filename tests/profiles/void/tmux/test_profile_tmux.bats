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
	export SSH_CONNECTION="203.0.113.10 40000 198.51.100.20 22"
	unset TMUX
	unset TAILSCALE_SSH TAILSCALE_AUTHKEY TAILSCALE_HOSTNAME

	export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
	export PNIX_ASSUME_YES=0
	export PNIX_ASSUME_NO=0
	export PNIX_HOOK_PHASE=install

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

	# Never touch /etc, /var or a real tailscaled/sshd during tests.
	TAILSCALE_SERVICE_DIR="$BATS_TEST_TMPDIR/sv/tailscaled"
	TAILSCALE_SERVICE_LINK="$BATS_TEST_TMPDIR/service/tailscaled"
	TAILSCALE_SOCKET="$BATS_TEST_TMPDIR/tailscale.sock"
	SSHD_SERVICE_DIR="$BATS_TEST_TMPDIR/sv/sshd"
	SSHD_SERVICE_LINK="$BATS_TEST_TMPDIR/service/sshd"

	STUB="$BATS_TEST_TMPDIR/bin"
	MOCK_TMUX_LOG="$BATS_TEST_TMPDIR/tmux.log"
	MOCK_TMUX_LIST="$BATS_TEST_TMPDIR/tmux.list"
	MOCK_ELEVATE_LOG="$BATS_TEST_TMPDIR/elevate.log"
	MOCK_SV_LOG="$BATS_TEST_TMPDIR/sv.log"
	MOCK_TAILSCALE_LOG="$BATS_TEST_TMPDIR/tailscale.log"
	MOCK_TAILSCALE_CONNECTED=0
	MOCK_TAILSCALE_STATUS=0
	MOCK_TAILSCALE_IP="100.64.0.1"
	MOCK_MENU_CHOICE=""
	MOCK_MENU_LOG="$BATS_TEST_TMPDIR/menu.log"
	export STUB MOCK_TMUX_LOG MOCK_TMUX_LIST MOCK_ELEVATE_LOG MOCK_SV_LOG
	export MOCK_TAILSCALE_LOG MOCK_TAILSCALE_CONNECTED MOCK_TAILSCALE_STATUS
	export MOCK_TAILSCALE_IP MOCK_MENU_CHOICE MOCK_MENU_LOG
	export SSHD_SERVICE_DIR SSHD_SERVICE_LINK
	mkdir -p "$STUB"
	make_stubs
	export PATH="$STUB:$PATH"

	elevate() {
		printf 'elevate %s\n' "$*" >>"${MOCK_ELEVATE_LOG:?}"
		"$@"
	}

	pnix_hook_menu() {
		printf 'menu\n' >>"${MOCK_MENU_LOG:?}"
		[ -n "${MOCK_MENU_CHOICE:-}" ] || return 1
		printf '%s\n' "$MOCK_MENU_CHOICE"
	}
}

teardown() {
	pnix_test_assert_clean_repo
}

make_stubs() {
	cat >"$STUB/tmux" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_TMUX_LOG:?}"
case "$1" in
  list-sessions)
    if [ -s "${MOCK_TMUX_LIST:?}" ]; then
      cat "$MOCK_TMUX_LIST"
    else
      exit 1
    fi
    ;;
  attach-session|new-session)
    exit 0
    ;;
esac
EOF

	cat >"$STUB/id" <<'EOF'
#!/usr/bin/env bash
printf 'testuser\n'
EOF

	cat >"$STUB/date" <<'EOF'
#!/usr/bin/env bash
printf '261127-172105\n'
EOF

	cat >"$STUB/tailscale" <<'EOF'
#!/usr/bin/env bash
printf 'tailscale %s\n' "$*" >>"${MOCK_TAILSCALE_LOG:?}"
case "$1" in
  status)
    if [ "${MOCK_TAILSCALE_CONNECTED:-0}" = "1" ]; then
      printf '{"BackendState":"Running"}\n'
      exit 0
    fi
    exit 1
    ;;
  ip)
    if [ "${MOCK_TAILSCALE_CONNECTED:-0}" = "1" ]; then
      printf '%s\n' "${MOCK_TAILSCALE_IP:-100.64.0.1}"
    fi
    exit 0
    ;;
  up|set)
    exit "${MOCK_TAILSCALE_STATUS:-0}"
    ;;
esac
exit 0
EOF

	cat >"$STUB/sv" <<'EOF'
#!/usr/bin/env bash
printf 'sv %s\n' "$*" >>"${MOCK_SV_LOG:?}"
exit "${MOCK_SV_STATUS:-0}"
EOF

	chmod +x "$STUB"/*
}

write_sessions() {
	printf '1700000000\told-261126-220410\t1\t0\n' >"$MOCK_TMUX_LIST"
	printf '1700000100\tlong-261127-171530\t2\t1\n' >>"$MOCK_TMUX_LIST"
}

make_unix_socket() {
	command -v python3 >/dev/null || return 1
	python3 - "$1" <<'PY'
import socket
import sys

sock = socket.socket(socket.AF_UNIX)
sock.bind(sys.argv[1])
sock.close()
PY
}

state_file() {
	printf '%s\n' "${XDG_STATE_HOME}/pnix/tmux/ssh-auth-mode"
}

write_state() {
	mkdir -p "$(dirname "$(state_file)")"
	printf '%s\n' "$1" >"$(state_file)"
}

write_legacy() {
	printf 'TAILSCALE_SSH=%s\n' "$1" >>"$PNIX_PROFILE_DIR/tmux.conf"
	export TAILSCALE_SSH="$1"
}

interactive() {
	export PNIX_NO_PROMPT=0
	export PNIX_ASSUME_TTY=1
}

run_install() {
	PNIX_HOOK_PHASE=install run post_install
}

run_upgrade() {
	PNIX_HOOK_PHASE=upgrade run post_upgrade
}

enable_bash_menu() {
	printf 'export PNIX_TEST_RC=1\n' >"$HOME/.bashrc"
	tmux_enable_auto_attach "$HOME/.bashrc" >/dev/null
}

enable_zsh_menu() {
	printf 'export PNIX_TEST_RC=1\n' >"$HOME/.zshrc"
	tmux_enable_auto_attach "$HOME/.zshrc" >/dev/null
}

run_menu_bash() {
	local input="$1"
	case "$input" in
	__EOF__)
		bash --noprofile --norc -i -c 'source "$HOME/.bashrc"' </dev/null
		;;
	__ENTER__)
		printf '\n' | bash --noprofile --norc -i -c 'source "$HOME/.bashrc"'
		;;
	*)
		printf '%s\n' "$input" | bash --noprofile --norc -i -c 'source "$HOME/.bashrc"'
		;;
	esac
}

run_menu_zsh() {
	local input="$1"
	case "$input" in
	__EOF__)
		zsh -f -i -c 'source "$HOME/.zshrc"' </dev/null
		;;
	__ENTER__)
		printf '\n' | zsh -f -i -c 'source "$HOME/.zshrc"'
		;;
	*)
		printf '%s\n' "$input" | zsh -f -i -c 'source "$HOME/.zshrc"'
		;;
	esac
}

@test "tmux profile: tmux.conf has status-left-length and end marker" {
	run tmux_write_conf
	[ "$status" -eq 0 ]
	grep -q '^set -g status-left-length 30$' "$HOME/.tmux.conf"
	grep -q '^# <<< pnix tmux <<<$' "$HOME/.tmux.conf"
	grep -q '^set -g prefix C-a$' "$HOME/.tmux.conf"
}

@test "tmux profile: tmux.conf documents the new session format" {
	grep -Eq 'tmux attach -t <(name|tên)>' "$PNIX_PROFILE_DIR/tmux-hooks.sh"
	! grep -q 'tmux attach -t main' "$PNIX_PROFILE_DIR/tmux.conf"
	grep -q '%y%m%d-%H%M%S' "$PNIX_PROFILE_DIR/tmux-hooks.sh"
}

@test "tmux profile: enable adds the menu block" {
	printf 'export PNIX_TEST_RC=1\n' >"$HOME/.bashrc"
	run tmux_enable_auto_attach "$HOME/.bashrc"
	[ "$status" -eq 0 ]
	grep -qF '# >>> pnix tmux auto-attach >>>' "$HOME/.bashrc"
	grep -qF '# <<< pnix tmux auto-attach <<<' "$HOME/.bashrc"
	grep -q '__pnix_tmux_menu' "$HOME/.bashrc"
	! grep -qF 'exec tmux new-session -A -s main' "$HOME/.bashrc"
	bash -n "$HOME/.bashrc"
}

@test "tmux profile: enable is idempotent" {
	printf 'export PNIX_TEST_RC=1\n' >"$HOME/.bashrc"
	tmux_enable_auto_attach "$HOME/.bashrc" >/dev/null
	tmux_enable_auto_attach "$HOME/.bashrc" >/dev/null
	[ "$(grep -cF '# >>> pnix tmux auto-attach >>>' "$HOME/.bashrc")" -eq 1 ]
	[ "$(grep -cF '# <<< pnix tmux auto-attach <<<' "$HOME/.bashrc")" -eq 1 ]
	[ "$(grep -cF '__pnix_tmux_menu() {' "$HOME/.bashrc")" -eq 1 ]
}

@test "tmux profile: enable upgrades the old main block" {
	cat >"$HOME/.bashrc" <<'EOF'
# >>> pnix tmux auto-attach >>>
if [ -z "${TMUX:-}" ]; then
  exec tmux new-session -A -s main
fi
# <<< pnix tmux auto-attach <<<
EOF
	run tmux_enable_auto_attach "$HOME/.bashrc"
	[ "$status" -eq 0 ]
	! grep -qF -- '-s main' "$HOME/.bashrc"
	grep -q '__pnix_tmux_menu' "$HOME/.bashrc"
	[ "$(grep -cF '# >>> pnix tmux auto-attach >>>' "$HOME/.bashrc")" -eq 1 ]
}

@test "tmux profile: enable preserves a missing trailing newline" {
	printf 'export PNIX_TEST_RC=1' >"$HOME/.bashrc"
	run tmux_enable_auto_attach "$HOME/.bashrc"
	[ "$status" -eq 0 ]
	head -n 1 "$HOME/.bashrc" | grep -q '^export PNIX_TEST_RC=1$'
	[ "$(tail -c1 "$HOME/.bashrc" | od -An -t x1 | tr -d ' ')" = "0a" ]
}

@test "tmux profile: enable skips a missing rc" {
	run tmux_enable_auto_attach "$HOME/missing"
	[ "$status" -eq 0 ]
	[ ! -e "$HOME/missing" ]
}

@test "tmux profile: disable removes only the block" {
	cat >"$HOME/.bashrc" <<'EOF'
export BEFORE=1
# >>> pnix tmux auto-attach >>>
exec tmux new-session -A -s main
# <<< pnix tmux auto-attach <<<
export AFTER=1
EOF
	run tmux_disable_auto_attach "$HOME/.bashrc"
	[ "$status" -eq 0 ]
	grep -q '^export BEFORE=1$' "$HOME/.bashrc"
	grep -q '^export AFTER=1$' "$HOME/.bashrc"
	! grep -qF '# >>> pnix tmux auto-attach >>>' "$HOME/.bashrc"
}

@test "tmux profile: post_install respects TMUX_AUTO_ATTACH=false" {
	enable_bash_menu
	export TMUX_AUTO_ATTACH=false
	run post_install
	[ "$status" -eq 0 ]
	! grep -qF '# >>> pnix tmux auto-attach >>>' "$HOME/.bashrc"
	[ -f "$HOME/.tmux.conf" ]
}

@test "tmux profile: post_remove removes the block and tmux.conf" {
	enable_bash_menu
	tmux_write_conf >/dev/null
	run post_remove
	[ "$status" -eq 0 ]
	! grep -qF '# >>> pnix tmux auto-attach >>>' "$HOME/.bashrc"
	[ ! -e "$HOME/.tmux.conf" ]
}

@test "tmux profile: post_install prints the new hint" {
	run post_install
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -q 'tmux ls'
	printf '%s\n' "$output" | grep -q 'tmux attach -t'
	! printf '%s\n' "$output" | grep -q -- '-s main'
}

@test "tmux profile: refreshes an existing tailscaled link" {
	mkdir -p "$TAILSCALE_SERVICE_DIR"
	: >"$TAILSCALE_SERVICE_DIR/run"
	mkdir -p "$(dirname "$TAILSCALE_SERVICE_LINK")"
	ln -s "$TAILSCALE_SERVICE_DIR" "$TAILSCALE_SERVICE_LINK"
	mkdir -p "$(dirname "$TAILSCALE_SOCKET")"
	make_unix_socket "$TAILSCALE_SOCKET" || skip "python3 not available"
	run tailscale_start_service
	[ "$status" -eq 0 ]
	grep -qF "elevate ln -sfn $TAILSCALE_SERVICE_DIR $TAILSCALE_SERVICE_LINK" "$MOCK_ELEVATE_LOG"
	grep -qF 'elevate sv up tailscaled' "$MOCK_ELEVATE_LOG"
	[ "$(readlink "$TAILSCALE_SERVICE_LINK")" = "$TAILSCALE_SERVICE_DIR" ]
}

@test "tmux menu: Enter attaches the newest session" {
	write_sessions
	enable_bash_menu
	run run_menu_bash __ENTER__
	[ "$status" -eq 0 ]
	grep -q 'attach-session -t long-261127-171530' "$MOCK_TMUX_LOG"
}

@test "tmux menu: 1 attaches the newest session" {
	write_sessions
	enable_bash_menu
	run run_menu_bash 1
	[ "$status" -eq 0 ]
	grep -q 'attach-session -t long-261127-171530' "$MOCK_TMUX_LOG"
}

@test "tmux menu: 2 attaches the second session" {
	write_sessions
	enable_bash_menu
	run run_menu_bash 2
	[ "$status" -eq 0 ]
	grep -q 'attach-session -t old-261126-220410' "$MOCK_TMUX_LOG"
}

@test "tmux menu: 01 is treated as 1" {
	write_sessions
	enable_bash_menu
	run run_menu_bash 01
	[ "$status" -eq 0 ]
	grep -q 'attach-session -t long-261127-171530' "$MOCK_TMUX_LOG"
}

@test "tmux menu: n creates a new session" {
	write_sessions
	enable_bash_menu
	run run_menu_bash n
	[ "$status" -eq 0 ]
	grep -q 'new-session -A -s testuser-261127-172105' "$MOCK_TMUX_LOG"
}

@test "tmux menu: N creates a new session" {
	write_sessions
	enable_bash_menu
	run run_menu_bash N
	[ "$status" -eq 0 ]
	grep -q 'new-session -A -s testuser-261127-172105' "$MOCK_TMUX_LOG"
}

@test "tmux menu: s returns to the shell" {
	write_sessions
	enable_bash_menu
	run run_menu_bash s
	[ "$status" -eq 0 ]
	! grep -Eq 'attach-session|new-session' "$MOCK_TMUX_LOG"
}

@test "tmux menu: S returns to the shell" {
	write_sessions
	enable_bash_menu
	run run_menu_bash S
	[ "$status" -eq 0 ]
	! grep -Eq 'attach-session|new-session' "$MOCK_TMUX_LOG"
}

@test "tmux menu: Ctrl+D returns to the shell" {
	write_sessions
	enable_bash_menu
	run run_menu_bash __EOF__
	[ "$status" -eq 0 ]
	! grep -Eq 'attach-session|new-session' "$MOCK_TMUX_LOG"
}

@test "tmux menu: arbitrary name creates or attaches that session" {
	write_sessions
	enable_bash_menu
	run run_menu_bash work
	[ "$status" -eq 0 ]
	grep -q 'new-session -A -s work' "$MOCK_TMUX_LOG"
}

@test "tmux menu: arbitrary name may contain spaces" {
	write_sessions
	enable_bash_menu
	run run_menu_bash 'my work'
	[ "$status" -eq 0 ]
	grep -q 'new-session -A -s my work' "$MOCK_TMUX_LOG"
}

@test "tmux menu: out-of-range number is rejected" {
	write_sessions
	enable_bash_menu
	run run_menu_bash 9
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -q 'Invalid choice'
	! grep -Eq 'attach-session|new-session' "$MOCK_TMUX_LOG"
}

@test "tmux menu: invalid session name with a dot is rejected" {
	write_sessions
	enable_bash_menu
	run run_menu_bash foo.bar
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -q 'Invalid session name'
	! grep -Eq 'attach-session|new-session' "$MOCK_TMUX_LOG"
}

@test "tmux menu: invalid session name with a colon is rejected" {
	write_sessions
	enable_bash_menu
	run run_menu_bash 'a:b'
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -q 'Invalid session name'
	! grep -Eq 'attach-session|new-session' "$MOCK_TMUX_LOG"
}

@test "tmux menu: whitespace-only input is rejected" {
	write_sessions
	enable_bash_menu
	run run_menu_bash '   '
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -q 'Invalid session name'
	! grep -Eq 'attach-session|new-session' "$MOCK_TMUX_LOG"
}

@test "tmux menu: no sessions creates a new one immediately" {
	rm -f "$MOCK_TMUX_LIST"
	enable_bash_menu
	run run_menu_bash __EOF__
	[ "$status" -eq 0 ]
	grep -q 'new-session -A -s testuser-261127-172105' "$MOCK_TMUX_LOG"
	! printf '%s\n' "$output" | grep -q 'Select \['
}

@test "tmux menu: lists sessions on two lines" {
	write_sessions
	enable_bash_menu
	run run_menu_bash 2
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -qF '1. long-261127-171530'
	printf '%s\n' "$output" | grep -qF '2. old-261126-220410'
	printf '%s\n' "$output" | grep -qF '2 win | 1 attached'
	printf '%s\n' "$output" | grep -qF '1 win | 0 attached (background)'
}

@test "tmux menu: newest session is listed first" {
	write_sessions
	enable_bash_menu
	run run_menu_bash 2
	[ "$status" -eq 0 ]
	local first second
	first="$(printf '%s\n' "$output" | grep -n '1\. long-261127-171530' | cut -d: -f1)"
	second="$(printf '%s\n' "$output" | grep -n '2\. old-261126-220410' | cut -d: -f1)"
	[ -n "$first" ]
	[ -n "$second" ]
	[ "$first" -lt "$second" ]
}

@test "tmux menu: does not run inside an existing tmux" {
	write_sessions
	enable_bash_menu
	export TMUX=1
	run run_menu_bash __ENTER__
	[ "$status" -eq 0 ]
	[ ! -s "$MOCK_TMUX_LOG" ]
}

@test "tmux menu: does not run for a local shell" {
	write_sessions
	enable_bash_menu
	unset SSH_CONNECTION
	run run_menu_bash __ENTER__
	[ "$status" -eq 0 ]
	[ ! -s "$MOCK_TMUX_LOG" ]
}

@test "tmux menu: skips when tmux is not installed" {
	write_sessions
	enable_bash_menu
	local nostub="$BATS_TEST_TMPDIR/nostub"
	mkdir -p "$nostub"
	ln -s "$(command -v bash)" "$nostub/bash"
	ln -s "$(command -v sort)" "$nostub/sort"
	ln -s "$(command -v tr)" "$nostub/tr"
	ln -s "$STUB/id" "$nostub/id"
	ln -s "$STUB/date" "$nostub/date"
	PATH="$nostub" run run_menu_bash __ENTER__
	[ "$status" -eq 0 ]
	[ ! -s "$MOCK_TMUX_LOG" ]
}

@test "tmux menu: survives set -euo pipefail in rc" {
	write_sessions
	printf 'set -e\nset -u\nset -o pipefail\n' >"$HOME/.bashrc"
	tmux_enable_auto_attach "$HOME/.bashrc" >/dev/null
	run run_menu_bash 2
	[ "$status" -eq 0 ]
	grep -q 'attach-session -t old-261126-220410' "$MOCK_TMUX_LOG"
}

@test "tmux profile: zsh is available" {
	command -v zsh >/dev/null
}

@test "tmux profile: zsh rc has valid syntax" {
	enable_zsh_menu
	run zsh -n "$HOME/.zshrc"
	[ "$status" -eq 0 ]
}

@test "tmux menu (zsh): Enter attaches the newest session" {
	write_sessions
	enable_zsh_menu
	run run_menu_zsh __ENTER__
	[ "$status" -eq 0 ]
	grep -q 'attach-session -t long-261127-171530' "$MOCK_TMUX_LOG"
}

@test "tmux menu (zsh): 2 attaches the second session" {
	write_sessions
	enable_zsh_menu
	run run_menu_zsh 2
	[ "$status" -eq 0 ]
	grep -q 'attach-session -t old-261126-220410' "$MOCK_TMUX_LOG"
}

@test "tmux menu (zsh): n creates a new session" {
	write_sessions
	enable_zsh_menu
	run run_menu_zsh n
	[ "$status" -eq 0 ]
	grep -q 'new-session -A -s testuser-261127-172105' "$MOCK_TMUX_LOG"
}

@test "tmux menu (zsh): s returns to the shell" {
	write_sessions
	enable_zsh_menu
	run run_menu_zsh s
	[ "$status" -eq 0 ]
	! grep -Eq 'attach-session|new-session' "$MOCK_TMUX_LOG"
}

@test "tmux menu (zsh): Ctrl+D returns to the shell" {
	write_sessions
	enable_zsh_menu
	run run_menu_zsh __EOF__
	[ "$status" -eq 0 ]
	! grep -Eq 'attach-session|new-session' "$MOCK_TMUX_LOG"
}

@test "tmux menu (zsh): invalid session name is rejected" {
	write_sessions
	enable_zsh_menu
	run run_menu_zsh foo.bar
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -q 'Invalid session name'
	! grep -Eq 'attach-session|new-session' "$MOCK_TMUX_LOG"
}

@test "tmux ssh auth: state sshd wins over legacy" {
	write_state sshd
	write_legacy true
	MOCK_TAILSCALE_CONNECTED=1 run_install
	[ "$status" -eq 0 ]
	[ "$(cat "$(state_file)")" = "sshd" ]
	grep -qFx 'tailscale set --ssh=false' "$MOCK_TAILSCALE_LOG"
	[ ! -s "$MOCK_MENU_LOG" ]
}

@test "tmux ssh auth: state tailscale-accept is used" {
	write_state tailscale-accept
	MOCK_TAILSCALE_CONNECTED=1 run_install
	[ "$status" -eq 0 ]
	[ "$(cat "$(state_file)")" = "tailscale-accept" ]
	grep -qFx 'tailscale set --ssh' "$MOCK_TAILSCALE_LOG"
	printf '%s\n' "$output" | grep -q 'action: accept'
}

@test "tmux ssh auth: legacy false maps to sshd" {
	write_legacy false
	MOCK_TAILSCALE_CONNECTED=1 run_install
	[ "$status" -eq 0 ]
	[ ! -e "$(state_file)" ]
	grep -qFx 'tailscale set --ssh=false' "$MOCK_TAILSCALE_LOG"
}

@test "tmux ssh auth: legacy true maps to tailscale-check" {
	write_legacy true
	MOCK_TAILSCALE_CONNECTED=1 run_install
	[ "$status" -eq 0 ]
	[ ! -e "$(state_file)" ]
	grep -qFx 'tailscale set --ssh' "$MOCK_TAILSCALE_LOG"
}

@test "tmux ssh auth: invalid state warns and is not overwritten" {
	mkdir -p "$(dirname "$(state_file)")"
	printf 'xyz\n' >"$(state_file)"
	run_install
	[ "$status" -eq 0 ]
	[ "$(cat "$(state_file)")" = "xyz" ]
	printf '%s\n' "$output" | grep -qi 'invalid\|không hợp lệ'
}

@test "tmux ssh auth: assume yes does not overwrite invalid state" {
	mkdir -p "$(dirname "$(state_file)")"
	printf 'xyz\n' >"$(state_file)"
	export PNIX_ASSUME_YES=1
	run_install
	[ "$status" -eq 0 ]
	[ "$(cat "$(state_file)")" = "xyz" ]
	printf '%s\n' "$output" | grep -qi 'invalid\|không hợp lệ'
}

@test "tmux ssh auth: state survives a reinstall" {
	write_state sshd
	run_install
	run_install
	[ "$status" -eq 0 ]
	[ "$(cat "$(state_file)")" = "sshd" ]
	[ ! -s "$MOCK_MENU_LOG" ]
}

@test "tmux ssh auth: interactive choice 1 writes state" {
	interactive
	MOCK_MENU_CHOICE="1. Tailscale SSH (check)"
	run_install
	[ "$status" -eq 0 ]
	[ "$(cat "$(state_file)")" = "tailscale-check" ]
	[ -s "$MOCK_MENU_LOG" ]
}

@test "tmux ssh auth: interactive choice 2 writes state and prints ACL hint" {
	interactive
	MOCK_MENU_CHOICE="2. Tailscale SSH (accept)"
	run_install
	[ "$status" -eq 0 ]
	[ "$(cat "$(state_file)")" = "tailscale-accept" ]
	printf '%s\n' "$output" | grep -q 'action: accept'
}

@test "tmux ssh auth: interactive choice 3 writes state and enables sshd" {
	interactive
	MOCK_MENU_CHOICE="3. OpenSSH (sshd)"
	mkdir -p "$SSHD_SERVICE_DIR" "$(dirname "$SSHD_SERVICE_LINK")"
	run_install
	[ "$status" -eq 0 ]
	[ "$(cat "$(state_file)")" = "sshd" ]
	grep -qF 'sv up sshd' "$MOCK_SV_LOG"
}

@test "tmux ssh auth: interactive cancel keeps default and writes nothing" {
	interactive
	MOCK_MENU_CHOICE=""
	MOCK_TAILSCALE_CONNECTED=1 run_install
	[ "$status" -eq 0 ]
	[ ! -e "$(state_file)" ]
	[ -s "$MOCK_MENU_LOG" ]
	grep -qFx 'tailscale set --ssh' "$MOCK_TAILSCALE_LOG"
}

@test "tmux ssh auth: assume yes writes state" {
	export PNIX_ASSUME_YES=1
	MOCK_TAILSCALE_CONNECTED=1 run_install
	[ "$status" -eq 0 ]
	[ "$(cat "$(state_file)")" = "tailscale-check" ]
	[ ! -s "$MOCK_MENU_LOG" ]
}

@test "tmux ssh auth: assume yes with legacy false keeps sshd" {
	export PNIX_ASSUME_YES=1
	write_legacy false
	MOCK_TAILSCALE_CONNECTED=1 run_install
	[ "$status" -eq 0 ]
	[ ! -e "$(state_file)" ]
	grep -qFx 'tailscale set --ssh=false' "$MOCK_TAILSCALE_LOG"
}

@test "tmux ssh auth: assume no never prompts or writes" {
	export PNIX_ASSUME_NO=1
	interactive
	MOCK_TAILSCALE_CONNECTED=1 run_install
	[ "$status" -eq 0 ]
	[ ! -e "$(state_file)" ]
	[ ! -s "$MOCK_MENU_LOG" ]
	grep -qFx 'tailscale set --ssh' "$MOCK_TAILSCALE_LOG"
}

@test "tmux ssh auth: non-interactive never prompts or writes" {
	MOCK_TAILSCALE_CONNECTED=1 run_install
	[ "$status" -eq 0 ]
	[ ! -e "$(state_file)" ]
	[ ! -s "$MOCK_MENU_LOG" ]
	grep -qFx 'tailscale set --ssh' "$MOCK_TAILSCALE_LOG"
}

@test "tmux ssh auth: upgrade with state ignores assume flags" {
	write_state sshd
	export PNIX_ASSUME_YES=1
	interactive
	MOCK_MENU_CHOICE="1. Tailscale SSH (check)"
	MOCK_TAILSCALE_CONNECTED=1 run_upgrade
	[ "$status" -eq 0 ]
	[ "$(cat "$(state_file)")" = "sshd" ]
	[ ! -s "$MOCK_MENU_LOG" ]
	grep -qFx 'tailscale set --ssh=false' "$MOCK_TAILSCALE_LOG"
}

@test "tmux ssh auth: upgrade prompts when state is missing" {
	interactive
	MOCK_MENU_CHOICE="2. Tailscale SSH (accept)"
	run_upgrade
	[ "$status" -eq 0 ]
	[ "$(cat "$(state_file)")" = "tailscale-accept" ]
}

@test "tmux ssh auth: upgrade cancel with legacy false keeps sshd" {
	interactive
	write_legacy false
	MOCK_MENU_CHOICE=""
	MOCK_TAILSCALE_CONNECTED=1 run_upgrade
	[ "$status" -eq 0 ]
	[ ! -e "$(state_file)" ]
	grep -qFx 'tailscale set --ssh=false' "$MOCK_TAILSCALE_LOG"
}

@test "tmux ssh auth: upgrade non-interactive writes nothing" {
	run_upgrade
	[ "$status" -eq 0 ]
	[ ! -e "$(state_file)" ]
}

@test "tmux ssh auth: post_upgrade rewrites conf and auto-attach" {
	printf 'export PNIX_TEST_RC=1\n' >"$HOME/.bashrc"
	run_upgrade
	[ "$status" -eq 0 ]
	[ -f "$HOME/.tmux.conf" ]
	grep -qF '# >>> pnix tmux auto-attach >>>' "$HOME/.bashrc"
	grep -q 'tailscale status --json' "$MOCK_TAILSCALE_LOG"
}

@test "tmux ssh auth: check mode enables --ssh when connected" {
	MOCK_TAILSCALE_CONNECTED=1 run tailscale_connect tailscale-check
	[ "$status" -eq 0 ]
	grep -qFx 'tailscale set --ssh' "$MOCK_TAILSCALE_LOG"
	run tailscale_ssh_auth_notes tailscale-check
	printf '%s\n' "$output" | grep -qi 'expire\|hết hạn'
}

@test "tmux ssh auth: check mode uses --ssh with authkey" {
	export TAILSCALE_AUTHKEY=tskey-test
	run tailscale_connect tailscale-check
	[ "$status" -eq 0 ]
	grep -qFx 'tailscale up --authkey tskey-test --ssh' "$MOCK_TAILSCALE_LOG"
}

@test "tmux ssh auth: check mode prints the manual hint" {
	run tailscale_connect tailscale-check
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -q 'sudo tailscale up --ssh'
}

@test "tmux ssh auth: accept mode enables --ssh and prints the ACL hint" {
	MOCK_TAILSCALE_CONNECTED=1 run tailscale_connect tailscale-accept
	[ "$status" -eq 0 ]
	grep -qFx 'tailscale set --ssh' "$MOCK_TAILSCALE_LOG"
	run tailscale_ssh_auth_notes tailscale-accept
	printf '%s\n' "$output" | grep -q 'action: accept'
}

@test "tmux ssh auth: sshd mode disables tailscale ssh when connected" {
	MOCK_TAILSCALE_CONNECTED=1 run tailscale_connect sshd
	[ "$status" -eq 0 ]
	grep -qFx 'tailscale set --ssh=false' "$MOCK_TAILSCALE_LOG"
	! grep -qFx 'tailscale set --ssh' "$MOCK_TAILSCALE_LOG"
}

@test "tmux ssh auth: sshd mode with authkey disables tailscale ssh" {
	export TAILSCALE_AUTHKEY=tskey-test
	run tailscale_connect sshd
	[ "$status" -eq 0 ]
	grep -qFx 'tailscale up --authkey tskey-test' "$MOCK_TAILSCALE_LOG"
	! grep -q 'tailscale up --authkey tskey-test --ssh' "$MOCK_TAILSCALE_LOG"
	grep -qFx 'tailscale set --ssh=false' "$MOCK_TAILSCALE_LOG"
}

@test "tmux ssh auth: sshd mode prints the manual hint" {
	run tailscale_connect sshd
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -q 'sudo tailscale set --ssh=false'
}

@test "tmux ssh auth: sshd service is enabled" {
	mkdir -p "$SSHD_SERVICE_DIR" "$(dirname "$SSHD_SERVICE_LINK")"
	run sshd_start_service
	[ "$status" -eq 0 ]
	grep -qF "elevate ln -sfn $SSHD_SERVICE_DIR $SSHD_SERVICE_LINK" "$MOCK_ELEVATE_LOG"
	grep -qF 'sv up sshd' "$MOCK_SV_LOG"
	[ "$(readlink "$SSHD_SERVICE_LINK")" = "$SSHD_SERVICE_DIR" ]
}

@test "tmux ssh auth: missing sshd service warns" {
	run sshd_start_service
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -qi 'openssh\|missing'
}

@test "tmux ssh auth: sv up failure warns but succeeds" {
	mkdir -p "$SSHD_SERVICE_DIR" "$(dirname "$SSHD_SERVICE_LINK")"
	MOCK_SV_STATUS=1 run sshd_start_service
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -qi 'sv status sshd\|could not start'
}

@test "tmux ssh auth: sshd mode prints the client hint" {
	MOCK_TAILSCALE_CONNECTED=1 run tailscale_show_address sshd
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -q 'ssh-copy-id'
	printf '%s\n' "$output" | grep -q '100.64.0.1'
}

@test "tmux ssh auth: state file permissions are 700/600" {
	run tailscale_ssh_auth_write_state sshd
	[ "$status" -eq 0 ]
	[ "$(stat -c %a "$(dirname "$(state_file)")")" = "700" ]
	[ "$(stat -c %a "$(state_file)")" = "600" ]
}

@test "tmux ssh auth: state path falls back to HOME" {
	unset XDG_STATE_HOME
	[ "$(tailscale_ssh_auth_state_file)" = "$HOME/.local/state/pnix/tmux/ssh-auth-mode" ]
}

@test "tmux ssh auth: state write failure warns" {
	: >"$BATS_TEST_TMPDIR/state-blocker"
	export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state-blocker"
	interactive
	MOCK_MENU_CHOICE="1. Tailscale SSH (check)"
	run_install
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -qi 'could not save\|không ghi được'
}

@test "tmux ssh auth: post_remove keeps state and sshd" {
	write_state sshd
	mkdir -p "$SSHD_SERVICE_DIR" "$(dirname "$SSHD_SERVICE_LINK")"
	ln -s "$SSHD_SERVICE_DIR" "$SSHD_SERVICE_LINK"
	run post_remove
	[ "$status" -eq 0 ]
	[ "$(cat "$(state_file)")" = "sshd" ]
	[ -L "$SSHD_SERVICE_LINK" ]
	! grep -q 'down sshd' "$MOCK_SV_LOG"
}

@test "tmux ssh auth: post_remove still removes the login helper" {
	run_install
	[ -x "$HOME/.local/bin/pnix-tailscale-login" ]
	run post_remove
	[ "$status" -eq 0 ]
	[ ! -e "$HOME/.local/bin/pnix-tailscale-login" ]
}

@test "tmux ssh auth: catalogue keys match" {
	local en vi
	en="$(sed -n 's/^\(hook\.[^|]*\)|.*/\1/p' "$PNIX_PROFILE_DIR/tmux-hooks.en.log" | sort)"
	vi="$(sed -n 's/^\(hook\.[^|]*\)|.*/\1/p' "$PNIX_PROFILE_DIR/tmux-hooks.vi.log" | sort)"
	[ -n "$en" ]
	[ "$en" = "$vi" ]
}
