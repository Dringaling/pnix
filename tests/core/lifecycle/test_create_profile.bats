#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix-create-profile: core profile creation and DEPS writing.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/list.sh
	source "$PNIX_ROOT/utils/list.sh"
	# shellcheck source=../utils/profile.sh
	source "$PNIX_ROOT/utils/profile.sh"
	export PNIX_DISTRO=void
	export PNIX_UI=plain
	mkdir -p "$PNIX_ROOT/templates/void"
	cat >"$PNIX_ROOT/templates/void/pnix-profile.conf.template" <<'EOF'
NAME="__NAME__"
VERSION="1.0_1"
DESC="Template description"
DEPS="
"
TAGS="pkg"
EOF
	STUB="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB"
	cat >"$STUB/pnix-install" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_INSTALL_LOG:?}"
exit 0
EOF
	chmod +x "$STUB/pnix-install"
	export PNIX_INSTALL_BIN="$STUB/pnix-install"
	export MOCK_INSTALL_LOG="$BATS_TEST_TMPDIR/install.log"
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "create: writes profile, DEPS and profiles symlink" {
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" --no-install --tags "cli" myprofile a b
	[ "$status" -eq 0 ]
	conf="$PNIX_ROOT/cached_profiles/void/myprofile/myprofile.conf"
	[ -f "$conf" ]
	[ -f "$PNIX_ROOT/cached_profiles/void/myprofile/myprofile-hooks.sh" ]
	[ -L "$PNIX_ROOT/profiles/void/myprofile" ]
	[[ "$(cat "$conf")" == *"a"* ]]
	[[ "$(cat "$conf")" == *"b"* ]]
	[ ! -e "$PWD/myprofile" ]
}

@test "create: --desc and --tags are applied" {
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" --no-install --desc "My tools" --tags "cli,dev" myprofile a
	[ "$status" -eq 0 ]
	conf="$PNIX_ROOT/cached_profiles/void/myprofile/myprofile.conf"
	[[ "$(cat "$conf")" == *'DESC="My tools"'* ]]
	[[ "$(cat "$conf")" == *'TAGS="cli dev"'* ]]
	[[ "$(cat "$conf")" != *'pnix"'* ]]
}

@test "create: omitted --tags in non-TTY fails fast" {
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" --no-install myprofile a
	[ "$status" -ne 0 ]
	[[ "$output" == *"1-6 tags"* ]]
}

@test "check-profiles: profile with empty TAGS is rejected" {
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" --no-install --tags "pkg" myprofile a
	[ "$status" -eq 0 ]
	conf="$PNIX_ROOT/cached_profiles/void/myprofile/myprofile.conf"
	sed -i 's/^TAGS=.*/TAGS=""/' "$conf"
	PNIX_LANG=en run "$PNIX_ROOT/scripts/check-profiles.sh" --distro void "$PNIX_ROOT"
	[ "$status" -ne 0 ]
	[[ "$output" == *"has no TAGS"* ]]
}

@test "create: --no-enable skips the profiles symlink" {
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" --no-install --no-enable --tags "cli" myprofile a
	[ "$status" -eq 0 ]
	[ ! -e "$PNIX_ROOT/profiles/void/myprofile" ]
}

@test "create: --local-link creates a link in the requested directory" {
	mkdir -p "$BATS_TEST_TMPDIR/links"
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" --no-install --no-enable --tags "cli" --local-link "$BATS_TEST_TMPDIR/links" myprofile a
	[ "$status" -eq 0 ]
	[ -L "$BATS_TEST_TMPDIR/links/myprofile" ]
}

@test "create: rejects invalid names" {
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" --no-install --tags "cli" "Bad Name" a
	[ "$status" -eq 1 ]
	[[ "$output" == *"Invalid profile name"* ]]
}

