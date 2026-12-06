#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# apt/pacman init requires a distro template; no built-in xbps fallback.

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

make_debian_template() {
	mkdir -p "$PNIX_ROOT/templates/debian"
	cat >"$PNIX_ROOT/templates/debian/pnix-profile.conf.template" <<'EOF'
NAME="__NAME__"
VERSION="9.9"
DESC="from template"
DEPS="
  foo
"
TAGS="pnix metapackage"
ARCH="all"
EOF
}

make_arch_template() {
	mkdir -p "$PNIX_ROOT/templates/arch"
	cat >"$PNIX_ROOT/templates/arch/pnix-profile.conf.template" <<'EOF'
NAME="__NAME__"
VERSION="9.9"
DESC="from template"
DEPS="
  foo
"
TAGS="pnix metapackage"
ARCH="any"
EOF
}

@test "init debian: missing template fails without creating a profile" {
	rm -rf "$PNIX_ROOT/templates/debian"
	run env PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt \
		"$PNIX_ROOT/drivers/apt/aptix-init.sh" -o myapp.conf
	[ "$status" -ne 0 ]
	[ ! -e "$PNIX_ROOT/cached_profiles/debian/myapp" ]
	[[ "$output" == *"pnix-profile.conf.template"* ]]
	[[ "$output" == *"templates/debian"* ]]
}

@test "init debian: pnix-init fails when the template is missing" {
	rm -rf "$PNIX_ROOT/templates/debian"
	run env PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt \
		"$PNIX_ROOT/bin/pnix-init.sh" -o myapp.conf
	[ "$status" -ne 0 ]
	[ ! -e "$PNIX_ROOT/cached_profiles/debian/myapp" ]
}

@test "init arch: missing template fails without creating a profile" {
	rm -rf "$PNIX_ROOT/templates/arch"
	run env PNIX_FORCE_DISTRO=arch PNIX_FORCE_BACKEND=pacman \
		"$PNIX_ROOT/drivers/pacman/pacmanix-init.sh" -o myapp.conf
	[ "$status" -ne 0 ]
	[ ! -e "$PNIX_ROOT/cached_profiles/arch/myapp" ]
	[[ "$output" == *"pnix-profile.conf.template"* ]]
	[[ "$output" == *"templates/arch"* ]]
}

@test "init arch: pnix-init fails when the template is missing" {
	rm -rf "$PNIX_ROOT/templates/arch"
	run env PNIX_FORCE_DISTRO=arch PNIX_FORCE_BACKEND=pacman \
		"$PNIX_ROOT/bin/pnix-init.sh" -o myapp.conf
	[ "$status" -ne 0 ]
	[ ! -e "$PNIX_ROOT/cached_profiles/arch/myapp" ]
}

@test "init debian: template is used and ARCH is all" {
	make_debian_template
	run env PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt \
		"$PNIX_ROOT/drivers/apt/aptix-init.sh" -o myapp.conf
	[ "$status" -eq 0 ]
	local conf="$PNIX_ROOT/cached_profiles/debian/myapp/myapp.conf"
	[ -f "$conf" ]
	grep -q '^VERSION="9.9"' "$conf"
	grep -q '^ARCH="all"' "$conf"
}

@test "init arch: template is used and ARCH is any" {
	make_arch_template
	run env PNIX_FORCE_DISTRO=arch PNIX_FORCE_BACKEND=pacman \
		"$PNIX_ROOT/drivers/pacman/pacmanix-init.sh" -o myapp.conf
	[ "$status" -eq 0 ]
	local conf="$PNIX_ROOT/cached_profiles/arch/myapp/myapp.conf"
	[ -f "$conf" ]
	grep -q '^VERSION="9.9"' "$conf"
	grep -q '^ARCH="any"' "$conf"
}

@test "init debian: generated profile builds with Architecture: all" {
	make_debian_template
	run env PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt \
		"$PNIX_ROOT/drivers/apt/aptix-init.sh" -o myapp.conf
	[ "$status" -eq 0 ]
	local conf="$PNIX_ROOT/cached_profiles/debian/myapp/myapp.conf"
	run env PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt \
		"$PNIX_ROOT/drivers/apt/aptix-install.sh" "$conf"
	[ "$status" -eq 0 ]
	local control="$BATS_TEST_TMPDIR/apt-control.pnix-deadbeef00-myapp"
	[ -f "$control" ]
	grep -q '^Architecture: all$' "$control"
}

@test "init help: no longer advertises a built-in fallback template" {
	run grep -n 'FALLBACK_TEMPLATE' \
		"$PNIX_ROOT/lang/en/help/drivers/apt/aptix-init.help" \
		"$PNIX_ROOT/lang/en/help/drivers/pacman/pacmanix-init.help"
	[ "$status" -eq 1 ]
}
