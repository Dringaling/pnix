#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Repository artifacts use English comments; translations live in lang/.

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

@test "comments: no Vietnamese diacritics in repo artifacts" {
	run grep -RIniE '^[[:space:]]*#.*[àáảãạăằắẳẵặâầấẩẫậèéẻẽẹêềếểễệìíỉĩịòóỏõọôồốổỗộơờớởỡợùúủũụưừứửữựỳýỷỹỵđ]' \
		"$REAL_ROOT/bin" \
		"$REAL_ROOT/drivers" \
		"$REAL_ROOT/utils" \
		"$REAL_ROOT/scripts" \
		"$REAL_ROOT/Makefile" \
		"$REAL_ROOT/install.sh" \
		"$REAL_ROOT/uninstall.sh"
	[ "$status" -eq 1 ]
}

@test "comments: the guard catches a Vietnamese comment" {
	local file="$BATS_TEST_TMPDIR/bad-comment.sh"
	printf '# ĐỊNH VỊ THƯ MỤC\n' >"$file"
	run grep -IniE '^[[:space:]]*#.*[àáảãạăằắẳẵặâầấẩẫậèéẻẽẹêềếểễệìíỉĩịòóỏõọôồốổỗộơờớởỡợùúủũụưừứửữựỳýỷỹỵđ]' "$file"
	[ "$status" -eq 0 ]
	[[ "$output" == *"ĐỊNH"* ]]
}
