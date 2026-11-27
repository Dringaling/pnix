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
	export PNIX_PROFILES_ROOT="$BATS_TEST_TMPDIR/profiles"
	export PNIX_LOCAL_PROFILES_ROOT="$PNIX_PROFILES_ROOT/local"
	mkdir -p \
		"$PNIX_PROFILES_ROOT/cached_profiles/void/office" \
		"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/unused/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/backup/void"
	cat >"$PNIX_PROFILES_ROOT/cached_profiles/void/office/office.conf" <<'EOF'
NAME="office"
VERSION="1.0"
DESC="office base"
DEPS="libreoffice"
TAGS="pnix"
EOF
	git init -q -b main "$PNIX_PROFILES_ROOT"
	git -C "$PNIX_PROFILES_ROOT" config user.name Test
	git -C "$PNIX_PROFILES_ROOT" config user.email test@example.com
	git -C "$PNIX_PROFILES_ROOT" add -A
	git -C "$PNIX_PROFILES_ROOT" commit -q -m base
	base="$(git -C "$PNIX_PROFILES_ROOT" rev-parse HEAD)"
	mkdir -p "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office"
	cp -a "$PNIX_PROFILES_ROOT/cached_profiles/void/office/." \
		"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/"
	printf 'commit=%s\npath=cached_profiles/void/office\n' "$base" \
		>"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/.pnix-origin"
}

teardown() {
	pnix_test_assert_clean_repo
}

upstream_edit() {
	local text="$1"
	printf 'DESC="%s"\n' "$text" \
		>"$PNIX_PROFILES_ROOT/cached_profiles/void/office/office.conf"
	cat >>"$PNIX_PROFILES_ROOT/cached_profiles/void/office/office.conf" <<'EOF'
NAME="office"
VERSION="1.0"
DEPS="libreoffice"
TAGS="pnix"
EOF
	git -C "$PNIX_PROFILES_ROOT" add -A
	git -C "$PNIX_PROFILES_ROOT" commit -q -m "upstream $text"
}

local_edit() {
	local text="$1"
	printf 'DESC="%s"\n' "$text" \
		>"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/office.conf"
	cat >>"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/office.conf" <<'EOF'
NAME="office"
VERSION="1.0"
DEPS="libreoffice"
TAGS="pnix"
EOF
}

@test "sync: -h prints help and exits 0" {
	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"--take-upstream"* ]]
}

@test "sync: up-to-date check exits 0" {
	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --check office
	[ "$status" -eq 0 ]
	[[ "$output" == *"up to date"* ]]
}

@test "sync: local-only change is not actionable" {
	local_edit "local only"
	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --check office
	[ "$status" -eq 0 ]
	[[ "$output" == *"local changes only"* ]]
}

@test "sync: upstream-only change is actionable" {
	upstream_edit "upstream only"
	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --check office
	[ "$status" -eq 1 ]
	[[ "$output" == *"upstream changes available"* ]]
}

@test "sync: take-upstream updates local and creates a backup" {
	upstream_edit "upstream only"
	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --take-upstream -y office
	[ "$status" -eq 0 ]
	grep -q 'upstream only' "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/office.conf"
	[ -n "$(find "$PNIX_LOCAL_PROFILES_ROOT/backup/void" -mindepth 1 -maxdepth 1 -type d -print -quit)" ]
}

@test "sync: both changed is reported as a conflict" {
	upstream_edit "upstream only"
	local_edit "local only"
	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --check office
	[ "$status" -eq 1 ]
	[[ "$output" == *"both changed"* ]]
}

@test "sync: non-interactive take-upstream does not overwrite" {
	upstream_edit "upstream only"
	local_edit "local only"
	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --take-upstream office
	[ "$status" -eq 0 ]
	grep -q 'local only' "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/office.conf"
}

@test "sync: --assume-no wins over -y" {
	upstream_edit "upstream only"
	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --take-upstream -y --assume-no office
	[ "$status" -eq 0 ]
	! grep -q 'upstream only' "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/office.conf"
}

@test "sync: --diff prints a unified diff" {
	upstream_edit "upstream only"
	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --diff office
	[ "$status" -eq 0 ]
	[[ "$output" == *"upstream"* ]]
}

@test "sync: missing origin falls back to diff-only" {
	rm -f "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/.pnix-origin"
	upstream_edit "upstream only"
	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --check office
	[ "$status" -eq 0 ]
	[[ "$output" == *"no valid origin"* ]]
}

@test "sync: removed upstream keeps local and is actionable" {
	rm -rf "$PNIX_PROFILES_ROOT/cached_profiles/void/office"
	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --check office
	[ "$status" -eq 1 ]
	[[ "$output" == *"upstream removed"* ]]
	[ -f "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/office.conf" ]
}

@test "sync: take-upstream requires a selection" {
	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --take-upstream
	[ "$status" -eq 1 ]
	[[ "$output" == *"--all"* ]]
}

@test "sync: install.sh includes the new command" {
	grep -q 'SCRIPTS=.*profile-sync' "$BATS_TEST_DIRNAME/../install.sh"
}
