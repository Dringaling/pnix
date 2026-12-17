#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix-select: candidate sources and plain output.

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
	# shellcheck source=../utils/profile.sh
	source "$PNIX_ROOT/utils/profile.sh"
	# shellcheck source=../utils/search.sh
	source "$PNIX_ROOT/utils/search.sh"
	# shellcheck source=../utils/actions.sh
	source "$PNIX_ROOT/utils/actions.sh"
	export PNIX_DISTRO=void
	export PNIX_UI=plain
	mkdir -p "$PNIX_ROOT/catalog" "$PNIX_ROOT/cached_profiles/void/office"
	cat >"$PNIX_ROOT/catalog/void-official.tsv" <<'EOF'
office	libreoffice	Bộ văn phòng	office,doc	office	-
EOF
	cat >"$PNIX_ROOT/cached_profiles/void/office/office.conf" <<'EOF'
NAME="office"
VERSION="1.0_1"
DESC="Office profile"
DEPS="
  git
"
TAGS="pnix metapackage"
EOF
	STUB="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB"
	cat >"$STUB/xbps-query" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  -l) printf 'ii foo-1.0_1 Foo\n' ;;
  -m) printf 'installed-pkg\n' ;;
  *) exit 1 ;;
esac
EOF
	chmod +x "$STUB/xbps-query"
	export PATH="$STUB:$PATH"
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "select: --scope void lists official catalog packages" {
	run "$PNIX_ROOT/bin/pnix-select.sh" --plain --scope void
	[ "$status" -eq 0 ]
	[[ "$output" == *"libreoffice"* ]]
}

@test "select: --scope profile lists profile DEPS" {
	run "$PNIX_ROOT/bin/pnix-select.sh" --plain --scope profile
	[ "$status" -eq 0 ]
	[[ "$output" == *"git"* ]]
}

@test "select: --state installed lists installed packages" {
	run "$PNIX_ROOT/bin/pnix-select.sh" --plain --state installed
	[ "$status" -eq 0 ]
	[[ "$output" == *"installed-pkg"* ]]
}

@test "select: invalid --scope, --source, or --state fails fast" {
	run "$PNIX_ROOT/bin/pnix-select.sh" --plain --scope invalid
	[ "$status" -ne 0 ]
	run "$PNIX_ROOT/bin/pnix-select.sh" --plain --source installed
	[ "$status" -ne 0 ]
	run "$PNIX_ROOT/bin/pnix-select.sh" --plain --state bogus
	[ "$status" -ne 0 ]
}

@test "select: empty candidate set exits non-zero" {
	rm -f "$PNIX_ROOT/catalog/void-official.tsv"
	rm -rf "$PNIX_ROOT/cached_profiles/void/office"
	run "$PNIX_ROOT/bin/pnix-select.sh" --plain --scope void
	[ "$status" -eq 1 ]
}
