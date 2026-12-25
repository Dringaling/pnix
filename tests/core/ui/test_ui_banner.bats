#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Banner rendering with gum style and its plain fallback.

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
	# shellcheck source=../utils/ui.sh
	source "$PNIX_ROOT/utils/ui.sh"
	STUB="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB"
	cat >"$STUB/gum" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_GUM_LOG:?}"
cmd="${1:-}"
shift || true
case "$cmd" in
	style)
		sep=0
		for arg in "$@"; do
			if [ "$sep" -eq 1 ]; then
				printf '%s\n' "$arg"
			elif [ "$arg" = "--" ]; then
				sep=1
			fi
		done
		;;
	*) exit 1 ;;
esac
EOF
	chmod +x "$STUB/gum"
	export PNIX_GUM_BIN="$STUB/gum"
	export MOCK_GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	export PNIX_UI=gum
	unset PNIX_NO_PROMPT
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "banner: gum style renders the title and subtitle" {
	run bash -c 'source "$1/utils/common.sh"; source "$1/utils/ui.sh"; pnix_ui_banner "pnix-search" "pdf · 2 results · catalog"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" == *"pnix-search"* ]]
	[[ "$output" == *"pdf · 2 results · catalog"* ]]
	grep -q '^style' "$MOCK_GUM_LOG"
}

@test "banner: uses the SLS08 foreground and border colors" {
	run bash -c 'source "$1/utils/common.sh"; source "$1/utils/ui.sh"; pnix_ui_banner "pnix-search" "sub"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	grep -q -- '--foreground #ffecd6' "$MOCK_GUM_LOG"
	grep -q -- '--border-foreground #d08159' "$MOCK_GUM_LOG"
	grep -q -- '--border rounded' "$MOCK_GUM_LOG"
}

@test "banner: plain mode prints a single text line without gum" {
	run bash -c 'source "$1/utils/common.sh"; source "$1/utils/ui.sh"; export PNIX_UI=plain; pnix_ui_banner "pnix-search" "sub"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "$output" = "pnix-search: sub" ]
	[ ! -s "$MOCK_GUM_LOG" ]
}

@test "banner: PNIX_NO_PROMPT prints nothing" {
	run bash -c 'source "$1/utils/common.sh"; source "$1/utils/ui.sh"; export PNIX_NO_PROMPT=1; pnix_ui_banner "pnix-search" "sub"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ -z "$output" ]
	[ ! -s "$MOCK_GUM_LOG" ]
}

@test "banner: missing gum falls back to text" {
	unset PNIX_GUM_BIN
	run bash -c 'source "$1/utils/common.sh"; source "$1/utils/ui.sh"; pnix_ui_banner "pnix-search" "sub"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "$output" = "pnix-search: sub" ]
}

@test "banner: long text does not fail" {
	long="$(printf 'x%.0s' $(seq 1 300))"
	run bash -c 'source "$1/utils/common.sh"; source "$1/utils/ui.sh"; pnix_ui_banner "pnix-search" "$2"' _ "$PNIX_ROOT" "$long"
	[ "$status" -eq 0 ]
	[[ "$output" == *"$long"* ]]
}

@test "banner: --plain search skips the banner" {
	mkdir -p "$PNIX_ROOT/catalog/void"
	printf 'name\trepo_id\tdesc\tnote\ttags\trepo_url\tlong_desc\nlibreoffice\tvoid\tOffice suite\t\toffice\t\t\n' >"$PNIX_ROOT/catalog/void/void-official.tsv"
	run "$PNIX_ROOT/bin/pnix-search.sh" --plain office
	[ "$status" -eq 0 ]
	[ ! -s "$MOCK_GUM_LOG" ]
}

@test "banner: --names search skips the banner" {
	mkdir -p "$PNIX_ROOT/catalog/void"
	printf 'name\trepo_id\tdesc\tnote\ttags\trepo_url\tlong_desc\nlibreoffice\tvoid\tOffice suite\t\toffice\t\t\n' >"$PNIX_ROOT/catalog/void/void-official.tsv"
	run "$PNIX_ROOT/bin/pnix-search.sh" --names office
	[ "$status" -eq 0 ]
	[ ! -s "$MOCK_GUM_LOG" ]
}
