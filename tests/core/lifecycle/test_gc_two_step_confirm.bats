#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Fail-first tests for Module 157 (pnix-gc 2-step confirmation & dry-run preview).

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "Module 157 fail-first: xbpsix-gc previews orphan distro packages (-oOn) and prompts before xbps-remove -yoO" {
	local stub="$BATS_TEST_TMPDIR/gc_xbps_bin"
	mkdir -p "$stub"
	cat >"$stub/xbps-query" <<'EOF'
#!/usr/bin/env bash
case "$1" in
-m) printf 'pnix-deadbeef00-orph-1.0_1\n' ;;
-l) printf 'ii pnix-deadbeef00-orph-1.0_1 test\n' ;;
-oO) printf 'libfoo-1.0_1\n' ;;
esac
EOF
	cat >"$stub/xbps-remove" <<'EOF'
#!/usr/bin/env bash
echo "xbps-remove $*" >>"$BATS_TEST_TMPDIR/backend-args"
if [[ "$*" == *"-oOn"* ]]; then
	printf 'libfoo-1.0_1 (orphan)\n'
fi
EOF
	chmod +x "$stub/xbps-query" "$stub/xbps-remove"

	local gum_stub="$BATS_TEST_TMPDIR/gum_stub"
	cat >"$gum_stub" <<'EOF'
#!/usr/bin/env bash
echo "gum $*" >>"$BATS_TEST_TMPDIR/gum-calls"
# Decline all interactive confirmations.
exit 1
EOF
	chmod +x "$gum_stub"

	unset PNIX_NO_PROMPT
	PATH="$stub:$PATH" PNIX_ASSUME_TTY=1 PNIX_UI=auto PNIX_GUM_BIN="$gum_stub" \
		run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]

	# Expected after fix:
	# 1) Interactive confirmation #1 declined -> pnix-deadbeef00-orph must NOT be removed.
	! grep -q 'xbps-remove -y pnix-deadbeef00-orph' "$BATS_TEST_TMPDIR/backend-args" || return 1
	# 2) Dry-run preview (`xbps-remove -oOn`) is shown and confirmation #2 is asked before `xbps-remove -yoO`.
	grep -q 'xbps-remove -oOn' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'xbps-remove -yoO' "$BATS_TEST_TMPDIR/backend-args" || return 1
}

_gc157_stubs() {
	# $1 = gum confirm exit codes, space separated, consumed in order (0=yes,1=no)
	local stub="$BATS_TEST_TMPDIR/gc_xbps_bin"
	mkdir -p "$stub"
	cat >"$stub/xbps-query" <<'EOF2'
#!/usr/bin/env bash
case "$1" in
-m) printf 'pnix-deadbeef00-orph-1.0_1\n' ;;
-l) printf 'ii pnix-deadbeef00-orph-1.0_1 test\n' ;;
-oO) printf 'libfoo-1.0_1\n' ;;
esac
EOF2
	cat >"$stub/xbps-remove" <<'EOF2'
#!/usr/bin/env bash
echo "xbps-remove $*" >>"$BATS_TEST_TMPDIR/backend-args"
if [[ "$*" == *"-oOn"* ]]; then
	printf 'libfoo-1.0_1 (orphan)\n'
fi
EOF2
	chmod +x "$stub/xbps-query" "$stub/xbps-remove"
	printf '%s\n' $1 >"$BATS_TEST_TMPDIR/answers"
	cat >"$BATS_TEST_TMPDIR/gum_stub" <<'EOF2'
#!/usr/bin/env bash
f="$BATS_TEST_TMPDIR/answers"
a="$(head -n1 "$f")"
sed -i 1d "$f"
exit "${a:-1}"
EOF2
	chmod +x "$BATS_TEST_TMPDIR/gum_stub"
}

@test "Module 157: confirm #1 yes, confirm #2 no removes pnix pkg but not orphans" {
	_gc157_stubs "0 1"
	unset PNIX_NO_PROMPT
	PATH="$BATS_TEST_TMPDIR/gc_xbps_bin:$PATH" PNIX_ASSUME_TTY=1 PNIX_UI=auto PNIX_GUM_BIN="$BATS_TEST_TMPDIR/gum_stub" \
		run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]
	grep -q 'xbps-remove -y pnix-deadbeef00-orph' "$BATS_TEST_TMPDIR/backend-args"
	grep -q 'xbps-remove -oOn' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'xbps-remove -yoO' "$BATS_TEST_TMPDIR/backend-args"
}

@test "Module 157: confirm both yes runs both steps" {
	_gc157_stubs "0 0"
	unset PNIX_NO_PROMPT
	PATH="$BATS_TEST_TMPDIR/gc_xbps_bin:$PATH" PNIX_ASSUME_TTY=1 PNIX_UI=auto PNIX_GUM_BIN="$BATS_TEST_TMPDIR/gum_stub" \
		run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]
	grep -q 'xbps-remove -y pnix-deadbeef00-orph' "$BATS_TEST_TMPDIR/backend-args"
	grep -q 'xbps-remove -yoO' "$BATS_TEST_TMPDIR/backend-args"
}

@test "Module 157: non-interactive without -y defaults to No" {
	_gc157_stubs "0 0"
	PNIX_NO_PROMPT=1 PATH="$BATS_TEST_TMPDIR/gc_xbps_bin:$PATH" run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]
	! grep -q 'xbps-remove -y' "$BATS_TEST_TMPDIR/backend-args"
}
