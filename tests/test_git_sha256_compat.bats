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
}

teardown() {
	pnix_test_assert_clean_repo
}

init_sha256_profiles_repo() {
	git init -q --object-format=sha256 -b main "$PNIX_PROFILES_ROOT"
	git -C "$PNIX_PROFILES_ROOT" config user.name Test
	git -C "$PNIX_PROFILES_ROOT" config user.email test@example.com
	git -C "$PNIX_PROFILES_ROOT" add -A
	git -C "$PNIX_PROFILES_ROOT" commit -q -m "base sha256"
}

upstream_edit_sha256() {
	local text="$1"
	cat >"$PNIX_PROFILES_ROOT/cached_profiles/void/office/office.conf" <<EOF
NAME="office"
VERSION="1.0"
DESC="$text"
DEPS="libreoffice"
TAGS="pnix"
EOF
	git -C "$PNIX_PROFILES_ROOT" add -A
	git -C "$PNIX_PROFILES_ROOT" commit -q -m "upstream $text"
}

@test "sha256-compat: origin write/read accepts 40-char SHA-1 commit" {
	local dir="$BATS_TEST_TMPDIR/p1"
	local sha1="0123456789abcdef0123456789abcdef01234567"
	run bash -c '
		source "$PNIX_ROOT/utils/detect.sh"
		source "$PNIX_ROOT/utils/common.sh"
		pnix_profile_origin_write "$1" "$2" "cached_profiles/void/office"
		pnix_profile_origin_read "$1"
	' _ "$dir" "$sha1"
	[ "$status" -eq 0 ]
	[[ "$output" == *"commit=${sha1}"* ]]
	[[ "$output" == *"path=cached_profiles/void/office"* ]]
}

@test "sha256-compat: origin write/read accepts 64-char SHA-256 commit" {
	local dir="$BATS_TEST_TMPDIR/p2"
	local sha256="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
	run bash -c '
		source "$PNIX_ROOT/utils/detect.sh"
		source "$PNIX_ROOT/utils/common.sh"
		pnix_profile_origin_write "$1" "$2" "cached_profiles/void/office"
		pnix_profile_origin_read "$1"
	' _ "$dir" "$sha256"
	[ "$status" -eq 0 ]
	[[ "$output" == *"commit=${sha256}"* ]]
	[[ "$output" == *"path=cached_profiles/void/office"* ]]
}

@test "sha256-compat: origin write/read accepts 7-char short commit" {
	local dir="$BATS_TEST_TMPDIR/p3"
	run bash -c '
		source "$PNIX_ROOT/utils/detect.sh"
		source "$PNIX_ROOT/utils/common.sh"
		pnix_profile_origin_write "$1" "abcdef1" "cached_profiles/void/office"
		pnix_profile_origin_read "$1"
	' _ "$dir"
	[ "$status" -eq 0 ]
	[[ "$output" == *"commit=abcdef1"* ]]
}

@test "sha256-compat: origin write and read reject 6-char commit (too short)" {
	local dir="$BATS_TEST_TMPDIR/p4"
	mkdir -p "$dir"
	run bash -c '
		source "$PNIX_ROOT/utils/detect.sh"
		source "$PNIX_ROOT/utils/common.sh"
		pnix_profile_origin_write "$1" "abcde1" "cached_profiles/void/office"
	' _ "$dir"
	[ "$status" -ne 0 ]

	printf 'commit=abcde1\npath=cached_profiles/void/office\n' >"$dir/.pnix-origin"
	run bash -c '
		source "$PNIX_ROOT/utils/detect.sh"
		source "$PNIX_ROOT/utils/common.sh"
		pnix_profile_origin_read "$1"
	' _ "$dir"
	[ "$status" -ne 0 ]
}

@test "sha256-compat: origin write and read reject 65-char commit (too long)" {
	local dir="$BATS_TEST_TMPDIR/p5"
	local sha65="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0"
	mkdir -p "$dir"
	run bash -c '
		source "$PNIX_ROOT/utils/detect.sh"
		source "$PNIX_ROOT/utils/common.sh"
		pnix_profile_origin_write "$1" "$2" "cached_profiles/void/office"
	' _ "$dir" "$sha65"
	[ "$status" -ne 0 ]

	printf 'commit=%s\npath=cached_profiles/void/office\n' "$sha65" >"$dir/.pnix-origin"
	run bash -c '
		source "$PNIX_ROOT/utils/detect.sh"
		source "$PNIX_ROOT/utils/common.sh"
		pnix_profile_origin_read "$1"
	' _ "$dir"
	[ "$status" -ne 0 ]
}

@test "sha256-compat: origin write and read reject uppercase and non-hex commits" {
	local dir="$BATS_TEST_TMPDIR/p6"
	local upper="0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF"
	local nonhex="0123456789abcdefg123456789abcdef0123456789abcdef0123456789abcdef"
	mkdir -p "$dir"

	for bad in "$upper" "$nonhex"; do
		run bash -c '
			source "$PNIX_ROOT/utils/detect.sh"
			source "$PNIX_ROOT/utils/common.sh"
			pnix_profile_origin_write "$1" "$2" "cached_profiles/void/office"
		' _ "$dir" "$bad"
		[ "$status" -ne 0 ]

		printf 'commit=%s\npath=cached_profiles/void/office\n' "$bad" >"$dir/.pnix-origin"
		run bash -c '
			source "$PNIX_ROOT/utils/detect.sh"
			source "$PNIX_ROOT/utils/common.sh"
			pnix_profile_origin_read "$1"
		' _ "$dir"
		[ "$status" -ne 0 ]
	done
}

