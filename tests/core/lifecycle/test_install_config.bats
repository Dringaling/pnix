#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Install-time configuration: language and default editor.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	CONFIGURE="$PNIX_ROOT/scripts/install-configure.sh"
	CONFIG="$PNIX_ROOT/.pnix.local.config"
	TEMPLATE="$PNIX_ROOT/.pnix.config"
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "install-configure: lists the offered languages" {
	run "$CONFIGURE" --list-languages
	[ "$status" -eq 0 ]
	[[ "$output" == *"en|English"* ]]
	[[ "$output" == *"vi|Tiếng Việt"* ]]
	[[ "$output" == *"zh|"* ]]
}

@test "install-configure: --lang writes PNIX_LANG without prompting" {
	run "$CONFIGURE" --lang vi </dev/null
	[ "$status" -eq 0 ]
	[ "$(pnix_config_get PNIX_LANG)" = "vi" ]
}

@test "install-configure: --lang rejects an invalid code" {
	printf 'PNIX_LANG=en\n' >"$CONFIG"
	run "$CONFIGURE" --lang 'not a code' </dev/null
	[ "$status" -ne 0 ]
	[ "$(pnix_config_get PNIX_LANG)" = "en" ]
}

@test "install-configure: --editor writes a command found on PATH" {
	fake="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$fake"
	printf '#!/bin/sh\nexit 0\n' >"$fake/myeditor"
	chmod +x "$fake/myeditor"
	run env PATH="$fake:$PATH" "$CONFIGURE" --editor myeditor </dev/null
	[ "$status" -eq 0 ]
	[ "$(pnix_config_get PNIX_EDITOR)" = "myeditor" ]
}

@test "install-configure: --editor rejects a command not on PATH" {
	run "$CONFIGURE" --editor definitely-not-an-editor-xyz </dev/null
	[ "$status" -ne 0 ]
	! grep -q '^PNIX_EDITOR=definitely-not-an-editor-xyz$' "$CONFIG" 2>/dev/null
}

@test "install-configure: --editor auto clears the key" {
	printf 'PNIX_EDITOR=nano\nPNIX_LANG=en\n' >"$CONFIG"
	run "$CONFIGURE" --editor auto </dev/null
	[ "$status" -eq 0 ]
	run pnix_config_get PNIX_EDITOR
	[ "$status" -eq 1 ]
	grep -q '^# PNIX_EDITOR=$' "$CONFIG"
	[ "$(pnix_config_get PNIX_LANG)" = "en" ]
}

@test "install-configure: --editor @bundled is accepted without a PATH lookup" {
	run "$CONFIGURE" --editor @bundled </dev/null
	[ "$status" -eq 0 ]
	[ "$(pnix_config_get PNIX_EDITOR)" = "@bundled" ]
}

@test "install-configure: non-TTY runs keep the current settings" {
	printf 'PNIX_LANG=en\n' >"$CONFIG"
	run env -u PNIX_NO_PROMPT "$CONFIGURE" </dev/null
	[ "$status" -eq 0 ]
	[[ "$output" == *"Non-interactive install"* ]]
	[ "$(pnix_config_get PNIX_LANG)" = "en" ]
	run pnix_config_get PNIX_EDITOR
	[ "$status" -eq 1 ]
}

@test "install-configure: PNIX_NO_PROMPT=1 skips the prompts" {
	printf 'PNIX_LANG=en\n' >"$CONFIG"
	printf '2\n1\n' >"$BATS_TEST_TMPDIR/input"
	run env PNIX_NO_PROMPT=1 PNIX_ASSUME_TTY=1 "$CONFIGURE" <"$BATS_TEST_TMPDIR/input"
	[ "$status" -eq 0 ]
	[ "$(pnix_config_get PNIX_LANG)" = "en" ]
	run pnix_config_get PNIX_EDITOR
	[ "$status" -eq 1 ]
}

@test "install-configure: interactive language choice by number" {
	printf '2\n\n' >"$BATS_TEST_TMPDIR/input"
	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 "$CONFIGURE" <"$BATS_TEST_TMPDIR/input"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Ngôn ngữ"* ]]
	[ "$(pnix_config_get PNIX_LANG)" = "vi" ]
	[ "$(pnix_config_get PNIX_EDITOR)" = "@bundled" ]
}

@test "install-configure: interactive language choice by code" {
	printf 'de\n\n' >"$BATS_TEST_TMPDIR/input"
	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 "$CONFIGURE" <"$BATS_TEST_TMPDIR/input"
	[ "$status" -eq 0 ]
	[ "$(pnix_config_get PNIX_LANG)" = "de" ]
}

@test "install-configure: invalid language choice keeps the current value" {
	printf 'PNIX_LANG=en\n' >"$CONFIG"
	printf '99\n\n' >"$BATS_TEST_TMPDIR/input"
	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 "$CONFIGURE" <"$BATS_TEST_TMPDIR/input"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Invalid choice"* ]]
	[ "$(pnix_config_get PNIX_LANG)" = "en" ]
}

@test "install-configure: interactive editor choice picks the bundled micro" {
	printf '\n1\n' >"$BATS_TEST_TMPDIR/input"
	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 "$CONFIGURE" <"$BATS_TEST_TMPDIR/input"
	[ "$status" -eq 0 ]
	[[ "$output" == *"micro (bundled)"* ]]
	[ "$(pnix_config_get PNIX_EDITOR)" = "@bundled" ]
}

@test "install-configure: interactive editor choice lists detected editors" {
	fake="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$fake"
	printf '#!/bin/sh\nexit 0\n' >"$fake/fakeed"
	chmod +x "$fake/fakeed"
	printf 'fakeed|Fake Editor|test editor\n' >"$PNIX_ROOT/utils/editors.list"
	printf '\n2\n' >"$BATS_TEST_TMPDIR/input"
	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 PATH="$fake:$PATH" \
		"$CONFIGURE" <"$BATS_TEST_TMPDIR/input"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Fake Editor"* ]]
	[ "$(pnix_config_get PNIX_EDITOR)" = "fakeed" ]
}

@test "install-configure: Enter keeps both current values" {
	printf 'PNIX_LANG=en\nPNIX_EDITOR=nano\n' >"$CONFIG"
	printf '\n\n' >"$BATS_TEST_TMPDIR/input"
	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 "$CONFIGURE" <"$BATS_TEST_TMPDIR/input"
	[ "$status" -eq 0 ]
	[ "$(pnix_config_get PNIX_LANG)" = "en" ]
	[ "$(pnix_config_get PNIX_EDITOR)" = "nano" ]
}

@test "install.sh and Makefile call the configuration step" {
	grep -q 'scripts/install-configure.sh' "$REAL_ROOT/install.sh"
	grep -q 'scripts/install-configure.sh' "$REAL_ROOT/Makefile"
	grep -q '^configure:' "$REAL_ROOT/Makefile"
}
@test "install-configure: creates the local config from the template" {
	printf '# template\nPNIX_LANG=en\n' >"$TEMPLATE"
	run "$CONFIGURE" --lang vi </dev/null
	[ "$status" -eq 0 ]
	[ -f "$CONFIG" ]
	[ "$(pnix_config_get PNIX_LANG)" = "vi" ]
	grep -q '^# template$' "$CONFIG"
	grep -qx 'PNIX_LANG=en' "$TEMPLATE"
}
