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
	export PNIX_LANG=en
	export PNIX_NO_SELF_UPDATE_CHECK=1
	export PNIX_PROFILES_ROOT="$BATS_TEST_TMPDIR/profiles"
	export PNIX_LOCAL_PROFILES_ROOT="$PNIX_PROFILES_ROOT/local"
	export PNIX_CONTRIBUTE_CACHE="$BATS_TEST_TMPDIR/contrib-cache"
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
	cat >"$PNIX_PROFILES_ROOT/MANIFEST" <<'EOF'
format=1
name=pnix-profiles
version=0.1.0
tag=v0.1.0
EOF
}

teardown() {
	pnix_test_assert_clean_repo
}

fork_office() {
	bash -c '
		source "$PNIX_ROOT/utils/detect.sh"
		source "$PNIX_ROOT/utils/common.sh"
		source "$PNIX_ROOT/utils/profile.sh"
		pnix_detect_env
		pnix_profile_fork office >/dev/null
	'
}

edit_upstream_office() {
	local desc="$1"
	cat >"$PNIX_PROFILES_ROOT/cached_profiles/void/office/office.conf" <<EOF
NAME="office"
VERSION="1.0"
DESC="$desc"
DEPS="libreoffice"
TAGS="pnix"
EOF
}

edit_local_office() {
	local desc="$1"
	cat >"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/office.conf" <<EOF
NAME="office"
VERSION="1.0"
DESC="$desc"
DEPS="libreoffice"
TAGS="pnix"
EOF
}

make_bare_contribute_pair() {
	local seed="$BATS_TEST_TMPDIR/seed"
	local upstream="$BATS_TEST_TMPDIR/upstream.git"
	local fork="$BATS_TEST_TMPDIR/fork.git"
	mkdir -p "$seed/cached_profiles/void/office"
	cp "$PNIX_PROFILES_ROOT/cached_profiles/void/office/office.conf" \
		"$seed/cached_profiles/void/office/office.conf"
	git init -q -b contrib/review "$seed"
	git -C "$seed" config user.name Test
	git -C "$seed" config user.email test@example.com
	git -C "$seed" add -A
	git -C "$seed" commit -q -m "base"
	git init -q --bare "$upstream"
	git init -q --bare "$fork"
	git -C "$seed" push -q "$upstream" contrib/review:contrib/review
	git -C "$seed" push -q "$fork" contrib/review:contrib/review
	git -C "$upstream" symbolic-ref HEAD refs/heads/contrib/review
	git -C "$fork" symbolic-ref HEAD refs/heads/contrib/review
}

@test "tarball-sync: origin write/read still accepts commit-only (backwards compatible)" {
	local dir="$BATS_TEST_TMPDIR/o1"
	local sha="0123456789abcdef0123456789abcdef01234567"
	run bash -c '
		source "$PNIX_ROOT/utils/common.sh"
		pnix_profile_origin_write "$1" "$2" "cached_profiles/void/office"
		pnix_profile_origin_read "$1"
	' _ "$dir" "$sha"
	[ "$status" -eq 0 ]
	[[ "$output" == *"commit=${sha}"* ]]
	[[ "$output" == *"path=cached_profiles/void/office"* ]]
}

@test "tarball-sync: origin write/read accepts digest-only without commit" {
	local dir="$BATS_TEST_TMPDIR/o2"
	local dig="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
	run bash -c '
		source "$PNIX_ROOT/utils/common.sh"
		pnix_profile_origin_write "$1" "" "cached_profiles/void/office" "$2"
		pnix_profile_origin_read "$1"
	' _ "$dir" "$dig"
	[ "$status" -eq 0 ]
	[[ "$output" != *"commit="* ]]
	[[ "$output" == *"path=cached_profiles/void/office"* ]]
	[[ "$output" == *"digest=${dig}"* ]]
}

