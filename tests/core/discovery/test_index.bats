#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/index.sh: normalized index cache and search parity.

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
	# shellcheck source=../utils/catalog.sh
	source "$PNIX_ROOT/utils/catalog.sh"
	# shellcheck source=../utils/keyword.sh
	source "$PNIX_ROOT/utils/keyword.sh"
	# shellcheck source=../utils/index.sh
	source "$PNIX_ROOT/utils/index.sh"
	export PNIX_DISTRO=void
	rm -rf "$PNIX_INDEX_CACHE_DIR"
	mkdir -p "$PNIX_INDEX_CACHE_DIR" "$PNIX_ROOT/catalog" "$PNIX_ROOT/profiles/void/office"
	cat >"$PNIX_ROOT/profiles/void/office/office.conf" <<'EOF'
NAME="office"
VERSION="1.0_1"
DESC="Office profile"
DEPS="
  git
"
TAGS="office"
EOF
	cat >"$PNIX_ROOT/catalog/void-official.tsv" <<'EOF'
office,word	libreoffice	Bộ văn phòng	office,doc	office	-
pdf,viewer	zathura	Đọc PDF	pdf,viewer	-	-
EOF
}

teardown() {
	pnix_test_assert_clean_repo
}

index_file() {
	find "$PNIX_INDEX_CACHE_DIR" -name '*.tsv' -type f | head -1
}

@test "index: build writes profile and catalog rows with 600 permissions" {
	pnix_index_build
	file="$(index_file)"
	[ -n "$file" ]
	[ "$(stat -c '%a' "$file")" = "600" ]
	[ "$(awk -F'\t' 'NF != 8 { bad=1 } END { print bad+0 }' "$file")" -eq 0 ]
	grep -q $'^profile\toffice\t' "$file"
	grep -q $'^catalog\tlibreoffice\t' "$file"
}

@test "index: load builds on first use and reuses the file" {
	run pnix_index_load
	[ "$status" -eq 0 ]
	[[ "$output" == *"office"* ]]
	file="$(index_file)"
	before="$(stat -c '%Y' "$file")"
	sleep 1
	run pnix_index_load
	[ "$status" -eq 0 ]
	[ "$(stat -c '%Y' "$file")" = "$before" ]
}

@test "index: PNIX_INDEX_CACHE=0 disables the cache" {
	export PNIX_INDEX_CACHE=0
	run pnix_index_load
	[ "$status" -eq 1 ]
	[ -z "$(index_file)" ]
}

@test "index: profile change invalidates the cache" {
	pnix_index_build
	old="$(index_file)"
	sleep 1
	cat >"$PNIX_ROOT/profiles/void/office/office.conf" <<'EOF'
NAME="office"
VERSION="1.0_1"
DESC="Changed office"
DEPS="git"
TAGS="office changed"
EOF
	pnix_index_build
	new="$(index_file)"
	[ "$new" != "$old" ]
	run pnix_index_load
	[[ "$output" == *"changed"* ]]
}

@test "index: catalog change invalidates the cache" {
	pnix_index_build
	old="$(index_file)"
	sleep 1
	printf 'pdf,reader\tokular\tPDF reader\tpdf,viewer\t-\t-\n' >>"$PNIX_ROOT/catalog/void-official.tsv"
	pnix_index_build
	new="$(index_file)"
	[ "$new" != "$old" ]
	run pnix_index_load
	[[ "$output" == *"okular"* ]]
}

@test "index: corrupt cache is rebuilt" {
	pnix_index_build
	file="$(index_file)"
	printf 'broken\n' >"$file"
	run pnix_index_load
	[ "$status" -eq 0 ]
	[[ "$output" == *"office"* ]]
	[ "$(awk -F'\t' 'NF != 8 { bad=1 } END { print bad+0 }' "$file")" -eq 0 ]
}

@test "index: --refresh-index rebuilds before searching" {
	run "$PNIX_ROOT/bin/pnix-search.sh" --plain --refresh-index office
	[ "$status" -eq 0 ]
	[ -n "$(index_file)" ]
	[[ "$output" == *"libreoffice"* ]]
}

@test "index: cached and uncached search output match" {
	run env PNIX_INDEX_CACHE=1 "$PNIX_ROOT/bin/pnix-search.sh" --plain office
	[ "$status" -eq 0 ]
	cached="$output"
	run env PNIX_INDEX_CACHE=0 "$PNIX_ROOT/bin/pnix-search.sh" --plain office
	[ "$status" -eq 0 ]
	[ "$cached" = "$output" ]
}

@test "index: --names parity with and without cache" {
	run env PNIX_INDEX_CACHE=1 "$PNIX_ROOT/bin/pnix-search.sh" --names office
	[ "$status" -eq 0 ]
	cached="$output"
	run env PNIX_INDEX_CACHE=0 "$PNIX_ROOT/bin/pnix-search.sh" --names office
	[ "$status" -eq 0 ]
	[ "$cached" = "$output" ]
}
