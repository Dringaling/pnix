#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Makefile & scripts/test-runner.sh routing across core groups, core suites, and profiles.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export HOME="$BATS_TEST_TMPDIR/home"
	mkdir -p "$HOME"
	export MOCK_BATS_LOG="$BATS_TEST_TMPDIR/bats.log"
	cat >"$BATS_TEST_TMPDIR/mock-bats" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCK_BATS_LOG"
if [ "${MOCK_BATS_FAIL:-0}" = "1" ]; then
	echo "1..1"
	echo "not ok 1 - simulated failure"
	exit 1
fi
echo "1..1"
echo "ok 1 - simulated pass"
exit 0
EOF
	chmod +x "$BATS_TEST_TMPDIR/mock-bats"
	export PNIX_BATS_BIN="$BATS_TEST_TMPDIR/mock-bats"
	export PNIX_PROFILES_ROOT="$PROFILES_ROOT"
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "make test target is removed and fails loudly" {
	run make -C "$REAL_ROOT" test
	[ "$status" -ne 0 ]
	[[ "$output" == *"No rule to make target"* ]]
}

@test "make test-core resolves group names cleanly (ui priority over test_ui.bats)" {
	run make -C "$REAL_ROOT" test-core ui
	[ "$status" -eq 0 ]
	grep -qx -- "--tap -r $REAL_ROOT/tests/core/ui" "$MOCK_BATS_LOG"

	: >"$MOCK_BATS_LOG"
	run make -C "$REAL_ROOT" test-core TARGET=hooks
	[ "$status" -eq 0 ]
	grep -qx -- "--tap -r $REAL_ROOT/tests/core/hooks" "$MOCK_BATS_LOG"
}

@test "make test-core resolves single suite forms cleanly" {
	run make -C "$REAL_ROOT" test-core recover
	[ "$status" -eq 0 ]
	grep -qx -- "--tap -r $REAL_ROOT/tests/core/lifecycle/test_recover.bats" "$MOCK_BATS_LOG"

	: >"$MOCK_BATS_LOG"
	run make -C "$REAL_ROOT" test-core test_ui
	[ "$status" -eq 0 ]
	grep -qx -- "--tap -r $REAL_ROOT/tests/core/ui/test_ui.bats" "$MOCK_BATS_LOG"

	: >"$MOCK_BATS_LOG"
	run make -C "$REAL_ROOT" test-core lifecycle/recover
	[ "$status" -eq 0 ]
	grep -qx -- "--tap -r $REAL_ROOT/tests/core/lifecycle/test_recover.bats" "$MOCK_BATS_LOG"
}

@test "make test-core install does not invoke install.sh and install -n still works" {
	run make -C "$REAL_ROOT" test-core install
	[ "$status" -eq 0 ]
	[[ "$output" != *"overriding recipe"* ]]
	grep -qx -- "--tap -r $REAL_ROOT/tests/core/lifecycle/test_install.bats" "$MOCK_BATS_LOG"
	[ ! -e "$HOME/.local/bin/pnix-install" ]

	run make -C "$REAL_ROOT" -n install
	[ "$status" -eq 0 ]
	[[ "$output" == *"install.sh"* ]]
}

@test "make test-core missing or unknown target fails with helpful guidance" {
	run make -C "$REAL_ROOT" test-core
	[ "$status" -ne 0 ]
	[[ "$output" == *"Available core groups:"* ]]
	[[ "$output" == *"make test-cores"* ]]

	run make -C "$REAL_ROOT" test-core does_not_exist_xyz
	[ "$status" -ne 0 ]
	[[ "$output" == *"unknown core test target"* ]]
	[[ "$output" == *"make test-cores"* ]]
}

@test "make test-profile tmux runs tmux suite only (supports positional and TARGET=)" {
	run make -C "$REAL_ROOT" test-profile tmux
	[ "$status" -eq 0 ]
	local line
	line="$(cat "$MOCK_BATS_LOG")"
	[[ "$line" == *"--tap "* ]]
	[[ "$line" == *"$REAL_ROOT/tests/profiles/tmux/test_profile_tmux.bats"* ]]
	[[ "$line" == *"$REAL_ROOT/tests/profiles/tmux/test_profile_tailscale_login.bats"* ]]
	[[ "$line" != *"sys-utilities"* ]]

	: >"$MOCK_BATS_LOG"
	run make -C "$REAL_ROOT" test-profile TARGET=tmux
	[ "$status" -eq 0 ]
	grep -q "tests/profiles/tmux/test_profile_tmux.bats" "$MOCK_BATS_LOG"
}

@test "make test-profile succeeds with notice for valid profile without BATS tests" {
	local local_prof="$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/local-only-demo"
	mkdir -p "$local_prof"
	cat >"$local_prof/local-only-demo.conf" <<'EOF'
NAME="local-only-demo"
EOF

	run make -C "$REAL_ROOT" test-profile brave
	[ "$status" -eq 0 ]
	[[ "$output" == *"No BATS suite yet for profile 'brave'"* ]]
	[ ! -s "$MOCK_BATS_LOG" ]

	run make -C "$REAL_ROOT" test-profile local-only-demo
	[ "$status" -eq 0 ]
	[[ "$output" == *"No BATS suite yet for profile 'local-only-demo'"* ]]
	[ ! -s "$MOCK_BATS_LOG" ]
}

@test "make test-profile missing or unknown profile fails early without running BATS" {
	run make -C "$REAL_ROOT" test-profile
	[ "$status" -ne 0 ]
	[[ "$output" == *"Profiles with BATS suites:"* ]]
	[[ "$output" == *"make test-profiles"* ]]

	run make -C "$REAL_ROOT" test-profile bogus_profile_xyz
	[ "$status" -ne 0 ]
	[[ "$output" == *"unknown profile"* ]]
	[[ "$output" == *"make test-profiles"* ]]
	[ ! -s "$MOCK_BATS_LOG" ]
}

@test "make test-cores, test-profiles, and tests run expected stages and propagate failures" {
	run make -C "$REAL_ROOT" test-cores
	[ "$status" -eq 0 ]
	grep -qx -- "--tap -r $REAL_ROOT/tests/core" "$MOCK_BATS_LOG"

	: >"$MOCK_BATS_LOG"
	run make -C "$REAL_ROOT" test-profiles
	[ "$status" -eq 0 ]
	grep -qx -- "--tap -r $REAL_ROOT/tests/profiles" "$MOCK_BATS_LOG"

	: >"$MOCK_BATS_LOG"
	run make -C "$REAL_ROOT" tests
	[ "$status" -eq 0 ]
	[ "$(wc -l <"$MOCK_BATS_LOG")" -eq 2 ]
	sed -n '1p' "$MOCK_BATS_LOG" | grep -qx -- "--tap -r $REAL_ROOT/tests/core"
	sed -n '2p' "$MOCK_BATS_LOG" | grep -qx -- "--tap -r $REAL_ROOT/tests/profiles"

	: >"$MOCK_BATS_LOG"
	MOCK_BATS_FAIL=1 run make -C "$REAL_ROOT" tests
	[ "$status" -ne 0 ]
	[[ "$output" == *"SUMMARY ERRORS TEST"* ]]
	[ "$(wc -l <"$MOCK_BATS_LOG")" -eq 1 ]
}
