#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

make_conf() {
	local path="$1" name="$2" desc="${3:-test profile}"
	mkdir -p "$(dirname "$path")"
	cat >"$path" <<EOF
NAME="${name}"
VERSION="1.0"
DESC="${desc}"
DEPS="libreoffice"
TAGS="pnix"
EOF
}

setup() {
	pnix_test_setup
	export PNIX_PROFILES_ROOT="$BATS_TEST_TMPDIR/profiles"
	export PNIX_LOCAL_PROFILES_ROOT="$PNIX_PROFILES_ROOT/local"
	export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
	export PNIX_SELF_UPDATE_CHECK=0

	mkdir -p "$BATS_TEST_TMPDIR/seed/cached_profiles/void/office"
	make_conf "$BATS_TEST_TMPDIR/seed/cached_profiles/void/office/office.conf" office "upstream office"
	git init -q -b main "$BATS_TEST_TMPDIR/seed"
	git -C "$BATS_TEST_TMPDIR/seed" config user.name Test
	git -C "$BATS_TEST_TMPDIR/seed" config user.email test@example.com
	git -C "$BATS_TEST_TMPDIR/seed" add -A
	git -C "$BATS_TEST_TMPDIR/seed" commit -q -m base
	git init -q --bare "$BATS_TEST_TMPDIR/upstream.git"
	git -C "$BATS_TEST_TMPDIR/seed" remote add origin "$BATS_TEST_TMPDIR/upstream.git"
	git -C "$BATS_TEST_TMPDIR/seed" push -q -u origin HEAD:main
	git -C "$BATS_TEST_TMPDIR/seed" checkout -qb contrib/review
	git -C "$BATS_TEST_TMPDIR/seed" push -q origin contrib/review
	git -C "$BATS_TEST_TMPDIR/seed" checkout -q main
	git clone -q "$BATS_TEST_TMPDIR/upstream.git" "$PNIX_PROFILES_ROOT"
	git -C "$PNIX_PROFILES_ROOT" config user.name Test
	git -C "$PNIX_PROFILES_ROOT" config user.email test@example.com
	git init -q --bare "$BATS_TEST_TMPDIR/fork.git"

	mkdir -p "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void"
	make_conf "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/office.conf" office "local office"
	printf 'commit=%s\npath=cached_profiles/void/office\n' \
		"$(git -C "$PNIX_PROFILES_ROOT" rev-parse HEAD)" \
		>"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/.pnix-origin"
}

teardown() {
	pnix_test_assert_clean_repo
}

common_args() {
	printf '%s\n' \
		--upstream "$BATS_TEST_TMPDIR/upstream.git" \
		--fork "$BATS_TEST_TMPDIR/fork.git" \
		--base contrib/review
}

run_contribute() {
	local -a args=()
	mapfile -t args < <(common_args)
	run "$PNIX_ROOT/bin/pnix-contribute.sh" "${args[@]}" "$@"
}

@test "contribute: -h prints help and exits 0" {
	run "$PNIX_ROOT/bin/pnix-contribute.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"--all-distro"* ]]
}

@test "contribute: no selection is an error" {
	run_contribute
	[ "$status" -eq 1 ]
}

@test "contribute: --all-distro conflicts with --distro" {
	run_contribute --all-distro --distro void
	[ "$status" -eq 1 ]
}

@test "contribute: dry-run does not push" {
	run_contribute --no-gh --dry-run office
	[ "$status" -eq 0 ]
	[ -z "$(git ls-remote "$BATS_TEST_TMPDIR/fork.git" refs/heads/contrib/profiles)" ]
}

@test "contribute: --no-gh pushes a new branch without profiles symlink" {
	run_contribute --no-gh --yes office
	[ "$status" -eq 0 ]
	git clone -q --branch contrib/profiles "$BATS_TEST_TMPDIR/fork.git" "$BATS_TEST_TMPDIR/check"
	[ -f "$BATS_TEST_TMPDIR/check/cached_profiles/void/office/office.conf" ]
	[ ! -e "$BATS_TEST_TMPDIR/check/profiles" ]
	[ ! -e "$BATS_TEST_TMPDIR/check/cached_profiles/void/office/.pnix-origin" ]
	! git -C "$BATS_TEST_TMPDIR/check" ls-tree -r --name-only HEAD | grep -q '^profiles/'
}

@test "contribute: --branch overrides the default" {
	run_contribute --no-gh --yes --branch contrib/custom office
	[ "$status" -eq 0 ]
	[ -n "$(git ls-remote "$BATS_TEST_TMPDIR/fork.git" refs/heads/contrib/custom)" ]
}

@test "contribute: main and base branches are rejected" {
	run_contribute --no-gh --branch main office
	[ "$status" -eq 1 ]
	run_contribute --no-gh --base contrib/profiles office
	[ "$status" -eq 1 ]
}

@test "contribute: non-interactive without --yes does not push" {
	run env PNIX_NO_PROMPT=1 "$PNIX_ROOT/bin/pnix-contribute.sh" \
		--upstream "$BATS_TEST_TMPDIR/upstream.git" \
		--fork "$BATS_TEST_TMPDIR/fork.git" --base contrib/review --no-gh office
	[ "$status" -eq 0 ]
	[ -z "$(git ls-remote "$BATS_TEST_TMPDIR/fork.git" refs/heads/contrib/profiles)" ]
}

@test "contribute: --assume-no wins over -y" {
	run_contribute --no-gh --yes --assume-no office
	[ "$status" -eq 0 ]
	[ -z "$(git ls-remote "$BATS_TEST_TMPDIR/fork.git" refs/heads/contrib/profiles)" ]
}

