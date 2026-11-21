#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix-update-profile: merge, replace, diff, backup and install prompt.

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
	mkdir -p "$PNIX_ROOT/cached_profiles/void/office" "$PNIX_ROOT/unused/void/old"
	make_conf "$PNIX_ROOT/cached_profiles/void/office/office.conf" office "git"
	make_conf "$PNIX_ROOT/unused/void/old/old.conf" old "git"
	STUB="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB"
	cat >"$STUB/pnix-install" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_INSTALL_LOG:?}"
exit 0
EOF
	chmod +x "$STUB/pnix-install"
	export PNIX_INSTALL_BIN="$STUB/pnix-install"
	export MOCK_INSTALL_LOG="$BATS_TEST_TMPDIR/install.log"
}

teardown() {
	pnix_test_assert_clean_repo
}

make_conf() {
	local path="$1" name="$2" deps="$3"
	cat >"$path" <<EOF
NAME="$name"
VERSION="1.0_1"
DESC="Test profile"
DEPS="
  $deps
"
TAGS="pnix metapackage"
EOF
}

@test "update: merge is the default" {
	run "$PNIX_ROOT/bin/pnix-update-profile.sh" --yes --no-install office vim
	[ "$status" -eq 0 ]
	conf="$PNIX_ROOT/cached_profiles/void/office/office.conf"
	[ "$(pnix_profile_read_deps "$conf")" = $'git\nvim' ]
}

@test "update: --replace replaces the whole DEPS block" {
	run "$PNIX_ROOT/bin/pnix-update-profile.sh" --yes --no-install --replace office vim
	[ "$status" -eq 0 ]
	conf="$PNIX_ROOT/cached_profiles/void/office/office.conf"
	[ "$(pnix_profile_read_deps "$conf")" = "vim" ]
}

@test "update: --dry-run does not write" {
	run "$PNIX_ROOT/bin/pnix-update-profile.sh" --yes --no-install --dry-run office vim
	[ "$status" -eq 0 ]
	conf="$PNIX_ROOT/cached_profiles/void/office/office.conf"
	[ "$(pnix_profile_read_deps "$conf")" = "git" ]
	[[ "$output" == *"vim"* ]]
}

@test "update: no-op reports no changes" {
	run "$PNIX_ROOT/bin/pnix-update-profile.sh" --yes --no-install office git
	[ "$status" -eq 0 ]
	[[ "$output" == *"No changes"* ]]
}

@test "update: creates a backup by default and --no-backup skips it" {
	run "$PNIX_ROOT/bin/pnix-update-profile.sh" --yes --no-install office vim
	[ "$status" -eq 0 ]
	conf="$PNIX_ROOT/cached_profiles/void/office/office.conf"
	[ -f "${conf}.bak" ]
	rm -f "${conf}.bak"
	run "$PNIX_ROOT/bin/pnix-update-profile.sh" --yes --no-install --no-backup office zsh
	[ "$status" -eq 0 ]
	[ ! -f "${conf}.bak" ]
}

@test "update: refuses unused and missing profiles" {
	run "$PNIX_ROOT/bin/pnix-update-profile.sh" --yes --no-install old vim
	[ "$status" -eq 1 ]
	[[ "$output" == *"not in cached_profiles/profiles"* ]]

	run "$PNIX_ROOT/bin/pnix-update-profile.sh" --yes --no-install missing vim
	[ "$status" -eq 1 ]
}

@test "update: requires packages unless --allow-empty" {
	run "$PNIX_ROOT/bin/pnix-update-profile.sh" --yes --no-install office
	[ "$status" -eq 1 ]
	[[ "$output" == *"No packages selected"* ]]

	run "$PNIX_ROOT/bin/pnix-update-profile.sh" --yes --no-install --replace --allow-empty office
	[ "$status" -eq 0 ]
	conf="$PNIX_ROOT/cached_profiles/void/office/office.conf"
	[ -z "$(pnix_profile_read_deps "$conf")" ]
}

@test "update: reads packages from a file" {
	printf '# comment\nvim\n\nzsh\n' >"$BATS_TEST_TMPDIR/packages.txt"
	run "$PNIX_ROOT/bin/pnix-update-profile.sh" --yes --no-install --from-file "$BATS_TEST_TMPDIR/packages.txt" office
	[ "$status" -eq 0 ]
	conf="$PNIX_ROOT/cached_profiles/void/office/office.conf"
	[ "$(pnix_profile_read_deps "$conf")" = $'git\nvim\nzsh' ]
}

@test "update: --no-install never calls pnix-install" {
	run "$PNIX_ROOT/bin/pnix-update-profile.sh" --yes --no-install office vim
	[ "$status" -eq 0 ]
	[ ! -s "$MOCK_INSTALL_LOG" ]
}

@test "update: --yes installs after writing" {
	run "$PNIX_ROOT/bin/pnix-update-profile.sh" --yes office vim
	[ "$status" -eq 0 ]
	grep -q -- '-y office' "$MOCK_INSTALL_LOG"
}