@test "tarball-sync: origin write/read accepts both commit and digest" {
	local dir="$BATS_TEST_TMPDIR/o3"
	local sha="abcdef1"
	local dig="fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"
	run bash -c '
		source "$PNIX_ROOT/utils/common.sh"
		pnix_profile_origin_write "$1" "$2" "cached_profiles/void/office" "$3"
		pnix_profile_origin_read "$1"
	' _ "$dir" "$sha" "$dig"
	[ "$status" -eq 0 ]
	[[ "$output" == *"commit=${sha}"* ]]
	[[ "$output" == *"path=cached_profiles/void/office"* ]]
	[[ "$output" == *"digest=${dig}"* ]]
}

@test "tarball-sync: origin rejects missing both commit and digest" {
	local dir="$BATS_TEST_TMPDIR/o4"
	mkdir -p "$dir"
	run bash -c '
		source "$PNIX_ROOT/utils/common.sh"
		pnix_profile_origin_write "$1" "" "cached_profiles/void/office" ""
	' _ "$dir"
	[ "$status" -ne 0 ]

	printf 'path=cached_profiles/void/office\n' >"$dir/.pnix-origin"
	run bash -c '
		source "$PNIX_ROOT/utils/common.sh"
		pnix_profile_origin_read "$1"
	' _ "$dir"
	[ "$status" -ne 0 ]
}

@test "tarball-sync: origin rejects malformed digest (wrong length or uppercase)" {
	local dir="$BATS_TEST_TMPDIR/o5"
	local short63="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcde"
	local long65="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0"
	local upper64="0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF"
	mkdir -p "$dir"
	for bad in "$short63" "$long65" "$upper64"; do
		run bash -c '
			source "$PNIX_ROOT/utils/common.sh"
			pnix_profile_origin_write "$1" "" "cached_profiles/void/office" "$2"
		' _ "$dir" "$bad"
		[ "$status" -ne 0 ]

		printf 'path=cached_profiles/void/office\ndigest=%s\n' "$bad" >"$dir/.pnix-origin"
		run bash -c '
			source "$PNIX_ROOT/utils/common.sh"
			pnix_profile_origin_read "$1"
		' _ "$dir"
		[ "$status" -ne 0 ]
	done
}

@test "tarball-sync: pnix_profile_validate accepts digest-only .pnix-origin" {
	local dir="$BATS_TEST_TMPDIR/office"
	local dig="0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
	mkdir -p "$dir"
	cp "$PNIX_PROFILES_ROOT/cached_profiles/void/office/office.conf" "$dir/office.conf"
	printf 'path=cached_profiles/void/office\ndigest=%s\n' "$dig" >"$dir/.pnix-origin"

	run bash -c '
		source "$PNIX_ROOT/utils/common.sh"
		pnix_profile_validate "$1"
	' _ "$dir"
	[ "$status" -eq 0 ]
}

@test "tarball-sync: pnix_profile_fork writes digest-only .pnix-origin without .git" {
	fork_office
	local origin="$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/.pnix-origin"
	[ -f "$origin" ]
	! grep -q '^commit=' "$origin"
	grep -qx 'path=cached_profiles/void/office' "$origin"
	grep -qE '^digest=[0-9a-f]{64}$' "$origin"
}

@test "tarball-sync: --check reports up to date right after fork without .git" {
	fork_office
	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --check office
	[ "$status" -eq 0 ]
	[[ "$output" == *"up to date"* ]]
}

@test "tarball-sync: --check reports local changes only without .git" {
	fork_office
	edit_local_office "my local tweak"
	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --check office
	[ "$status" -eq 0 ]
	[[ "$output" == *"local changes only"* ]]
}

@test "tarball-sync: --check reports upstream changes available without .git" {
	fork_office
	edit_upstream_office "upstream tarball v2"
	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --check office
	[ "$status" -eq 1 ]
	[[ "$output" == *"upstream changes available"* ]]
}

@test "tarball-sync: --check reports both changed without .git" {
	fork_office
	edit_local_office "my local tweak"
	edit_upstream_office "upstream tarball v2"
	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --check office
	[ "$status" -eq 1 ]
	[[ "$output" == *"both changed"* ]]
}