@test "sha256-compat: pnix_profile_validate accepts profile with 64-char .pnix-origin" {
	local dir="$BATS_TEST_TMPDIR/office"
	local sha256="fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"
	mkdir -p "$dir"
	cp "$PNIX_PROFILES_ROOT/cached_profiles/void/office/office.conf" "$dir/office.conf"
	printf 'commit=%s\npath=cached_profiles/void/office\n' "$sha256" >"$dir/.pnix-origin"

	run bash -c '
		source "$PNIX_ROOT/utils/detect.sh"
		source "$PNIX_ROOT/utils/common.sh"
		pnix_profile_validate "$1"
	' _ "$dir"
	[ "$status" -eq 0 ]
}

@test "sha256-compat: pnix_profile_fork writes 64-char SHA-256 .pnix-origin" {
	init_sha256_profiles_repo
	local head
	head="$(git -C "$PNIX_PROFILES_ROOT" rev-parse HEAD)"
	[ "${#head}" -eq 64 ]

	run bash -c '
		source "$PNIX_ROOT/utils/detect.sh"
		source "$PNIX_ROOT/utils/common.sh"
		source "$PNIX_ROOT/utils/profile.sh"
		pnix_detect_env
		pnix_profile_fork office
	'
	[ "$status" -eq 0 ]
	local origin="$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/.pnix-origin"
	[ -f "$origin" ]
	grep -qx "commit=${head}" "$origin"
	grep -qx "path=cached_profiles/void/office" "$origin"
}

@test "sha256-compat: pnix-profile-sync --check reports up to date on SHA-256 repo" {
	init_sha256_profiles_repo
	bash -c '
		source "$PNIX_ROOT/utils/detect.sh"
		source "$PNIX_ROOT/utils/common.sh"
		source "$PNIX_ROOT/utils/profile.sh"
		pnix_detect_env
		pnix_profile_fork office >/dev/null
	'
	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --check office
	[ "$status" -eq 0 ]
	[[ "$output" == *"up to date"* ]]
}

@test "sha256-compat: pnix-profile-sync --check detects upstream change on SHA-256 repo" {
	init_sha256_profiles_repo
	bash -c '
		source "$PNIX_ROOT/utils/detect.sh"
		source "$PNIX_ROOT/utils/common.sh"
		source "$PNIX_ROOT/utils/profile.sh"
		pnix_detect_env
		pnix_profile_fork office >/dev/null
	'
	upstream_edit_sha256 "upstream sha256 v2"
	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --check office
	[ "$status" -eq 1 ]
	[[ "$output" == *"upstream changes available"* ]]
}

@test "sha256-compat: pnix-profile-sync --take-upstream updates 64-char .pnix-origin" {
	init_sha256_profiles_repo
	bash -c '
		source "$PNIX_ROOT/utils/detect.sh"
		source "$PNIX_ROOT/utils/common.sh"
		source "$PNIX_ROOT/utils/profile.sh"
		pnix_detect_env
		pnix_profile_fork office >/dev/null
	'
	upstream_edit_sha256 "upstream sha256 v2"
	local new_head
	new_head="$(git -C "$PNIX_PROFILES_ROOT" rev-parse HEAD)"
	[ "${#new_head}" -eq 64 ]

	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --take-upstream -y office
	[ "$status" -eq 0 ]
	grep -q 'upstream sha256 v2' "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/office.conf"
	grep -qx "commit=${new_head}" "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/.pnix-origin"
}

@test "sha256-compat: pnix-update --check and pull work on SHA-256 repos" {
	local bare="$BATS_TEST_TMPDIR/profiles-sha256.git"
	local work="$BATS_TEST_TMPDIR/profiles-sha256-work"
	init_sha256_profiles_repo
	git init -q --bare --object-format=sha256 "$bare"
	git -C "$PNIX_PROFILES_ROOT" remote add origin "$bare"
	git -C "$PNIX_PROFILES_ROOT" push -q -u origin HEAD:main

	git clone -q "$bare" "$work"
	git -C "$work" config user.name Test
	git -C "$work" config user.email test@example.com
	printf 'updated\n' >"$work/cached_profiles/void/new-sha256.txt"
	git -C "$work" add -A
	git -C "$work" commit -q -m "upstream sha256 commit"
	git -C "$work" push -q origin HEAD:main

	run "$PNIX_ROOT/bin/pnix-update.sh" --check --no-cores
	[ "$status" -eq 1 ]
	[ ! -f "$PNIX_PROFILES_ROOT/cached_profiles/void/new-sha256.txt" ]

	run "$PNIX_ROOT/bin/pnix-update.sh" -y --no-cores
	[ "$status" -eq 0 ]
	[ -f "$PNIX_PROFILES_ROOT/cached_profiles/void/new-sha256.txt" ]
}
