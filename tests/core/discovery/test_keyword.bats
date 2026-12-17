#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix keyword map: parsing, validation and Vietnamese/English expansion.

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
	# shellcheck source=../utils/keyword.sh
	source "$PNIX_ROOT/utils/keyword.sh"
	mkdir -p "$PNIX_ROOT/catalog"
	MAP="$PNIX_ROOT/catalog/keyword-map.tsv"
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "keyword-map: parses valid rows" {
	cat >"$MAP" <<'EOF'
# lang	term	en_keywords	note
vi	van ban	document	-
vi	go tieng viet	unikey	-
fr	bureau	office	-
EOF
	run pnix_keyword_map_rows "$MAP"
	[ "$status" -eq 0 ]
	[ "${#lines[@]}" -eq 3 ]
	[[ "${lines[0]}" == "vi"$'\t'"van ban"$'\t'"document"$'\t'"-" ]]
}

@test "keyword-map: rejects wrong column count" {
	printf 'vi\tvan ban\tdocument\n' >"$MAP"
	run pnix_keyword_map_rows "$MAP"
	[ "$status" -eq 1 ]
	[[ "$output" == *"expected 4 columns"* ]]
}

@test "keyword-map: rejects invalid language codes" {
	printf 'vietnamese\tvan ban\tdocument\t-\n' >"$MAP"
	run pnix_keyword_map_rows "$MAP"
	[ "$status" -eq 1 ]
	[[ "$output" == *"invalid language code"* ]]
}

@test "keyword-map: rejects terms that are not normalized" {
	printf 'vi\tvăn bản\tdocument\t-\n' >"$MAP"
	run pnix_keyword_map_rows "$MAP"
	[ "$status" -eq 1 ]
	[[ "$output" == *"normalized lower case"* ]]
}

@test "keyword-map: rejects empty or too many English keywords" {
	printf 'vi\tvan ban\t\t-\n' >"$MAP"
	run pnix_keyword_map_rows "$MAP"
	[ "$status" -eq 1 ]
	[[ "$output" == *"1 or 2 English keywords"* ]]

	printf 'vi\tvan ban\tdocument,text,word\t-\n' >"$MAP"
	run pnix_keyword_map_rows "$MAP"
	[ "$status" -eq 1 ]
	[[ "$output" == *"1 or 2 English keywords"* ]]
}

@test "keyword-map: rejects duplicate lang/term pairs" {
	cat >"$MAP" <<'EOF'
vi	van ban	document	-
vi	van ban	text	-
EOF
	run pnix_keyword_map_rows "$MAP"
	[ "$status" -eq 1 ]
	[[ "$output" == *"duplicate term"* ]]
}

@test "keyword-map: accepts CRLF and empty note" {
	printf 'vi\tvan ban\tdocument\t\r\n' >"$MAP"
	run pnix_keyword_map_rows "$MAP"
	[ "$status" -eq 0 ]
	[[ "$output" == *$'\t-' ]]
}

@test "expand: exact, overlap, prefix and no match" {
	cat >"$MAP" <<'EOF'
vi	van ban	document	-
vi	soan thao	editor	-
vi	go tieng viet	unikey	-
EOF
	run pnix_keyword_expand "văn bản"
	[ "$status" -eq 0 ]
	[ "$output" = "document" ]

	run pnix_keyword_expand "văn bản word"
	[ "$status" -eq 0 ]
	[ "$output" = "document" ]

	run pnix_keyword_expand "soan"
	[ "$status" -eq 0 ]
	[ "$output" = "editor" ]

	run pnix_keyword_expand "khong ton tai"
	[ "$status" -eq 1 ]
	[ -z "$output" ]
}

@test "expand: other languages and non-Latin exact" {
	cat >"$MAP" <<'EOF'
fr	bureau	office	-
de	buro	office	-
ja	日本語	document	-
EOF
	run pnix_keyword_expand "bureau"
	[ "$status" -eq 0 ]
	[ "$output" = "office" ]

	run pnix_keyword_expand "日本語"
	[ "$status" -eq 0 ]
	[ "$output" = "document" ]
}

@test "expand: PNIX_LANG breaks exact-match ties" {
	cat >"$MAP" <<'EOF'
fr	van ban	bureau	-
vi	van ban	document	-
EOF
	run env PNIX_LANG=vi bash -c 'source "$1/utils/common.sh"; source "$1/utils/keyword.sh"; pnix_keyword_expand "van ban"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = "document" ]
}

@test "expand: returns at most two English keywords" {
	cat >"$MAP" <<'EOF'
vi	van ban	document,text	-
EOF
	run pnix_keyword_expand "van ban"
	[ "$status" -eq 0 ]
	[ "${#lines[@]}" -eq 2 ]
	[ "${lines[0]}" = "document" ]
	[ "${lines[1]}" = "text" ]
}

@test "explain: prints query, normalized form and English terms" {
	cat >"$MAP" <<'EOF'
vi	van ban	document	-
EOF
	run pnix_keyword_explain "văn bản"
	[ "$status" -eq 0 ]
	[[ "$output" == *"query: văn bản"* ]]
	[[ "$output" == *"normalized: van ban"* ]]
	[[ "$output" == *"english: document"* ]]
}

@test "catalog-check: validates keyword-map too" {
	cat >"$PNIX_ROOT/catalog/void-official.tsv" <<'EOF'
office	libreoffice	Bộ văn phòng	office	office	-
EOF
	cat >"$MAP" <<'EOF'
vi	van ban	document	-
EOF
	run env PNIX_PROFILES_ROOT="$PNIX_ROOT" "$PNIX_ROOT/scripts/catalog-check.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"keyword(s)"* ]]

	printf 'vi\tvăn bản\tdocument\t-\n' >"$MAP"
	run env PNIX_PROFILES_ROOT="$PNIX_ROOT" "$PNIX_ROOT/scripts/catalog-check.sh"
	[ "$status" -eq 1 ]
	[[ "$output" == *"normalized lower case"* ]]
}
