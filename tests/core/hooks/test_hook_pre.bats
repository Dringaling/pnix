#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Pre-install, pre-remove and pre-upgrade hooks.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export PNIX_UI=plain
}

teardown() {
	pnix_test_assert_clean_repo
}

make_conf() {
	local path="$1" name="${2:-myapp}" extra="${3:-}"
	mkdir -p "$(dirname "$path")"
	cat >"$path" <<EOF
NAME="$name"
VERSION="1.0"
DESC="test profile"
DEPS=""
TAGS="pnix"
$extra
EOF
}

make_hooks() {
	local path="$1" body="$2"
	cat >"$path" <<EOF
$body
EOF
}

install() {
	run "$PNIX_ROOT/bin/pnix-install.sh" "$@"
}

@test "hook pre: pre_install runs before the backend" {
	make_conf "$WORK/myapp.conf"
	make_hooks "$WORK/myapp-hooks.sh" \
		'pre_install() { touch "$BATS_TEST_TMPDIR/ready"; }'
	export MOCK_REQUIRE_FILE="$BATS_TEST_TMPDIR/ready"
	install "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/ready" ]
}

@test "hook pre: pre_install sees the phase and reason" {
	make_conf "$WORK/myapp.conf"
	make_hooks "$WORK/myapp-hooks.sh" \
		'pre_install() { printf "%s|%s|%s\n" "$PNIX_HOOK" "$PNIX_HOOK_PHASE" "$PNIX_HOOK_REASON" >"$BATS_TEST_TMPDIR/env"; }'
	install "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ "$(cat "$BATS_TEST_TMPDIR/env")" = "pre_install|install|fresh" ]
}

@test "hook pre: pre_install failure aborts and rolls back" {
	make_conf "$WORK/myapp.conf"
	make_hooks "$WORK/myapp-hooks.sh" 'pre_install() { return 1; }'
	install "$WORK/myapp.conf"
	[ "$status" -ne 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/backend-args" ] || ! grep -q 'xbps-install' "$BATS_TEST_TMPDIR/backend-args"
	[ ! -L "$PNIX_ROOT/profiles/void/myapp" ]
}

@test "hook pre: HOOKS_DISABLE skips pre_install" {
	make_conf "$WORK/myapp.conf" myapp 'HOOKS_DISABLE="pre_install"'
	make_hooks "$WORK/myapp-hooks.sh" \
		'pre_install() { touch "$BATS_TEST_TMPDIR/ran"; }'
	install "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "hook pre: up-to-date install skips the pre hook" {
	make_conf "$WORK/myapp.conf"
	make_hooks "$WORK/myapp-hooks.sh" \
		'pre_install() { printf "run\n" >>"$BATS_TEST_TMPDIR/runs"; }'
	install "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	export MOCK_PKG_INSTALLED=1
	export MOCK_PKG_VERSION="1.0.1700000000_1"
	install "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ "$(wc -l <"$BATS_TEST_TMPDIR/runs")" -eq 1 ]
}

@test "hook pre: a changed profile runs pre_upgrade instead" {
	make_conf "$WORK/myapp.conf"
	make_hooks "$WORK/myapp-hooks.sh" \
		'pre_install() { touch "$BATS_TEST_TMPDIR/fresh"; }
pre_upgrade() { printf "%s|%s\n" "$PNIX_HOOK" "$PNIX_HOOK_REASON" >"$BATS_TEST_TMPDIR/upgrade"; }'
	install "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	export MOCK_PKG_INSTALLED=1
	export MOCK_PKG_VERSION="1.0.1700000000_1"
	printf '\nDESC="changed"\n' >>"$WORK/myapp.conf"
	install --overwrite "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/fresh" ]
	[ "$(cat "$BATS_TEST_TMPDIR/upgrade")" = "pre_upgrade|upgrade" ]
}

@test "hook pre: FORCE at the same version reports reinstall" {
	make_conf "$WORK/myapp.conf"
	make_hooks "$WORK/myapp-hooks.sh" \
		'pre_upgrade() { printf "%s\n" "$PNIX_HOOK_REASON" >"$BATS_TEST_TMPDIR/reason"; }'
	install "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	export MOCK_PKG_INSTALLED=1
	export MOCK_PKG_VERSION="1.0.1700000000_1"
	printf '\nFORCE="true"\n' >>"$WORK/myapp.conf"
	install --overwrite "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ "$(cat "$BATS_TEST_TMPDIR/reason")" = "reinstall" ]
}

