#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix-init delegates new profile creation to pnix-create-profile.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	mkdir -p "$PNIX_ROOT/templates/void"
	cat >"$PNIX_ROOT/templates/void/pnix-profile.conf.template" <<'EOF'
NAME="__NAME__"
VERSION="1.0_1"
DESC="Template description"
DEPS="
"
TAGS="pnix metapackage"
EOF
	STUB="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB"
	cat >"$STUB/create-profile" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_CREATE_LOG:?}"
exit 0
EOF
	chmod +x "$STUB/create-profile"
	export PNIX_CREATE_PROFILE_BIN="$STUB/create-profile"
	export MOCK_CREATE_LOG="$BATS_TEST_TMPDIR/create.log"
	export PNIX_UI=plain
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "init: delegates new profile creation to pnix-create-profile" {
	run "$PNIX_ROOT/bin/pnix-init.sh" myprofile
	[ "$status" -eq 0 ]
	grep -q 'myprofile' "$MOCK_CREATE_LOG"
	grep -q -- '--local-link' "$MOCK_CREATE_LOG"
	grep -q -- '--allow-empty' "$MOCK_CREATE_LOG"
	grep -q -- '--quiet' "$MOCK_CREATE_LOG"
	grep -q -- '--no-install' "$MOCK_CREATE_LOG"
	grep -q -- '--yes' "$MOCK_CREATE_LOG"
}

@test "init: forwards the selected template" {
	cat >"$PNIX_ROOT/templates/void/custom.conf.template" <<'EOF'
NAME="__NAME__"
VERSION="1.0_1"
DESC="Custom"
DEPS="
"
TAGS="pnix metapackage"
EOF
	run "$PNIX_ROOT/bin/pnix-init.sh" -t custom myprofile
	[ "$status" -eq 0 ]
	grep -q -- '--template' "$MOCK_CREATE_LOG"
	grep -q 'custom.conf.template' "$MOCK_CREATE_LOG"
}

@test "init: real create still writes cached profile, hooks and links" {
	unset PNIX_CREATE_PROFILE_BIN
	run "$PNIX_ROOT/bin/pnix-init.sh" myprofile
	[ "$status" -eq 0 ]
	[ -f "$PNIX_ROOT/cached_profiles/void/myprofile/myprofile.conf" ]
	[ -f "$PNIX_ROOT/cached_profiles/void/myprofile/myprofile-hooks.sh" ]
	[ ! -L "$PNIX_ROOT/profiles/void/myprofile" ]
	[ ! -e "$PNIX_ROOT/profiles/void/myprofile" ]
	[ -L "$PWD/myprofile" ]
}
