#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# install.sh detection and interactive linking of pnix-profiles under XDG.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export HOME="$BATS_TEST_TMPDIR/home"
	mkdir -p "$HOME"
	unset XDG_DATA_HOME XDG_CONFIG_HOME XDG_STATE_HOME PNIX_LOCAL_PROFILES_ROOT PNIX_CONFIG_FILE
	# Copy install.sh + scripts + vendor checksum stub into isolated cores dir
	CORES_DIR="$BATS_TEST_TMPDIR/isolated/cores"
	mkdir -p "$CORES_DIR/vendor"
	cp -a "$REAL_ROOT/install.sh" "$REAL_ROOT/bin" "$REAL_ROOT/utils" "$REAL_ROOT/scripts" "$REAL_ROOT/lang" "$CORES_DIR/"
	: >"$CORES_DIR/vendor/SHA256SUMS"
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "install-profiles: stays silent when sibling ../pnix-profiles exists" {
	mkdir -p "$BATS_TEST_TMPDIR/isolated/pnix-profiles/cached_profiles/void"
	run env PNIX_NO_PROMPT=1 bash "$CORES_DIR/install.sh" --copy --no-rc --no-configure --no-fonts
	[ "$status" -eq 0 ]
	[[ "$output" != *"pnix-profiles was not found"* ]]
	[ -d "$HOME/.local/share/pnix/pnix-profiles/cached_profiles/void" ]
}

@test "install-profiles: warns cleanly in non-interactive mode when pnix-profiles is missing" {
	run env PNIX_NO_PROMPT=1 PNIX_LANG=en bash "$CORES_DIR/install.sh" --copy --no-rc --no-configure --no-fonts
	[ "$status" -eq 0 ]
	[[ "$output" == *"pnix-profiles was not found"* ]]
}

@test "install-profiles: prompts on TTY and links valid user-provided pnix-profiles path" {
	local ext_profiles="$BATS_TEST_TMPDIR/custom-profiles"
	mkdir -p "$ext_profiles/cached_profiles/void"
	run bash -c '
    unset PNIX_NO_PROMPT
    export PNIX_ASSUME_TTY=1 PNIX_LANG=en
    printf "%s\n\n" "$2" | bash "$1/install.sh" --link --no-rc --no-configure --no-fonts
  ' _ "$CORES_DIR" "$ext_profiles"
	[ "$status" -eq 0 ]
	[ -L "$HOME/.local/share/pnix/pnix-profiles" ]
	[ "$(readlink -f "$HOME/.local/share/pnix/pnix-profiles")" = "$(readlink -f "$ext_profiles")" ]
}