@test "tarball-sync: --take-upstream updates local, backup, and digest without .git" {
	fork_office
	edit_upstream_office "upstream tarball v2"
	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --take-upstream -y office
	[ "$status" -eq 0 ]
	grep -q 'upstream tarball v2' "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/office.conf"
	[ -n "$(find "$PNIX_LOCAL_PROFILES_ROOT/backup/void" -mindepth 1 -maxdepth 1 -type d -print -quit)" ]

	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --check office
	[ "$status" -eq 0 ]
	[[ "$output" == *"up to date"* ]]
}

@test "tarball-sync: --check reports removed when upstream disappears without .git" {
	fork_office
	rm -rf "$PNIX_PROFILES_ROOT/cached_profiles/void/office"
	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --check office
	[ "$status" -eq 1 ]
	[[ "$output" == *"removed"* ]]
}

@test "tarball-sync: falls back to digest when git commit in .pnix-origin is missing (shallow clone)" {
	git init -q -b main "$PNIX_PROFILES_ROOT"
	git -C "$PNIX_PROFILES_ROOT" config user.name Test
	git -C "$PNIX_PROFILES_ROOT" config user.email test@example.com
	git -C "$PNIX_PROFILES_ROOT" add -A
	git -C "$PNIX_PROFILES_ROOT" commit -q -m "base"
	fork_office
	# Replace commit= with an unreachable hash while keeping valid digest=
	local origin="$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/.pnix-origin"
	sed -i 's/^commit=.*/commit=deadbeefdeadbeefdeadbeefdeadbeefdeadbeef/' "$origin"
	edit_local_office "local edit on shallow"

	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --check office
	[ "$status" -eq 0 ]
	[[ "$output" == *"local changes only"* ]]
}

@test "tarball-contribute: resolves upstream from pnix-profiles/MANIFEST without .git" {
	make_bare_contribute_pair
	printf 'upstream=%s\n' "$BATS_TEST_TMPDIR/upstream.git" >>"$PNIX_PROFILES_ROOT/MANIFEST"
	fork_office
	edit_local_office "contributed tweak"

	run "$PNIX_ROOT/bin/pnix-contribute.sh" \
		--fork "$BATS_TEST_TMPDIR/fork.git" \
		--base contrib/review \
		--no-gh --dry-run office
	[ "$status" -eq 0 ]
	[[ "$output" == *"contributed tweak"* ]]
}

@test "tarball-contribute: falls back to default upstream when MANIFEST has no upstream without .git" {
	make_bare_contribute_pair
	rm -f "$PNIX_PROFILES_ROOT/MANIFEST"
	fork_office
	edit_local_office "contributed default"

	PNIX_CONTRIBUTE_DEFAULT_UPSTREAM="$BATS_TEST_TMPDIR/upstream.git" \
		run "$PNIX_ROOT/bin/pnix-contribute.sh" \
		--fork "$BATS_TEST_TMPDIR/fork.git" \
		--base contrib/review \
		--no-gh --dry-run office
	[ "$status" -eq 0 ]
	[[ "$output" == *"contributed default"* ]]
}

@test "tarball-contribute: git repo without remotes still fails with upstream missing" {
	git init -q -b main "$PNIX_PROFILES_ROOT"
	git -C "$PNIX_PROFILES_ROOT" config user.name Test
	git -C "$PNIX_PROFILES_ROOT" config user.email test@example.com
	git -C "$PNIX_PROFILES_ROOT" add -A
	git -C "$PNIX_PROFILES_ROOT" commit -q -m "base"
	fork_office
	edit_local_office "git without remote"

	run "$PNIX_ROOT/bin/pnix-contribute.sh" \
		--fork "$BATS_TEST_TMPDIR/fork.git" \
		--base contrib/review \
		--no-gh --dry-run office
	[ "$status" -eq 1 ]
	[[ "$output" == *"upstream"* ]]
}
