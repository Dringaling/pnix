#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Fail-first regression tests for Module 165:
# - pnix-remove -> pnix-gc state-lock self-deadlock (missing PNIX_STATE_LOCK_HELD=1)
# - hook background child inheriting FD 9 state lock after parent exits

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export PNIX_STATE_LOCK_WAIT=1
}

teardown() {
	pnix_test_assert_clean_repo
}

_make_installed_pkg() {
	local name="$1"
	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/${name}"
	cat >"$PNIX_ROOT/local/cached_profiles/void/${name}/${name}.conf" <<EOF
NAME="${name}"
VERSION="1.0_1"
DESC="Test profile ${name}"
DEPS="jq"
TAGS="pkg"
EOF
	export MOCK_INSTALLED="pnix-deadbeef00-${name}"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-${name}-1.0_1"
}

@test "Module 165 fail-first: pnix-remove interactive GC dry-run does not self-deadlock on state lock" {
	command -v flock >/dev/null 2>&1 || skip "flock not installed"
	_make_installed_pkg demo

	local gum_stub="$BATS_TEST_TMPDIR/gum_stub"
	cat >"$gum_stub" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = "choose" ]; then
	for a in "$@"; do
		case "$a" in
		*dry-run*)
			printf '%s\n' "$a"
			exit 0
			;;
		esac
	done
	exit 0
fi
exit 1
EOF
	chmod +x "$gum_stub"

	unset PNIX_NO_PROMPT
	# Explicitly invoke the real pnix-gc.sh (no stub) so pnix_state_lock runs.
	PNIX_ASSUME_TTY=1 PNIX_UI=auto PNIX_GUM_BIN="$gum_stub" \
		PNIX_GC_BIN="$PNIX_ROOT/bin/pnix-gc.sh" \
		run "$PNIX_ROOT/bin/pnix-remove.sh" --no-cleanup demo
	[ "$status" -eq 0 ]
	[[ "$output" != *"lock"* ]]
}

@test "Module 165 fail-first: pnix-remove -y calling real pnix-gc.sh does not self-deadlock on state lock" {
	command -v flock >/dev/null 2>&1 || skip "flock not installed"
	_make_installed_pkg demo

	PNIX_GC_BIN="$PNIX_ROOT/bin/pnix-gc.sh" \
		run "$PNIX_ROOT/bin/pnix-remove.sh" --no-cleanup -y demo
	[ "$status" -eq 0 ]
	[[ "$output" != *"lock"* ]]
}

@test "Module 165 fail-first: background child spawned by hook does not keep FD 9 state lock" {
	command -v flock >/dev/null 2>&1 || skip "flock not installed"
	local pidfile="$BATS_TEST_TMPDIR/bg.pid"
	mkdir -p "$WORK/bgdemo"
	cat >"$WORK/bgdemo/bgdemo.conf" <<'EOF'
NAME="bgdemo"
VERSION="1.0_1"
DESC="Hook background daemon lock test"
DEPS="jq"
TAGS="pkg"
EOF
	cat >"$WORK/bgdemo/bgdemo-hooks.sh" <<EOF
post_install() {
	sleep 5 </dev/null >/dev/null 2>&1 &
	printf '%s\n' "\$!" >"$pidfile"
}
EOF

	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/bgdemo/bgdemo.conf"
	[ "$status" -eq 0 ]
	[ -s "$pidfile" ]
	local bg_pid
	bg_pid="$(cat "$pidfile")"

	# Source state helpers and verify the state lock is immediately acquirable.
	# shellcheck source=../../../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../../../utils/state.sh
	source "$PNIX_ROOT/utils/state.sh"
	local lock_rc=0
	(
		export PNIX_DISTRO=void
		PNIX_STATE_LOCK_WAIT=0 pnix_state_lock
	) || lock_rc=$?

	kill "$bg_pid" 2>/dev/null || true
	wait "$bg_pid" 2>/dev/null || true

	[ "$lock_rc" -eq 0 ]
}
