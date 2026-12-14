#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Fail-first tests for Module 161 (Void templates & profiles SRC_* refactor).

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

@test "Module 161 fail-first: Void template drops SRC_UPDATE, uses SRC_CLEAN=clean, and references xbps-binpkgs" {
	local tpl="$PROFILES_ROOT/templates/void/pnix-profile.conf.template"
	[ -f "$tpl" ]
	! grep -q 'SRC_UPDATE' "$tpl"
	! grep -q 'SRC_CLEAN=build' "$tpl"
	! grep -q 'hostdir/binpkgs' "$tpl"
	grep -q 'SRC_CLEAN=clean' "$tpl"
	grep -q 'none, clean, zap' "$tpl"
	grep -q 'xbps-binpkgs' "$tpl"
}

@test "Module 161 fail-first: templates/lang/vi/void.log drops conf.SRC_UPDATE and updates SRC_KEEP_BINPKGS & SRC_CLEAN" {
	local log="$PROFILES_ROOT/templates/lang/vi/void.log"
	[ -f "$log" ]
	! grep -q '^conf\.SRC_UPDATE|' "$log"
	! grep -q 'hostdir/binpkgs' "$log"
	! grep -q 'none, build, zap' "$log"
	grep -q 'xbps-binpkgs' "$log"
	grep -q 'none, clean, zap' "$log"
}

@test "Module 161 fail-first: no Void cached profile contains SRC_UPDATE, SRC_CLEAN=build, or hostdir/binpkgs" {
	local dir="$PROFILES_ROOT/cached_profiles/void"
	[ -d "$dir" ]
	! grep -rn 'SRC_UPDATE' "$dir"
	! grep -rn 'SRC_CLEAN=build' "$dir"
	! grep -rn 'hostdir/binpkgs' "$dir"
}
