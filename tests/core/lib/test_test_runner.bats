#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Makefile, scripts/test-runner.sh, check-profiles.sh, and catalog-check.sh routing
# across core groups, backend drivers (xbps/apt/pacman), and distro profiles.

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

@test "make test-drivers defaults to detected host backend and supports all/explicit/DRIVER=" {
	# Host default via os-release (linuxmint -> apt) without PNIX_FORCE_*.
	local osrel="$BATS_TEST_TMPDIR/os-release"
	printf 'ID=linuxmint\nID_LIKE=ubuntu\n' >"$osrel"
	env -u PNIX_FORCE_DISTRO -u PNIX_FORCE_BACKEND PNIX_OS_RELEASE="$osrel" \
		make -C "$REAL_ROOT" test-drivers
	grep -qx -- "--tap -r $REAL_ROOT/tests/drivers/apt" "$MOCK_BATS_LOG"

	# Positional `all` does not trigger default `all:` Makefile rule.
	: >"$MOCK_BATS_LOG"
	run make -C "$REAL_ROOT" test-drivers all
	[ "$status" -eq 0 ]
	[[ "$output" != *"Dùng 'make install'"* ]]
	grep -qx -- "--tap -r $REAL_ROOT/tests/drivers/xbps $REAL_ROOT/tests/drivers/apt $REAL_ROOT/tests/drivers/pacman" "$MOCK_BATS_LOG"

	# ALL=1 and DRIVER= variants.
	: >"$MOCK_BATS_LOG"
	run make -C "$REAL_ROOT" test-drivers ALL=1
	[ "$status" -eq 0 ]
	grep -qx -- "--tap -r $REAL_ROOT/tests/drivers/xbps $REAL_ROOT/tests/drivers/apt $REAL_ROOT/tests/drivers/pacman" "$MOCK_BATS_LOG"

	: >"$MOCK_BATS_LOG"
	run make -C "$REAL_ROOT" test-drivers pacman
	[ "$status" -eq 0 ]
	grep -qx -- "--tap -r $REAL_ROOT/tests/drivers/pacman" "$MOCK_BATS_LOG"

	: >"$MOCK_BATS_LOG"
	run make -C "$REAL_ROOT" test-driver DRIVER=xbps
	[ "$status" -eq 0 ]
	grep -qx -- "--tap -r $REAL_ROOT/tests/drivers/xbps" "$MOCK_BATS_LOG"
}

@test "make test-driver missing, all, or unknown backend fails loudly" {
	run make -C "$REAL_ROOT" test-driver
	[ "$status" -ne 0 ]
	[[ "$output" == *"requires a backend name"* ]]

	run make -C "$REAL_ROOT" test-driver all
	[ "$status" -ne 0 ]
	[[ "$output" == *"make test-drivers all"* ]]

	run make -C "$REAL_ROOT" test-driver dnf
	[ "$status" -ne 0 ]
	[[ "$output" == *"unknown"* ]]
	[ ! -s "$MOCK_BATS_LOG" ]
}

@test "make test-profiles defaults to host distro, supports all/explicit, and skips empty supported distros cleanly" {
	# Host default (void from helper) runs tests/profiles/void only.
	run make -C "$REAL_ROOT" test-profiles
	[ "$status" -eq 0 ]
	grep -qx -- "--tap -r $REAL_ROOT/tests/profiles/void" "$MOCK_BATS_LOG"

	# Positional `all` and ALL=1 run full tests/profiles without triggering `all:` rule.
	: >"$MOCK_BATS_LOG"
	run make -C "$REAL_ROOT" test-profiles all
	[ "$status" -eq 0 ]
	[[ "$output" != *"Dùng 'make install'"* ]]
	grep -qx -- "--tap -r $REAL_ROOT/tests/profiles" "$MOCK_BATS_LOG"

	: >"$MOCK_BATS_LOG"
	run make -C "$REAL_ROOT" test-profiles ALL=1
	[ "$status" -eq 0 ]
	grep -qx -- "--tap -r $REAL_ROOT/tests/profiles" "$MOCK_BATS_LOG"

	# Supported distro with no profiles/tests yet exits 0 with [INFO].
	: >"$MOCK_BATS_LOG"
	run make -C "$REAL_ROOT" test-profiles mint
	[ "$status" -eq 0 ]
	[[ "$output" == *"No profiles or BATS suites yet for distro 'mint'"* ]]
	[ ! -s "$MOCK_BATS_LOG" ]

	# Unsupported/bogus distro fails loudly.
	run make -C "$REAL_ROOT" test-profiles bogus_distro_xyz
	[ "$status" -ne 0 ]
	[[ "$output" == *"unknown distro"* ]]
}