@test "create: rejects an existing profile" {
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" --no-install --tags "cli" myprofile a
	[ "$status" -eq 0 ]
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" --no-install --tags "cli" myprofile b
	[ "$status" -eq 1 ]
	[[ "$output" == *"already exists"* ]]
}

@test "create: requires packages unless --allow-empty" {
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" --no-install --tags "cli" myprofile
	[ "$status" -eq 1 ]
	[[ "$output" == *"No packages selected"* ]]

	run "$PNIX_ROOT/bin/pnix-create-profile.sh" --no-install --allow-empty --tags "cli" myprofile
	[ "$status" -eq 0 ]
	[ -f "$PNIX_ROOT/cached_profiles/void/myprofile/myprofile.conf" ]
}

@test "create: reads packages from a file" {
	printf '# comment\na\n\nb\n' >"$BATS_TEST_TMPDIR/packages.txt"
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" --no-install --tags "cli" --from-file "$BATS_TEST_TMPDIR/packages.txt" myprofile
	[ "$status" -eq 0 ]
	conf="$PNIX_ROOT/cached_profiles/void/myprofile/myprofile.conf"
	[[ "$(cat "$conf")" == *"a"* ]]
	[[ "$(cat "$conf")" == *"b"* ]]
}

@test "create: --dry-run writes nothing" {
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" --dry-run --tags "cli" myprofile a
	[ "$status" -eq 0 ]
	[ ! -e "$PNIX_ROOT/cached_profiles/void/myprofile" ]
	[[ "$output" == *"Dry run"* ]]
}

@test "create: --quiet suppresses the summary" {
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" --no-install --quiet --tags "cli" myprofile a
	[ "$status" -eq 0 ]
	[ -z "$output" ]
}

@test "create: --no-install never calls pnix-install" {
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" --no-install --tags "cli" myprofile a
	[ "$status" -eq 0 ]
	[ ! -s "$MOCK_INSTALL_LOG" ]
}

@test "create: --yes installs through pnix-install" {
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" --yes --tags "cli" myprofile a
	[ "$status" -eq 0 ]
	grep -q -- '-y myprofile' "$MOCK_INSTALL_LOG"
}

@test "deps: replace sorts, dedupes and preserves metadata" {
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" --no-install --tags "cli" myprofile old
	conf="$PNIX_ROOT/cached_profiles/void/myprofile/myprofile.conf"
	pnix_profile_write_deps "$conf" replace b a b
	[ "$(pnix_profile_read_deps "$conf")" = $'a\nb' ]
	[[ "$(cat "$conf")" == *'DESC="Metapackage dependencies for myprofile"'* ]]
}

@test "deps: merge keeps existing entries and adds new ones" {
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" --no-install --tags "cli" myprofile a
	conf="$PNIX_ROOT/cached_profiles/void/myprofile/myprofile.conf"
	pnix_profile_write_deps "$conf" merge b a
	[ "$(pnix_profile_read_deps "$conf")" = $'a\nb' ]
}

@test "deps: merge handles single-line DEPS without breaking quotes" {
	conf="$BATS_TEST_TMPDIR/single.conf"
	cat >"$conf" <<'EOF'
NAME="single"
VERSION="1.0_1"
DEPS="foo"
EOF
	pnix_profile_write_deps "$conf" merge bar foo
	[ "$(pnix_profile_read_deps "$conf")" = $'foo\nbar' ]
	bash -n "$conf"
}

@test "deps: inserts DEPS block when missing from file" {
	conf="$BATS_TEST_TMPDIR/missing-deps.conf"
	cat >"$conf" <<'EOF'
NAME="missing"
VERSION="1.0_1"
EOF
	pnix_profile_write_deps "$conf" merge bar foo
	[ "$(pnix_profile_read_deps "$conf")" = $'bar\nfoo' ]
	bash -n "$conf"
}

@test "create: help exits zero" {
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" --help
	[ "$status" -eq 0 ]
	[[ "$output" == *"pnix-create-profile"* ]]
}
