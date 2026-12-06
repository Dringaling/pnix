#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Generic preview renderer: field list, raw values and resolver dispatch.

load helper

bats_require_minimum_version 1.5.0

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
	# shellcheck source=../utils/preview.sh
	source "$PNIX_ROOT/utils/preview.sh"
	export PNIX_DISTRO=void
	export PNIX_LANG=en
	unset PNIX_FZF_CONF
	mkdir -p "$PNIX_ROOT/profiles/void/office"
	cat >"$PNIX_ROOT/profiles/void/office/office.conf" <<'CONF'
NAME="office"
VERSION="1.0_1"
DESC="Office profile"
LONG_DESC="Line one
Line two"
TAGS="office,doc"
WARNING=""
CONF
}

teardown() {
	pnix_test_assert_clean_repo
}

profile_row() {
	printf '[profile]\toffice\tOffice profile\toffice,doc\tenabled\t%s' \
		"$PNIX_ROOT/profiles/void/office/office.conf"
}

@test "preview fields: explicit fields render raw values in order" {
	run pnix_preview_render profile "$(profile_row)" DESC LONG_DESC
	[ "$status" -eq 0 ]
	[[ "$output" == *"Office profile"* ]]
	[[ "$output" == *"Line one"* ]]
	[[ "$output" == *"Line two"* ]]
	desc_line="$(printf '%s\n' "$output" | grep -n 'Office profile' | cut -d: -f1)"
	long_line="$(printf '%s\n' "$output" | grep -n 'Line one' | cut -d: -f1)"
	[ "$desc_line" -lt "$long_line" ]
}

@test "preview fields: config supplies the field list" {
	cat >"$PNIX_ROOT/pnix.fzf.conf" <<'CONF'
[profile]
fields = TAGS, DESC
CONF
	run pnix_preview_render profile "$(profile_row)"
	[ "$status" -eq 0 ]
	[[ "$output" == *"office,doc"* ]]
	[[ "$output" == *"Office profile"* ]]
	tags_line="$(printf '%s\n' "$output" | grep -n 'office,doc' | cut -d: -f1)"
	desc_line="$(printf '%s\n' "$output" | grep -n 'Office profile' | cut -d: -f1)"
	[ "$tags_line" -lt "$desc_line" ]
}

@test "preview fields: missing and empty fields are skipped" {
	cat >"$PNIX_ROOT/pnix.fzf.conf" <<'CONF'
[profile]
fields = DESC, MISSING, WARNING
CONF
	run pnix_preview_render profile "$(profile_row)"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Office profile"* ]]
	[[ "$output" != *"MISSING"* ]]
	[[ "$output" != *"WARNING"* ]]
}

@test "preview fields: package rows map NAME, DESC and TAGS" {
	run pnix_preview_render package $'[catalog]\tfoo\tPackage description\ttag-one,tag-two\t-\t-' NAME DESC TAGS
	[ "$status" -eq 0 ]
	[[ "$output" == *"foo"* ]]
	[[ "$output" == *"Package description"* ]]
	[[ "$output" == *"tag-one,tag-two"* ]]
}

@test "preview fields: a resolver function is dispatched by name" {
	pnix_preview_line_test() {
		local -n c="$1"
		printf 'CUSTOM:%s\n' "${c[name]}"
	}
	run pnix_preview_render profile "$(profile_row)" @test
	[ "$status" -eq 0 ]
	[ "$output" = "CUSTOM:office" ]
}

@test "preview fields: invalid field names are ignored" {
	run pnix_preview_render profile "$(profile_row)" bad-field @BAD
	[ "$status" -eq 0 ]
	[ -z "$output" ]
}

@test "preview fields: PNIX_FZF_CONF overrides the default file" {
	printf '[profile]\nfields = DESC\n' >"$BATS_TEST_TMPDIR/desc.conf"
	printf '[profile]\nfields = TAGS\n' >"$BATS_TEST_TMPDIR/tags.conf"
	export PNIX_FZF_CONF="$BATS_TEST_TMPDIR/tags.conf"
	run pnix_preview_render profile "$(profile_row)"
	[ "$status" -eq 0 ]
	[[ "$output" == *"office,doc"* ]]
	[[ "$output" != *"Office profile"* ]]
}

@test "preview fields: default profile list is stable" {
	run pnix_preview_fields profile
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = "@source" ]
	[ "${lines[1]}" = "NAME" ]
	[ "${lines[2]}" = "DESC" ]
	[ "${lines[3]}" = "TAGS" ]
	[ "${lines[4]}" = "@hooks" ]
	[ "${lines[5]}" = "@path" ]
	[ "${lines[6]}" = "VERSION" ]
	[ "${lines[7]}" = "@deps" ]
	[ "${lines[8]}" = "WARNING" ]
}