@test "make test-profile resolves host distro and explicit <distro>/<name> cleanly" {
	run make -C "$REAL_ROOT" test-profile tmux
	[ "$status" -eq 0 ]
	local line
	line="$(cat "$MOCK_BATS_LOG")"
	[[ "$line" == *"--tap "* ]]
	[[ "$line" == *"$REAL_ROOT/tests/profiles/void/tmux/test_profile_tmux.bats"* ]]
	[[ "$line" == *"$REAL_ROOT/tests/profiles/void/tmux/test_profile_tailscale_login.bats"* ]]
	[[ "$line" != *"sys-utilities"* ]]

	: >"$MOCK_BATS_LOG"
	run make -C "$REAL_ROOT" test-profile void/tmux
	[ "$status" -eq 0 ]
	grep -q "tests/profiles/void/tmux/test_profile_tmux.bats" "$MOCK_BATS_LOG"

	# Cross-distro local profile without BATS tests.
	local mint_prof="$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/mint/demo"
	mkdir -p "$mint_prof"
	cat >"$mint_prof/demo.conf" <<'EOF'
NAME="demo"
EOF
	: >"$MOCK_BATS_LOG"
	run make -C "$REAL_ROOT" test-profile mint/demo
	[ "$status" -eq 0 ]
	[[ "$output" == *"No BATS suite yet for profile 'mint/demo'"* ]]
	[ ! -s "$MOCK_BATS_LOG" ]

	# Asking for void-only profile while distro is debian suggests void/tmux.
	PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt \
		run make -C "$REAL_ROOT" test-profile tmux
	[ "$status" -ne 0 ]
	[[ "$output" == *"unknown profile"* ]]
	[[ "$output" == *"void/tmux"* ]]
}

@test "make test-profile missing or unknown profile fails early without running BATS" {
	run make -C "$REAL_ROOT" test-profile
	[ "$status" -ne 0 ]
	[[ "$output" == *"Profiles with BATS suites:"* ]]
	[[ "$output" == *"void/tmux"* ]]

	run make -C "$REAL_ROOT" test-profile void/bogus_profile_xyz
	[ "$status" -ne 0 ]
	[[ "$output" == *"unknown profile"* ]]
	[ ! -s "$MOCK_BATS_LOG" ]
}

@test "make test-host and make tests run expected layered pipelines and propagate failures" {
	run make -C "$REAL_ROOT" test-host
	[ "$status" -eq 0 ]
	[ "$(wc -l <"$MOCK_BATS_LOG")" -eq 3 ]
	sed -n '1p' "$MOCK_BATS_LOG" | grep -qx -- "--tap -r $REAL_ROOT/tests/core"
	sed -n '2p' "$MOCK_BATS_LOG" | grep -qx -- "--tap -r $REAL_ROOT/tests/drivers/xbps"
	sed -n '3p' "$MOCK_BATS_LOG" | grep -qx -- "--tap -r $REAL_ROOT/tests/profiles/void"

	: >"$MOCK_BATS_LOG"
	run make -C "$REAL_ROOT" tests
	[ "$status" -eq 0 ]
	[ "$(wc -l <"$MOCK_BATS_LOG")" -eq 3 ]
	sed -n '1p' "$MOCK_BATS_LOG" | grep -qx -- "--tap -r $REAL_ROOT/tests/core"
	sed -n '2p' "$MOCK_BATS_LOG" | grep -qx -- "--tap -r $REAL_ROOT/tests/drivers/xbps $REAL_ROOT/tests/drivers/apt $REAL_ROOT/tests/drivers/pacman"
	sed -n '3p' "$MOCK_BATS_LOG" | grep -qx -- "--tap -r $REAL_ROOT/tests/profiles"

	: >"$MOCK_BATS_LOG"
	MOCK_BATS_FAIL=1 run make -C "$REAL_ROOT" tests
	[ "$status" -ne 0 ]
	[[ "$output" == *"SUMMARY ERRORS TEST"* ]]
	[ "$(wc -l <"$MOCK_BATS_LOG")" -eq 1 ]
}

@test "check-profiles.sh --distro and catalog-check.sh --distro isolate failures per distro" {
	local root="$BATS_TEST_TMPDIR/profiles-root"
	mkdir -p \
		"$root/cached_profiles/void/goodprof" \
		"$root/cached_profiles/debian/badprof" \
		"$root/catalog/void" "$root/catalog/debian"
	cat >"$root/cached_profiles/void/goodprof/goodprof.conf" <<'EOF'
NAME="goodprof"
VERSION="1.0_1"
DESC="Valid void profile"
DEPS="curl"
TAGS="pkg"
EOF
	# Intentionally malformed debian profile (wrong NAME).
	cat >"$root/cached_profiles/debian/badprof/badprof.conf" <<'EOF'
NAME="wrongname"
EOF
	printf 'name\trepo_id\tdesc\tnote\ttags\trepo_url\tlong_desc\npkg-a\tvoid\tGood package\t\tpkg\t\t\n' >"$root/catalog/void/void-official.tsv"
	printf 'broken-only-two-cols\n' >"$root/catalog/debian/debian-official.tsv"

	run "$REAL_ROOT/scripts/check-profiles.sh" --distro void "$root"
	[ "$status" -eq 0 ]

	run "$REAL_ROOT/scripts/check-profiles.sh" --distro debian "$root"
	[ "$status" -ne 0 ]

	run "$REAL_ROOT/scripts/check-profiles.sh" "$root"
	[ "$status" -ne 0 ]

	PNIX_PROFILES_ROOT="$root" run "$REAL_ROOT/scripts/catalog-check.sh" --distro void
	[ "$status" -eq 0 ]

	PNIX_PROFILES_ROOT="$root" run "$REAL_ROOT/scripts/catalog-check.sh" --distro debian
	[ "$status" -ne 0 ]

	PNIX_PROFILES_ROOT="$root" run "$REAL_ROOT/scripts/catalog-check.sh"
	[ "$status" -ne 0 ]
}