@test "contribute: missing fork is reported" {
	run "$PNIX_ROOT/bin/pnix-contribute.sh" \
		--upstream "$BATS_TEST_TMPDIR/upstream.git" --base contrib/review --no-gh office
	[ "$status" -eq 1 ]
	[[ "$output" == *"fork"* ]]
}

@test "contribute: --all sends every local profile in the distro" {
	make_conf "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/extra/extra.conf" extra
	run_contribute --no-gh --yes --all
	[ "$status" -eq 0 ]
	git clone -q --branch contrib/profiles "$BATS_TEST_TMPDIR/fork.git" "$BATS_TEST_TMPDIR/check"
	[ -f "$BATS_TEST_TMPDIR/check/cached_profiles/void/office/office.conf" ]
	[ -f "$BATS_TEST_TMPDIR/check/cached_profiles/void/extra/extra.conf" ]
}

@test "contribute: --all-distro sends profiles from every distro" {
	make_conf "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/debian/debapp/debapp.conf" debapp
	run_contribute --no-gh --yes --all-distro
	[ "$status" -eq 0 ]
	git clone -q --branch contrib/profiles "$BATS_TEST_TMPDIR/fork.git" "$BATS_TEST_TMPDIR/check"
	[ -f "$BATS_TEST_TMPDIR/check/cached_profiles/void/office/office.conf" ]
	[ -f "$BATS_TEST_TMPDIR/check/cached_profiles/debian/debapp/debapp.conf" ]
}

@test "contribute: invalid profile is rejected before clone" {
	make_conf "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/bad/bad.conf" other
	run_contribute --no-gh --yes bad
	[ "$status" -eq 1 ]
}

@test "contribute: author mismatch on an existing PR branch stops" {
	git clone -q "$BATS_TEST_TMPDIR/upstream.git" "$BATS_TEST_TMPDIR/forkwork"
	git -C "$BATS_TEST_TMPDIR/forkwork" config user.name Other
	git -C "$BATS_TEST_TMPDIR/forkwork" config user.email other@example.com
	git -C "$BATS_TEST_TMPDIR/forkwork" checkout -qb contrib/profiles
	echo x >>"$BATS_TEST_TMPDIR/forkwork/cached_profiles/void/office/office.conf"
	git -C "$BATS_TEST_TMPDIR/forkwork" commit -qam other
	git -C "$BATS_TEST_TMPDIR/forkwork" remote add fork "$BATS_TEST_TMPDIR/fork.git"
	git -C "$BATS_TEST_TMPDIR/forkwork" push -q fork HEAD:contrib/profiles
	run_contribute --no-gh --yes office
	[ "$status" -eq 1 ]
	[[ "$output" == *"authored by"* ]]
}

@test "contribute: gh creates a PR when available" {
	mkdir -p "$BATS_TEST_TMPDIR/bin"
	cat >"$BATS_TEST_TMPDIR/bin/gh" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  "auth status") exit 0 ;;
  "api user --jq .login") echo testuser ;;
  "pr list"*) exit 0 ;;
  "pr create"*) echo "https://example.invalid/pr/1" ;;
  *) exit 0 ;;
esac
EOF
	chmod +x "$BATS_TEST_TMPDIR/bin/gh"
	run env PATH="$BATS_TEST_TMPDIR/bin:$PATH" "$PNIX_ROOT/bin/pnix-contribute.sh" \
		--upstream "$BATS_TEST_TMPDIR/upstream.git" \
		--fork "$BATS_TEST_TMPDIR/fork.git" --base contrib/review --yes office
	[ "$status" -eq 0 ]
	[[ "$output" == *"https://example.invalid/pr/1"* ]]
}

@test "contribute: --keep preserves the workspace" {
	run_contribute --no-gh --yes --keep office
	[ "$status" -eq 0 ]
	[[ "$output" == *"Workspace:"* ]]
	local work
	work="$(printf '%s\n' "$output" | sed -n 's/.*Workspace: //p' | tail -n 1)"
	[ -d "$work" ]
	rm -rf "$work"
}

@test "contribute: install.sh includes the new command" {
	grep -q 'SCRIPTS=.*contribute' "$REAL_ROOT/install.sh"
}

@test "contribute: pnix_contribute_copy_profile works standalone and cleans exclusions" {
	local src="$BATS_TEST_TMPDIR/copy-src"
	local dest="$BATS_TEST_TMPDIR/copy-dest"
	mkdir -p "$src/.git" "$src/assets/only-junk"
	make_conf "$src/copytest.conf" copytest
	printf '[core]\n' >"$src/.git/config"
	printf 'junk\n' >"$src/assets/only-junk/foo.bak"
	printf 'keep\n' >"$src/assets/keep.txt"
	printf 'ds\n' >"$src/.DS_Store"
	printf 'swp\n' >"$src/foo.swp"

	run bash -c '. "$1/utils/contribute.sh" && pnix_contribute_copy_profile "$2" "$3"' _ "$PNIX_ROOT" "$src" "$dest"
	[ "$status" -eq 0 ]
	[ ! -e "$dest/.git" ]
	[ ! -e "$dest/.DS_Store" ]
	[ ! -e "$dest/assets/only-junk/foo.bak" ]
	[ ! -e "$dest/foo.swp" ]
	[ ! -e "$dest/assets/only-junk" ]
	[ -f "$dest/assets/keep.txt" ]
}
