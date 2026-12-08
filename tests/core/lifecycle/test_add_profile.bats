#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix-add-profile: merge alias and --replace rejection.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/list.sh
	source "$PNIX_ROOT/utils/list.sh"
	# shellcheck source=../utils/profile.sh
	source "$PNIX_ROOT/utils/profile.sh"
	export PNIX_DISTRO=void
	export PNIX_UI=plain
	mkdir -p "$PNIX_ROOT/cached_profiles/void/office"
	cat >"$PNIX_ROOT/cached_profiles/void/office/office.conf" <<'EOF'
NAME="office"
VERSION="1.0_1"
DESC="Office profile"
DEPS="
  git
"
TAGS="pnix metapackage"
EOF
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "add: merges packages into an existing profile" {
	run "$PNIX_ROOT/bin/pnix-add-profile.sh" --yes --no-install office vim
	[ "$status" -eq 0 ]
	conf="$PNIX_ROOT/cached_profiles/void/office/office.conf"
	[ "$(pnix_profile_read_deps "$conf")" = $'git\nvim' ]
}

@test "add: rejects --replace" {
	run "$PNIX_ROOT/bin/pnix-add-profile.sh" --yes --no-install --replace office vim
	[ "$status" -eq 1 ]
	[[ "$output" == *"Unknown option"* ]]
}

@test "add: missing profile fails" {
	run "$PNIX_ROOT/bin/pnix-add-profile.sh" --yes --no-install missing vim
	[ "$status" -eq 1 ]
}

@test "add: --dry-run does not write" {
	run "$PNIX_ROOT/bin/pnix-add-profile.sh" --yes --no-install --dry-run office vim
	[ "$status" -eq 0 ]
	conf="$PNIX_ROOT/cached_profiles/void/office/office.conf"
	[ "$(pnix_profile_read_deps "$conf")" = "git" ]
}

@test "add: help exits zero" {
	run "$PNIX_ROOT/bin/pnix-add-profile.sh" --help
	[ "$status" -eq 0 ]
	[[ "$output" == *"pnix-add-profile"* ]]
}

@test "add: preserves PNIX_PROFILE_MODE=add during autocheck and unsets afterward" {
	local trace="$BATS_TEST_TMPDIR/env.trace"
	local mock_git="$BATS_TEST_TMPDIR/mock-git"
	cat >"$mock_git" <<EOF
#!/usr/bin/env bash
printf 'autocheck:%s\n' "\${PNIX_PROFILE_MODE-<unset>}" >> "$trace"
exit 1
EOF
	chmod +x "$mock_git"

	cat >"$PNIX_ROOT/bin/pnix-install.sh" <<EOF
#!/usr/bin/env bash
printf 'after:%s\n' "\${PNIX_PROFILE_MODE-<unset>}" >> "$trace"
exit 0
EOF
	chmod +x "$PNIX_ROOT/bin/pnix-install.sh"

	export PNIX_SELF_UPDATE_CHECK=1
	export PNIX_NO_SELF_UPDATE_CHECK=0
	export PNIX_GIT_BIN="$mock_git"
	export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"

	run "$PNIX_ROOT/bin/pnix-add-profile.sh" --yes office vim
	[ "$status" -eq 0 ]
	grep -qx 'autocheck:add' "$trace"
	grep -qx 'after:<unset>' "$trace"
}
