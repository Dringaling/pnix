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
	# Detection tests exercise os-release; drop the suite-wide overrides.
	unset PNIX_FORCE_DISTRO PNIX_FORCE_BACKEND
	export TMP_OS_RELEASE="$BATS_TEST_TMPDIR/os-release"
	# shellcheck source=../utils/detect.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/detect.sh
	source "$PNIX_ROOT/utils/detect.sh"
}

teardown() {
	pnix_test_assert_clean_repo
}

write_os_release() {
	printf '%s\n' "$@" >"$TMP_OS_RELEASE"
}

@test "detect: void -> xbps" {
	write_os_release 'ID=void'
	PNIX_OS_RELEASE="$TMP_OS_RELEASE" pnix_detect_env
	[ "$PNIX_DISTRO" = "void" ]
	[ "$PNIX_BACKEND" = "xbps" ]
}

@test "detect: debian -> apt" {
	write_os_release 'ID=debian'
	PNIX_OS_RELEASE="$TMP_OS_RELEASE" pnix_detect_env
	[ "$PNIX_DISTRO" = "debian" ]
	[ "$PNIX_BACKEND" = "apt" ]
}

@test "detect: ID_LIKE linuxmint -> apt" {
	write_os_release 'ID=linuxmint' 'ID_LIKE=ubuntu'
	PNIX_OS_RELEASE="$TMP_OS_RELEASE" pnix_detect_env
	[ "$PNIX_BACKEND" = "apt" ]
}

@test "detect: ID_LIKE antix -> apt" {
	write_os_release 'ID=antix' 'ID_LIKE=debian'
	PNIX_OS_RELEASE="$TMP_OS_RELEASE" pnix_detect_env
	[ "$PNIX_BACKEND" = "apt" ]
}

@test "detect: arch -> pacman" {
	write_os_release 'ID=arch'
	PNIX_OS_RELEASE="$TMP_OS_RELEASE" pnix_detect_env
	[ "$PNIX_BACKEND" = "pacman" ]
}

@test "detect: artix -> pacman" {
	write_os_release 'ID=artix'
	PNIX_OS_RELEASE="$TMP_OS_RELEASE" pnix_detect_env
	[ "$PNIX_BACKEND" = "pacman" ]
}

@test "detect: ID_LIKE with multiple tokens picks first supported" {
	write_os_release 'ID=unknown' 'ID_LIKE="debian ubuntu"'
	PNIX_OS_RELEASE="$TMP_OS_RELEASE" pnix_detect_env
	[ "$PNIX_BACKEND" = "apt" ]
}

@test "detect: PNIX_ROOT points to project root" {
	[ -d "$PNIX_ROOT/utils" ]
}

@test "detect: PNIX_FORCE_DISTRO and PNIX_FORCE_BACKEND override" {
	write_os_release 'ID=void'
	PNIX_OS_RELEASE="$TMP_OS_RELEASE" \
		PNIX_FORCE_DISTRO=arch \
		PNIX_FORCE_BACKEND=pacman \
		pnix_detect_env
	[ "$PNIX_DISTRO" = "arch" ]
	[ "$PNIX_BACKEND" = "pacman" ]
}

@test "detect: PNIX_FORCE_DISTRO alone infers backend" {
	write_os_release 'ID=debian'
	PNIX_OS_RELEASE="$TMP_OS_RELEASE" PNIX_FORCE_DISTRO=void pnix_detect_env
	[ "$PNIX_DISTRO" = "void" ]
	[ "$PNIX_BACKEND" = "xbps" ]
}

@test "detect: PNIX_FORCE_BACKEND alone keeps distro from os-release" {
	write_os_release 'ID=void'
	PNIX_OS_RELEASE="$TMP_OS_RELEASE" PNIX_FORCE_BACKEND=apt pnix_detect_env
	[ "$PNIX_DISTRO" = "void" ]
	[ "$PNIX_BACKEND" = "apt" ]
}

@test "detect: conflicting PNIX_FORCE_DISTRO and PNIX_FORCE_BACKEND errors" {
	write_os_release 'ID=void'
	run env PNIX_OS_RELEASE="$TMP_OS_RELEASE" \
		PNIX_FORCE_DISTRO=void \
		PNIX_FORCE_BACKEND=apt \
		bash -c "source '$PNIX_ROOT/utils/common.sh'; source '$PNIX_ROOT/utils/detect.sh'; pnix_detect_env"
	[ "$status" -ne 0 ]
}

@test "detect: missing os-release errors" {
	run env PNIX_OS_RELEASE="$BATS_TEST_TMPDIR/nonexistent" \
		bash -c "source '$PNIX_ROOT/utils/common.sh'; source '$PNIX_ROOT/utils/detect.sh'; pnix_detect_env"
	[ "$status" -ne 0 ]
}

@test "detect: unsupported distro errors" {
	write_os_release 'ID=fedora'
	run env PNIX_OS_RELEASE="$TMP_OS_RELEASE" \
		bash -c "source '$PNIX_ROOT/utils/common.sh'; source '$PNIX_ROOT/utils/detect.sh'; pnix_detect_env"
	[ "$status" -ne 0 ]
}

@test "detect: PNIX_FORCE_DISTRO with unsupported value errors" {
	write_os_release 'ID=void'
	run env PNIX_OS_RELEASE="$TMP_OS_RELEASE" \
		PNIX_FORCE_DISTRO=fedora \
		bash -c "source '$PNIX_ROOT/utils/common.sh'; source '$PNIX_ROOT/utils/detect.sh'; pnix_detect_env"
	[ "$status" -ne 0 ]
}

@test "detect: ID_LIKE with no supported token errors" {
	write_os_release 'ID=unknown' 'ID_LIKE="fedora rhel"'
	run env PNIX_OS_RELEASE="$TMP_OS_RELEASE" \
		bash -c "source '$PNIX_ROOT/utils/common.sh'; source '$PNIX_ROOT/utils/detect.sh'; pnix_detect_env"
	[ "$status" -ne 0 ]
}
