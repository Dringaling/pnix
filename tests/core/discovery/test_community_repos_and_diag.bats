#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Module 211: community REPOS, WARNING, actions field resolution, and xbps exit-19 diagnostics.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/profile.sh
	source "$PNIX_ROOT/utils/profile.sh"
	# shellcheck source=../utils/actions.sh
	source "$PNIX_ROOT/utils/actions.sh"
	export PNIX_LANG=en
	export PNIX_DISTRO=void
	export PNIX_BACKEND=xbps
	export PNIX_NO_PROMPT=1
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "repos: normalize strips repository= prefix, trailing slashes, and dedupes" {
	run pnix_profile_normalize_repos "repository=https://a.example/x86_64/, https://b.example/ https://a.example/x86_64"
	[ "$status" -eq 0 ]
	[ "${#lines[@]}" -eq 2 ]
	[ "${lines[0]}" = "https://a.example/x86_64" ]
	[ "${lines[1]}" = "https://b.example" ]
}

@test "repos: write_repos replace uncomments REPOS and sets default WARNING" {
	local conf="$BATS_TEST_TMPDIR/demo.conf"
	cat >"$conf" <<'EOF'
NAME="demo"
VERSION="1.0_1"
DESC="Demo"
DEPS="bitwarden"
# REPOS="https://example.org/x86_64"
# WARNING="placeholder"
TAGS="password"
EOF
	run pnix_profile_write_repos "$conf" replace "https://repo.d77void.example/x86_64/"
	[ "$status" -eq 0 ]
	grep -qx 'REPOS="https://repo.d77void.example/x86_64"' "$conf"
	grep -q '^WARNING="This profile installs packages from third-party repositories' "$conf"
	[ "$(grep -c '^REPOS=' "$conf")" -eq 1 ]
}

@test "repos: write_repos merge dedupes and preserves custom WARNING" {
	local conf="$BATS_TEST_TMPDIR/demo.conf"
	cat >"$conf" <<'EOF'
NAME="demo"
VERSION="1.0_1"
DESC="Demo"
DEPS="bitwarden"
REPOS="https://a.example"
WARNING="Custom notice."
TAGS="password"
EOF
	run pnix_profile_write_repos "$conf" merge "https://b.example" "https://a.example/"
	[ "$status" -eq 0 ]
	grep -qx 'REPOS="https://a.example https://b.example"' "$conf"
	grep -qx 'WARNING="Custom notice."' "$conf"
}

@test "repos CLI: create, update merge, update --replace (with/without --repos), and add-profile" {
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" foo --tags password --packages bitwarden --repos "https://r1.example/x86_64/" --no-enable --no-install --dry-run
	[ "$status" -eq 0 ]
	[[ "$output" == *"REPOS: https://r1.example/x86_64"* ]]

	run "$PNIX_ROOT/bin/pnix-create-profile.sh" foo --tags password --packages bitwarden --repos "https://r1.example/x86_64/" --no-enable --no-install
	[ "$status" -eq 0 ]
	local conf="$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/foo/foo.conf"
	grep -qx 'REPOS="https://r1.example/x86_64"' "$conf"
	grep -q '^WARNING=' "$conf"

	run "$PNIX_ROOT/bin/pnix-update-profile.sh" foo --packages pkg2 --repos "https://r2.example" -y --no-install
	[ "$status" -eq 0 ]
	grep -qx 'REPOS="https://r1.example/x86_64 https://r2.example"' "$conf"

	run "$PNIX_ROOT/bin/pnix-update-profile.sh" foo --replace --packages pkg2 -y --no-install
	[ "$status" -eq 0 ]
	grep -qx 'REPOS="https://r1.example/x86_64 https://r2.example"' "$conf"

	run "$PNIX_ROOT/bin/pnix-update-profile.sh" foo --replace --packages pkg2 --repos "https://r3.example" -y --no-install
	[ "$status" -eq 0 ]
	grep -qx 'REPOS="https://r3.example"' "$conf"

	run "$PNIX_ROOT/bin/pnix-add-profile.sh" foo --packages pkg3 --repos "https://r4.example" -y --no-install
	[ "$status" -eq 0 ]
	grep -qx 'REPOS="https://r3.example https://r4.example"' "$conf"
}

