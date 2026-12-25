#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Regression tests for the module 57 overlay audit: enabled state must live only
# in local/profiles/, links must be relative, and -u must never archive upstream.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export PNIX_PROFILES_ROOT="$BATS_TEST_TMPDIR/profiles"
	export PNIX_LOCAL_PROFILES_ROOT="$PNIX_PROFILES_ROOT/local"
	export PNIX_DISTRO=void
	mkdir -p \
		"$PNIX_PROFILES_ROOT/cached_profiles/void" \
		"$PNIX_PROFILES_ROOT/profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/unused/void"
	git init -q "$PNIX_PROFILES_ROOT"
	git -C "$PNIX_PROFILES_ROOT" config user.name Test
	git -C "$PNIX_PROFILES_ROOT" config user.email test@example.com
}

teardown() {
	pnix_test_assert_clean_repo
}

make_profile() {
	local dir="$1" name="$2" desc="${3:-test profile}"
	mkdir -p "$dir"
	cat >"$dir/${name}.conf" <<EOF
NAME="${name}"
VERSION="1.0"
DESC="${desc}"
DEPS=""
TAGS="pnix"
EOF
}

local_link() {
	printf '%s\n' "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/${1:-}"
}

@test "audit: gc normalizes a real local entry with a relative link" {
	cat >"$PNIX_LOCAL_PROFILES_ROOT/profiles/void/foo.conf" <<'EOF'
NAME="foo"
VERSION="1.0"
DESC="foo"
DEPS=""
TAGS="pnix"
EOF
	run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]
	[ -L "$(local_link foo)" ]
	[ "$(readlink "$(local_link foo)")" = "../../cached_profiles/void/foo" ]
}

@test "audit: gc ignores a root profiles/ entry and uses local only" {
	make_profile "$PNIX_PROFILES_ROOT/cached_profiles/void/office" office
	make_profile "$PNIX_PROFILES_ROOT/cached_profiles/void/foo" foo
	ln -s "../../cached_profiles/void/office" "$PNIX_PROFILES_ROOT/profiles/void/office"
	ln -s "../../../cached_profiles/void/foo" "$(local_link foo)"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-foo-1.0_1 pnix-deadbeef00-office-1.0_1"
	run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]
	grep -q -- '--active-list=.*pnix-deadbeef00-foo' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q -- '--active-list=.*pnix-deadbeef00-office' "$BATS_TEST_TMPDIR/backend-args"
}

@test "audit: install links an upstream profile relatively" {
	make_profile "$PNIX_PROFILES_ROOT/cached_profiles/void/office" office
	git -C "$PNIX_PROFILES_ROOT" add -A
	git -C "$PNIX_PROFILES_ROOT" commit -q -m upstream
	run "$PNIX_ROOT/bin/pnix-install.sh" office
	[ "$status" -eq 0 ]
	[ "$(readlink "$(local_link office)")" = "../../../cached_profiles/void/office" ]
	[ "$(readlink -f "$(local_link office)")" = \
		"$(readlink -f "$PNIX_PROFILES_ROOT/cached_profiles/void/office")" ]
}

@test "audit: create links the local definition relatively" {
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" foo --tags cli --no-install --yes --allow-empty
	[ "$status" -eq 0 ]
	[ -L "$(local_link foo)" ]
	[ "$(readlink "$(local_link foo)")" = "../../cached_profiles/void/foo" ]
}

@test "audit: remove -u never archives an upstream definition" {
	make_profile "$PNIX_PROFILES_ROOT/cached_profiles/void/office" office
	git -C "$PNIX_PROFILES_ROOT" add -A
	git -C "$PNIX_PROFILES_ROOT" commit -q -m upstream
	ln -s "../../../cached_profiles/void/office" "$(local_link office)"
	run "$PNIX_ROOT/bin/pnix-remove.sh" -u office
	[ "$status" -eq 0 ]
	[ ! -L "$(local_link office)" ]
	[ -f "$PNIX_PROFILES_ROOT/cached_profiles/void/office/office.conf" ]
	[ ! -e "$PNIX_LOCAL_PROFILES_ROOT/unused/void/office" ]
}

@test "audit: remove -u still archives a local definition" {
	make_profile "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/localapp" localapp
	ln -s "../../cached_profiles/void/localapp" "$(local_link localapp)"
	run "$PNIX_ROOT/bin/pnix-remove.sh" -u localapp
	[ "$status" -eq 0 ]
	[ ! -d "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/localapp" ]
	[ -d "$PNIX_LOCAL_PROFILES_ROOT/unused/void/localapp" ]
}
