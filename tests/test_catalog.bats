#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix catalog: normalization, parsing, matching and validation.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/catalog.sh
	source "$PNIX_ROOT/utils/catalog.sh"
	mkdir -p "$PNIX_ROOT/catalog"
	CATALOG="$PNIX_ROOT/catalog/void-catalog.tsv"
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "normalize: Vietnamese diacritics and đ" {
	run pnix_keyword_normalize "Văn Bản Đọc PDF"
	[ "$status" -eq 0 ]
	[ "$output" = "van ban doc pdf" ]

	run pnix_keyword_normalize "Gõ Tiếng Việt"
	[ "$output" = "go tieng viet" ]

	run pnix_keyword_normalize "Ắ"
	[ "$output" = "a" ]

	run pnix_keyword_normalize "ƠƯĐ"
	[ "$output" = "oud" ]
}

@test "normalize: punctuation, spaces and Latin accents" {
	run pnix_keyword_normalize "foo-bar_baz   café"
	[ "$output" = "foo bar baz cafe" ]

	run pnix_keyword_normalize "日本語"
	[ "$output" = "日本語" ]

	run pnix_keyword_normalize "..."
	[ -z "$output" ]
}

@test "catalog: parses valid rows and ignores comments" {
	cat >"$CATALOG" <<'EOF'
# keywords	package	desc	tags	profiles	note
office,word	libreoffice	Bộ văn phòng	office,doc	office	-
gõ tiếng việt,unikey	fcitx5-unikey	Bộ gõ Unikey	input,vi	-	cần logout

pdf	zathura	Đọc PDF	pdf,viewer	-	-
EOF
	run pnix_catalog_rows "$CATALOG"
	[ "$status" -eq 0 ]
	[ "${#lines[@]}" -eq 3 ]
	[[ "${lines[0]}" == *"libreoffice"* ]]
	[[ "${lines[1]}" == *"cần logout"* ]]
}

@test "catalog: missing file fails with a message" {
	run pnix_catalog_rows "$PNIX_ROOT/catalog/missing.tsv"
	[ "$status" -eq 1 ]
	[[ "$output" == *"Catalog file not found"* ]]
}

@test "catalog: rejects wrong column count" {
	printf 'office\tlibreoffice\tDesc\t-\t-\n' >"$CATALOG"
	run pnix_catalog_rows "$CATALOG"
	[ "$status" -eq 1 ]
	[[ "$output" == *"expected 6 columns"* ]]
}

@test "catalog: rejects invalid package names" {
	printf 'office\tLibre Office\tDesc\t-\t-\t-\n' >"$CATALOG"
	run pnix_catalog_rows "$CATALOG"
	[ "$status" -eq 1 ]
	[[ "$output" == *"invalid package name"* ]]
}

@test "catalog: rejects descriptions over 80 characters" {
	long="$(printf 'a%.0s' {1..81})"
	printf 'office\tlibreoffice\t%s\t-\t-\t-\n' "$long" >"$CATALOG"
	run pnix_catalog_rows "$CATALOG"
	[ "$status" -eq 1 ]
	[[ "$output" == *"longer than 80"* ]]
}

@test "catalog: accepts CRLF and missing trailing newline" {
	printf 'office\tlibreoffice\tDesc\t-\t-\t-\r\n' >"$CATALOG"
	run pnix_catalog_rows "$CATALOG"
	[ "$status" -eq 0 ]
	[[ "$output" != *$'\r'* ]]

	printf 'pdf\tzathura\tDesc\t-\t-\t-' >"$CATALOG"
	run pnix_catalog_rows "$CATALOG"
	[ "$status" -eq 0 ]
	[[ "$output" == *"zathura"* ]]
}

@test "catalog: match is case-insensitive and ANDs words" {
	cat >"$CATALOG" <<'EOF'
office,word	libreoffice	Bộ văn phòng	office,doc	office	-
gõ tiếng việt,unikey	fcitx5-unikey	Bộ gõ Unikey	input,vi	-	-
pdf	zathura	Đọc PDF	pdf,viewer	-	-
EOF
	run pnix_catalog_match "$CATALOG" "OFFICE"
	[ "$status" -eq 0 ]
	[[ "$output" == *"libreoffice"* ]]

	run pnix_catalog_match "$CATALOG" "go tieng viet"
	[ "$status" -eq 0 ]
	[[ "$output" == *"fcitx5-unikey"* ]]

	run pnix_catalog_match "$CATALOG" "office pdf"
	[ "$status" -eq 1 ]
	[ -z "$output" ]
}

@test "catalog: dedupe keeps the first row per package" {
	rows=$'a\tlibreoffice\tone\t-\t-\t-\nb\tlibreoffice\ttwo\t-\t-\t-\nc\tzathura\tthree\t-\t-\t-'
	run bash -c 'source "$1/utils/catalog.sh"; printf "%s\n" "$2" | pnix_catalog_dedupe' _ "$PNIX_ROOT" "$rows"
	[ "$status" -eq 0 ]
	[ "${#lines[@]}" -eq 2 ]
	[[ "${lines[0]}" == *"one"* ]]
	[[ "${lines[1]}" == *"zathura"* ]]
}

@test "catalog-check: accepts the shipped-style catalog" {
	cat >"$CATALOG" <<'EOF'
# comment
office	libreoffice	Bộ văn phòng	office	office	-
pdf	zathura	Đọc PDF	pdf	-	-
EOF
	run env PNIX_PROFILES_ROOT="$PNIX_ROOT" "$PNIX_ROOT/scripts/catalog-check.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Checked"* ]]
}

@test "catalog-check: rejects duplicates and bad rows" {
	cat >"$CATALOG" <<'EOF'
office	libreoffice	One	-	-	-
pdf	libreoffice	Two	-	-	-
EOF
	run env PNIX_PROFILES_ROOT="$PNIX_ROOT" "$PNIX_ROOT/scripts/catalog-check.sh"
	[ "$status" -eq 1 ]
	[[ "$output" == *"duplicate package"* ]]

	printf 'office\tlibreoffice\tDesc\t-\t-\n' >"$CATALOG"
	run env PNIX_PROFILES_ROOT="$PNIX_ROOT" "$PNIX_ROOT/scripts/catalog-check.sh"
	[ "$status" -eq 1 ]
	[[ "$output" == *"expected 6 columns"* ]]
}

@test "catalog-check: --strict fails when no catalog exists" {
	rm -f "$CATALOG"
	run env PNIX_PROFILES_ROOT="$PNIX_ROOT" "$PNIX_ROOT/scripts/catalog-check.sh" --strict
	[ "$status" -eq 1 ]
	[[ "$output" == *"No catalog files"* ]]
}

@test "catalog-check: help exits zero" {
	run env PNIX_PROFILES_ROOT="$PNIX_ROOT" "$PNIX_ROOT/scripts/catalog-check.sh" --help
	[ "$status" -eq 0 ]
	[[ "$output" == *"Usage:"* ]]
}
