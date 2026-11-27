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
}

teardown() {
	pnix_test_assert_clean_repo
}

make_conf() {
	local path="$1" name="${2:-myapp}"
	cat >"$path" <<EOF
NAME="$name"
VERSION="1.0"
DESC="test profile"
DEPS=""
TAGS="pnix"
EOF
}

@test "profile-enable: -a ignores a profile that only exists in cached_profiles" {
	mkdir -p "$PNIX_ROOT/cached_profiles/void/onlycached"
	make_conf "$PNIX_ROOT/cached_profiles/void/onlycached/onlycached.conf" onlycached
	run "$PNIX_ROOT/bin/pnix-install.sh" -a
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/backend-args" ]
	[[ "$output" == *"No profiles found in"* ]]
}

@test "profile-enable: -a installs only profiles linked in profiles/" {
	mkdir -p "$PNIX_ROOT/cached_profiles/void/enabled" "$PNIX_ROOT/cached_profiles/void/disabled"
	make_conf "$PNIX_ROOT/cached_profiles/void/enabled/enabled.conf" enabled
	make_conf "$PNIX_ROOT/cached_profiles/void/disabled/disabled.conf" disabled
	ln -s "$PNIX_ROOT/cached_profiles/void/enabled" "$PNIX_ROOT/profiles/void/enabled"
	run "$PNIX_ROOT/bin/pnix-install.sh" -a
	[ "$status" -eq 0 ]
	grep -q 'pnix-deadbeef00-enabled' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-deadbeef00-disabled' "$BATS_TEST_TMPDIR/backend-args"
}

@test "profile-enable: -a installs a single-file profile linked in profiles/" {
	make_conf "$PNIX_ROOT/cached_profiles/void/flat.conf" flat
	ln -s "$PNIX_ROOT/cached_profiles/void/flat.conf" "$PNIX_ROOT/profiles/void/flat.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" -a
	[ "$status" -eq 0 ]
	grep -q 'pnix-deadbeef00-flat' "$BATS_TEST_TMPDIR/backend-args"
}

@test "profile-enable: init creates in cached_profiles and links profiles/" {
	run "$PNIX_ROOT/bin/pnix-init.sh" myapp
	[ "$status" -eq 0 ]
	[ -f "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf" ]
	[ -f "$PNIX_ROOT/cached_profiles/void/myapp/myapp-hooks.sh" ]
	[ -L "$PNIX_ROOT/profiles/void/myapp" ]
	[ "$(readlink -f "$PNIX_ROOT/profiles/void/myapp")" = "$(readlink -f "$PNIX_ROOT/cached_profiles/void/myapp")" ]
	[ -L "$WORK/myapp" ]
	[ ! -e "$PNIX_ROOT/profiles/void/myapp.conf" ]
}

@test "profile-enable: init -d copies into cached_profiles and links profiles/" {
	mkdir -p "$PNIX_ROOT/cached_profiles/void/base"
	make_conf "$PNIX_ROOT/cached_profiles/void/base/base.conf" base
	printf '# hooks\n' >"$PNIX_ROOT/cached_profiles/void/base/base-hooks.sh"
	run "$PNIX_ROOT/bin/pnix-init.sh" -d base -o copy
	[ "$status" -eq 0 ]
	grep -q '^NAME="copy"' "$PNIX_ROOT/cached_profiles/void/copy/copy.conf"
	[ -f "$PNIX_ROOT/cached_profiles/void/copy/copy-hooks.sh" ]
	[ -L "$PNIX_ROOT/profiles/void/copy" ]
	[ "$(readlink -f "$PNIX_ROOT/profiles/void/copy")" = "$(readlink -f "$PNIX_ROOT/cached_profiles/void/copy")" ]
}

@test "profile-enable: init migrates a current-dir conf into cached_profiles" {
	make_conf "$WORK/legacy.conf" legacy
	run "$PNIX_ROOT/bin/pnix-init.sh" legacy.conf
	[ "$status" -eq 0 ]
	[ -f "$PNIX_ROOT/cached_profiles/void/legacy/legacy.conf" ]
	[ -L "$PNIX_ROOT/profiles/void/legacy" ]
	[ -L "$WORK/legacy.conf" ]
	[ "$(readlink -f "$WORK/legacy.conf")" = "$(readlink -f "$PNIX_ROOT/cached_profiles/void/legacy/legacy.conf")" ]
}

@test "profile-enable: -a moves a real directory in profiles/ into cached_profiles" {
	mkdir -p "$PNIX_ROOT/profiles/void/real"
	make_conf "$PNIX_ROOT/profiles/void/real/real.conf" real
	printf '# hooks\n' >"$PNIX_ROOT/profiles/void/real/real-hooks.sh"
	run "$PNIX_ROOT/bin/pnix-install.sh" -a
	[ "$status" -eq 0 ]
	[ -f "$PNIX_ROOT/cached_profiles/void/real/real.conf" ]
	[ -f "$PNIX_ROOT/cached_profiles/void/real/real-hooks.sh" ]
	[ -L "$PNIX_ROOT/profiles/void/real" ]
	[ "$(readlink -f "$PNIX_ROOT/profiles/void/real")" = "$(readlink -f "$PNIX_ROOT/cached_profiles/void/real")" ]
	grep -q 'pnix-deadbeef00-real' "$BATS_TEST_TMPDIR/backend-args"
}

@test "profile-enable: -a reports a real directory colliding with cached_profiles" {
	mkdir -p "$PNIX_ROOT/cached_profiles/void/real" "$PNIX_ROOT/profiles/void/real"
	make_conf "$PNIX_ROOT/cached_profiles/void/real/real.conf" real
	printf 'DESC="cached copy"\n' >>"$PNIX_ROOT/cached_profiles/void/real/real.conf"
	make_conf "$PNIX_ROOT/profiles/void/real/real.conf" real
	run "$PNIX_ROOT/bin/pnix-install.sh" -a
	[ "$status" -ne 0 ]
	[ -d "$PNIX_ROOT/profiles/void/real" ]
	[ ! -L "$PNIX_ROOT/profiles/void/real" ]
	grep -q 'cached copy' "$PNIX_ROOT/cached_profiles/void/real/real.conf"
}

@test "profile-enable: picker only offers profiles linked in profiles/" {
	mkdir -p "$PNIX_ROOT/cached_profiles/void/enabled" "$PNIX_ROOT/cached_profiles/void/disabled"
	make_conf "$PNIX_ROOT/cached_profiles/void/enabled/enabled.conf" enabled
	make_conf "$PNIX_ROOT/cached_profiles/void/disabled/disabled.conf" disabled
	ln -s "$PNIX_ROOT/cached_profiles/void/enabled" "$PNIX_ROOT/profiles/void/enabled"
	cat >"$BATS_TEST_TMPDIR/gum" <<'EOF'
#!/usr/bin/env bash
cat
EOF
	chmod +x "$BATS_TEST_TMPDIR/gum"
	run env -u PNIX_NO_PROMPT PNIX_UI=gum PNIX_GUM_BIN="$BATS_TEST_TMPDIR/gum" \
		"$PNIX_ROOT/bin/pnix-install.sh"
	[ "$status" -eq 0 ]
	grep -q 'pnix-deadbeef00-enabled' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-deadbeef00-disabled' "$BATS_TEST_TMPDIR/backend-args"
}