@test "hook pre: pre_remove runs before the backend" {
	mkdir -p "$PNIX_ROOT/cached_profiles/void/myapp"
	make_conf "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf"
	make_hooks "$PNIX_ROOT/cached_profiles/void/myapp/myapp-hooks.sh" \
		'pre_remove() { touch "$BATS_TEST_TMPDIR/ready"; }'
	ln -s "../../cached_profiles/void/myapp" "$PNIX_ROOT/profiles/void/myapp"
	export MOCK_PKG_INSTALLED=1
	export MOCK_REQUIRE_FILE="$BATS_TEST_TMPDIR/ready"
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/ready" ]
}

@test "hook pre: pre_remove failure keeps the package and record" {
	mkdir -p "$PNIX_ROOT/cached_profiles/void/myapp"
	make_conf "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf"
	make_hooks "$PNIX_ROOT/cached_profiles/void/myapp/myapp-hooks.sh" \
		'pre_remove() { return 1; }'
	ln -s "../../cached_profiles/void/myapp" "$PNIX_ROOT/profiles/void/myapp"
	cat >"$PNIX_ROOT/.pnix.state" <<STATE
PNIX_TOKEN=deadbeef00
BUILD pnix-deadbeef00-myapp aaa 1.0
STATE
	export MOCK_PKG_INSTALLED=1
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp
	[ "$status" -ne 0 ]
	! grep -q 'xbps-remove' "$BATS_TEST_TMPDIR/backend-args" 2>/dev/null
	grep -q 'BUILD pnix-deadbeef00-myapp ' "$PNIX_ROOT/.pnix.state"
}

@test "hook pre: HOOKS_DISABLE skips pre_remove" {
	mkdir -p "$PNIX_ROOT/cached_profiles/void/myapp"
	make_conf "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf" myapp 'HOOKS_DISABLE="pre_remove"'
	make_hooks "$PNIX_ROOT/cached_profiles/void/myapp/myapp-hooks.sh" \
		'pre_remove() { touch "$BATS_TEST_TMPDIR/ran"; }'
	ln -s "../../cached_profiles/void/myapp" "$PNIX_ROOT/profiles/void/myapp"
	export MOCK_PKG_INSTALLED=1
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "hook pre: -a continues after a pre_install failure" {
	local name
	for name in a b; do
		mkdir -p "$PNIX_ROOT/cached_profiles/void/$name"
		make_conf "$PNIX_ROOT/cached_profiles/void/$name/$name.conf" "$name"
		if [ "$name" = "a" ]; then
			make_hooks "$PNIX_ROOT/cached_profiles/void/$name/$name-hooks.sh" \
				'pre_install() { return 1; }'
		else
			make_hooks "$PNIX_ROOT/cached_profiles/void/$name/$name-hooks.sh" \
				'pre_install() { touch "$BATS_TEST_TMPDIR/b_ready"; }'
		fi
		ln -s "../../cached_profiles/void/$name" "$PNIX_ROOT/profiles/void/$name"
	done
	run "$PNIX_ROOT/bin/pnix-install.sh" -a
	[ "$status" -ne 0 ]
	[ -f "$BATS_TEST_TMPDIR/b_ready" ]
}

@test "hook pre: apt and pacman call pre_install" {
	local backend distro driver
	for backend in apt pacman; do
		if [ "$backend" = "apt" ]; then
			distro=debian
			driver="$PNIX_ROOT/drivers/apt/aptix-install.sh"
			export MOCK_DPKG_STATUS=1
		else
			distro=arch
			driver="$PNIX_ROOT/drivers/pacman/pacmanix-install.sh"
		fi
		rm -f "$BATS_TEST_TMPDIR/$backend.ran"
		make_conf "$WORK/$backend.conf" "$backend"
		make_hooks "$WORK/$backend-hooks.sh" \
			"pre_install() { touch \"\$BATS_TEST_TMPDIR/$backend.ran\"; }"
		run env PNIX_FORCE_DISTRO="$distro" PNIX_FORCE_BACKEND="$backend" "$driver" "$WORK/$backend.conf"
		[ "$status" -eq 0 ]
		[ -f "$BATS_TEST_TMPDIR/$backend.ran" ]
	done
}
