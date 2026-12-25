#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix-init creates profiles without enabling them.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	STUB="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB"
	cat >"$STUB/pnix-install" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_INSTALL_LOG:?}"
exit "${MOCK_INSTALL_RC:-0}"
EOF
	chmod +x "$STUB/pnix-install"
	export PNIX_INSTALL_BIN="$STUB/pnix-install"
	export MOCK_INSTALL_LOG="$BATS_TEST_TMPDIR/install.log"
	export PNIX_UI=plain
}

teardown() {
	pnix_test_assert_clean_repo
}

prompt_env() {
	unset PNIX_NO_PROMPT
	export PNIX_ASSUME_TTY=1
	export PNIX_UI=plain
	export PNIX_EDIT_AFTER_INIT=0
}

@test "init: new profile is cached but not enabled" {
	run "$PNIX_ROOT/bin/pnix-init.sh" myprofile
	[ "$status" -eq 0 ]
	[ -f "$PNIX_ROOT/local/cached_profiles/void/myprofile/myprofile.conf" ]
	[ -f "$PNIX_ROOT/local/cached_profiles/void/myprofile/myprofile-hooks.sh" ]
	[ -L "$PWD/myprofile" ]
	[ ! -L "$PNIX_ROOT/local/profiles/void/myprofile" ]
	[ ! -e "$PNIX_ROOT/local/profiles/void/myprofile" ]
}

@test "init: duplicate does not enable the profile" {
	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/base"
	cat >"$PNIX_ROOT/local/cached_profiles/void/base/base.conf" <<'EOF'
NAME="base"
VERSION="1.0"
DESC="base profile"
DEPS=""
TAGS="pnix"
EOF
	cat >"$PNIX_ROOT/local/cached_profiles/void/base/base-hooks.sh" <<'EOF'
post_install() { echo base; }
EOF
	run "$PNIX_ROOT/bin/pnix-init.sh" -d base -o copy.conf
	[ "$status" -eq 0 ]
	[ -f "$PNIX_ROOT/local/cached_profiles/void/copy/copy.conf" ]
	[ ! -L "$PNIX_ROOT/local/profiles/void/copy" ]
}

@test "init: migrate does not enable the profile" {
	cat >"$WORK/work.conf" <<'EOF'
NAME=work
VERSION=1.0
DESC=test
DEPS=""
TAGS="pnix"
EOF
	run "$PNIX_ROOT/bin/pnix-init.sh"
	[ "$status" -eq 0 ]
	[ -f "$PNIX_ROOT/local/cached_profiles/void/work/work.conf" ]
	[ -L "$WORK/work" ]
	[ ! -L "$PNIX_ROOT/local/profiles/void/work" ]
}

@test "init: non-interactive skips install and prints the hint" {
	export PNIX_NO_PROMPT=1
	run "$PNIX_ROOT/bin/pnix-init.sh" myprofile
	[ "$status" -eq 0 ]
	[ ! -s "$MOCK_INSTALL_LOG" ]
	[ ! -L "$PNIX_ROOT/local/profiles/void/myprofile" ]
	[[ "$output" == *"pnix-install myprofile"* ]]
}

@test "init: interactive Enter defaults to no install" {
	prompt_env
	run bash -c 'printf "\n" | "$1/bin/pnix-init.sh" myprofile' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ ! -s "$MOCK_INSTALL_LOG" ]
	[ ! -L "$PNIX_ROOT/local/profiles/void/myprofile" ]
}

@test "init: interactive yes installs the profile" {
	prompt_env
	run bash -c 'printf "y\n" | "$1/bin/pnix-init.sh" --full myprofile' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	grep -q -- '-y myprofile' "$MOCK_INSTALL_LOG"
}

@test "init: install failure keeps the profile cached and disabled" {
	prompt_env
	export MOCK_INSTALL_RC=1
	run bash -c 'printf "y\n" | "$1/bin/pnix-init.sh" --full myprofile' _ "$PNIX_ROOT"
	[ "$status" -ne 0 ]
	[ -f "$PNIX_ROOT/local/cached_profiles/void/myprofile/myprofile.conf" ]
	[ ! -L "$PNIX_ROOT/local/profiles/void/myprofile" ]
}

@test "init: custom -o does not enable the profile" {
	run "$PNIX_ROOT/bin/pnix-init.sh" -o custom.conf
	[ "$status" -eq 0 ]
	[ -f "$PNIX_ROOT/local/cached_profiles/void/custom/custom.conf" ]
	[ ! -L "$PNIX_ROOT/local/profiles/void/custom" ]
}

@test "init: apt backend does not enable the profile" {
	PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt \
		run "$PNIX_ROOT/bin/pnix-init.sh" myprofile
	[ "$status" -eq 0 ]
	[ -f "$PNIX_ROOT/local/cached_profiles/debian/myprofile/myprofile.conf" ]
	[ ! -L "$PNIX_ROOT/local/profiles/debian/myprofile" ]
}

@test "init: pacman backend does not enable the profile" {
	PNIX_FORCE_DISTRO=arch PNIX_FORCE_BACKEND=pacman \
		run "$PNIX_ROOT/bin/pnix-init.sh" myprofile
	[ "$status" -eq 0 ]
	[ -f "$PNIX_ROOT/local/cached_profiles/arch/myprofile/myprofile.conf" ]
	[ ! -L "$PNIX_ROOT/local/profiles/arch/myprofile" ]
}

@test "create: direct pnix-create-profile still enables the profile" {
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" --no-install --tags cli myprofile a
	[ "$status" -eq 0 ]
	[ -L "$PNIX_ROOT/local/profiles/void/myprofile" ]
}