@test "actions: resolves community repo_url via pnix-core field, dedupes, and aborts on missing URL" {
	local stub="$BATS_TEST_TMPDIR/pnix-core-stub"
	cat >"$stub" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "field" ]; then
  for arg in "$@"; do
    case "$arg" in
      community:missing:badrepo) exit 1 ;;
      community:bitwarden:d77void) printf 'https://repo.d77void.example/x86_64\n' ;;
      community:pkg2:d77void) printf 'https://repo.d77void.example/x86_64\n' ;;
    esac
  done
  exit 0
fi
exit 1
EOF
	chmod +x "$stub"
	export PNIX_CORE_BIN="$stub"

	run pnix_actions_resolve_repos "community:bitwarden:d77void" "community:pkg2:d77void" "void:tmux"
	[ "$status" -eq 0 ]
	[ "$output" = "https://repo.d77void.example/x86_64" ]

	run pnix_actions_resolve_repos "void:tmux"
	[ "$status" -eq 0 ]
	[ -z "$output" ]

	run pnix_actions_resolve_repos "community:missing:badrepo"
	[ "$status" -eq 1 ]
	[[ "$output" == *"Could not resolve community repository URL"* ]]
}

@test "xbpsix-install: diagnoses exit 19 MISSING deps with community hint and generic fallback" {
	local err_log="$BATS_TEST_TMPDIR/xbps.err"
	local stub="$BATS_TEST_TMPDIR/pnix-core-stub"
	cat >"$stub" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "query" ]; then
  printf 'community\tbitwarden\tPassword manager\t-\tpassword\td77void\n'
  exit 0
fi
if [ "${1:-}" = "field" ]; then
  printf 'https://repo.d77void.example/x86_64\n'
  exit 0
fi
exit 1
EOF
	chmod +x "$stub"
	export PNIX_CORE_BIN="$stub"

	printf 'MISSING: bitwarden>=0\nERROR: Transaction aborted due to unresolved dependencies.\n' >"$err_log"

	run bash -c '
		set -Eeuo pipefail
		source "$1/utils/common.sh"
		pnix_msg_reload
		eval "$(sed -n "/^diagnose_xbps_install_failure()/,/^}/p" "$1/drivers/xbps/xbpsix-install.sh")"
		diagnose_xbps_install_failure 19 "$2"
	' _ "$PNIX_ROOT" "$err_log"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Unresolved package dependency(ies): bitwarden"* ]]
	[[ "$output" == *"d77void"* ]]
	[[ "$output" == *"https://repo.d77void.example/x86_64"* ]]

	printf 'MISSING: nonexistent-pkg>=0\n' >"$err_log"
	run bash -c '
		set -Eeuo pipefail
		source "$1/utils/common.sh"
		pnix_msg_reload
		eval "$(sed -n "/^diagnose_xbps_install_failure()/,/^}/p" "$1/drivers/xbps/xbpsix-install.sh")"
		diagnose_xbps_install_failure 19 "$2"
	' _ "$PNIX_ROOT" "$err_log"
	[ "$status" -eq 0 ]
	[[ "$output" == *"nonexistent-pkg"* ]]
	[[ "$output" == *"Check REPOS URLs"* ]]

	printf 'Some unrelated error\n' >"$err_log"
	run bash -c '
		set -Eeuo pipefail
		source "$1/utils/common.sh"
		pnix_msg_reload
		eval "$(sed -n "/^diagnose_xbps_install_failure()/,/^}/p" "$1/drivers/xbps/xbpsix-install.sh")"
		diagnose_xbps_install_failure 1 "$2"
	' _ "$PNIX_ROOT" "$err_log"
	[ "$status" -eq 0 ]
	[ -z "$output" ]
}
