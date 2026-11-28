#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Help and markdown rendering through the gum wrapper.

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
	unset PNIX_NO_PROMPT PNIX_UI_MARKDOWN PNIX_UI_MARKDOWN_LINES
	export PNIX_UI=auto
	export PNIX_ASSUME_TTY=1
	STUB_DIR="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB_DIR"
	HELP_DIR="$BATS_TEST_TMPDIR/help"
	mkdir -p "$HELP_DIR"
	export GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	: >"$GUM_LOG"
	make_gum_stub
}

teardown() {
	pnix_test_assert_clean_repo
}

# Write a stub gum that logs invocations and renders through RENDERED/PAGED.
make_gum_stub() {
	cat >"$STUB_DIR/gum" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${GUM_LOG:?}"
case "${1:-}" in
	format)
		case "${GUM_FORMAT_MODE:-ok}" in
			fail)
				cat > /dev/null
				exit 1
				;;
			partial)
				cat > /dev/null
				printf 'PARTIAL\n'
				exit 1
				;;
			empty)
				cat > /dev/null
				exit 0
				;;
		esac
		while IFS= read -r line || [ -n "$line" ]; do
			printf 'RENDERED %s\n' "$line"
		done
		;;
	pager)
		case "${GUM_PAGER_MODE:-ok}" in
			fail)
				cat > /dev/null
				exit 1
				;;
		esac
		cat > /dev/null
		printf 'PAGED\n'
		;;
esac
EOF
	chmod +x "$STUB_DIR/gum"
	export PNIX_GUM_BIN="$STUB_DIR/gum"
}

write_help() {
	local name="$1" lang="$2" text="$3"
	printf '%s\n' "$text" >"$HELP_DIR/${name}.${lang}.help"
}

write_lines() {
	local name="$1" lang="$2" count="$3" index
	: >"$HELP_DIR/${name}.${lang}.help"
	for ((index = 1; index <= count; index++)); do
		printf 'line %s\n' "$index" >>"$HELP_DIR/${name}.${lang}.help"
	done
}

@test "show_help: no TTY prints the raw markdown" {
	write_help pnix-test en '# pnix-test'
	export PNIX_ASSUME_TTY=0
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[[ "$output" == *"# pnix-test"* ]]
	[[ "$output" != *"RENDERED"* ]]
	[ ! -s "$GUM_LOG" ]
}

@test "show_help: PNIX_UI=plain prints the raw markdown" {
	write_help pnix-test en '# pnix-test'
	export PNIX_UI=plain
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[[ "$output" == *"# pnix-test"* ]]
	[ ! -s "$GUM_LOG" ]
}

@test "show_help: PNIX_NO_PROMPT=1 prints the raw markdown" {
	write_help pnix-test en '# pnix-test'
	export PNIX_NO_PROMPT=1
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[[ "$output" == *"# pnix-test"* ]]
	[ ! -s "$GUM_LOG" ]
}

@test "show_help: PNIX_UI_MARKDOWN=plain prints the raw markdown" {
	write_help pnix-test en '# pnix-test'
	export PNIX_UI_MARKDOWN=plain
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[[ "$output" == *"# pnix-test"* ]]
	[ ! -s "$GUM_LOG" ]
}

@test "show_help: missing gum prints the raw markdown" {
	write_help pnix-test en '# pnix-test'
	export PNIX_GUM_BIN="$STUB_DIR/missing-gum"
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[[ "$output" == *"# pnix-test"* ]]
}

@test "show_help: renders frontend and backend as one document" {
	write_help pnix-test en '# PNIX HELP'
	write_help xbpsix-test en '# BACKEND HELP'
	export PNIX_UI_MARKDOWN_LINES=10
	run show_help pnix-test "$HELP_DIR" xbpsix-test
	[ "$status" -eq 0 ]
	[[ "$output" == *"RENDERED # PNIX HELP"* ]]
	[[ "$output" == *"RENDERED # BACKEND HELP"* ]]
	[ "$(grep -c '^format' "$GUM_LOG")" -eq 1 ]
	[ "$(grep -c '^pager' "$GUM_LOG")" -eq 0 ]
}

@test "show_help: short help renders without the pager" {
	write_help pnix-test en '# pnix-test'
	export PNIX_UI_MARKDOWN_LINES=10
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[[ "$output" == *"RENDERED # pnix-test"* ]]
	[[ "$output" != *"PAGED"* ]]
	grep -q '^format' "$GUM_LOG"
	! grep -q '^pager' "$GUM_LOG"
}

@test "show_help: auto is the default mode" {
	write_help pnix-test en '# pnix-test'
	export PNIX_UI_MARKDOWN_LINES=10
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[[ "$output" == *"RENDERED"* ]]
	! grep -q '^pager' "$GUM_LOG"
}

@test "show_help: long help opens the pager" {
	write_lines pnix-test en 20
	export PNIX_UI_MARKDOWN_LINES=10
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[[ "$output" == *"PAGED"* ]]
	grep -q '^format' "$GUM_LOG"
	grep -q '^pager' "$GUM_LOG"
}

@test "show_help: PNIX_UI_MARKDOWN=pager always opens the pager" {
	write_help pnix-test en '# pnix-test'
	export PNIX_UI_MARKDOWN=pager
	export PNIX_UI_MARKDOWN_LINES=100
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[[ "$output" == *"PAGED"* ]]
	grep -q '^pager' "$GUM_LOG"
}

@test "show_help: PNIX_UI_MARKDOWN_LINES=0 always opens the pager" {
	write_help pnix-test en '# pnix-test'
	export PNIX_UI_MARKDOWN_LINES=0
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[[ "$output" == *"PAGED"* ]]
	grep -q '^pager' "$GUM_LOG"
}

@test "show_help: invalid line limit falls back to 24 rows" {
	write_lines pnix-test en 20
	export PNIX_UI_MARKDOWN_LINES=abc
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	! grep -q '^pager' "$GUM_LOG"

	: >"$GUM_LOG"
	write_lines pnix-test en 30
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	grep -q '^pager' "$GUM_LOG"
}

@test "show_help: format failure falls back to cat" {
	write_help pnix-test en '# pnix-test'
	export GUM_FORMAT_MODE=fail
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[[ "$output" == *"# pnix-test"* ]]
	[[ "$output" != *"RENDERED"* ]]
}

@test "show_help: empty render falls back to cat" {
	write_help pnix-test en '# pnix-test'
	export GUM_FORMAT_MODE=empty
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[[ "$output" == *"# pnix-test"* ]]
	[[ "$output" != *"RENDERED"* ]]
}

@test "show_help: partial render is not printed twice" {
	write_help pnix-test en '# pnix-test'
	export GUM_FORMAT_MODE=partial
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[[ "$output" == *"# pnix-test"* ]]
	[[ "$output" != *"PARTIAL"* ]]
}

@test "show_help: pager failure reprints the rendered content" {
	write_help pnix-test en '# pnix-test'
	export PNIX_UI_MARKDOWN=pager
	export GUM_PAGER_MODE=fail
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[[ "$output" == *"RENDERED # pnix-test"* ]]
	[[ "$output" != *"PAGED"* ]]
}

@test "show_help: format does not force a theme" {
	write_help pnix-test en '# pnix-test'
	export GUM_FORMAT_THEME=dark
	export PNIX_UI_MARKDOWN_LINES=10
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	! grep -q -- '--theme' "$GUM_LOG"
}

@test "show_help: renders the selected language" {
	write_help pnix-test en '# EN HELP'
	write_help pnix-test vi '# VI HELP'
	export PNIX_LANG=vi
	export PNIX_UI_MARKDOWN_LINES=10
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[[ "$output" == *"RENDERED # VI HELP"* ]]
	[[ "$output" != *"EN HELP"* ]]
}

@test "pnix_ui_markdown: renders multiple files as one document" {
	printf '# ONE\n' >"$BATS_TEST_TMPDIR/one.md"
	printf '# TWO\n' >"$BATS_TEST_TMPDIR/two.md"
	export PNIX_UI_MARKDOWN_LINES=10
	run pnix_ui_markdown "$BATS_TEST_TMPDIR/one.md" "$BATS_TEST_TMPDIR/two.md"
	[ "$status" -eq 0 ]
	[[ "$output" == *"RENDERED # ONE"* ]]
	[[ "$output" == *"RENDERED # TWO"* ]]
	[ "$(grep -c '^format' "$GUM_LOG")" -eq 1 ]
}

@test "pnix_ui_markdown: no arguments returns 1" {
	run pnix_ui_markdown
	[ "$status" -eq 1 ]
	[ -z "$output" ]
	[ ! -s "$GUM_LOG" ]
}

@test "pnix_ui_markdown: no TTY returns 1 without printing" {
	printf '# ONE\n' >"$BATS_TEST_TMPDIR/one.md"
	export PNIX_ASSUME_TTY=0
	run pnix_ui_markdown "$BATS_TEST_TMPDIR/one.md"
	[ "$status" -eq 1 ]
	[ -z "$output" ]
	[ ! -s "$GUM_LOG" ]
}

@test "show_help: missing help files still error" {
	run show_help pnix-missing "$HELP_DIR"
	[ "$status" -ne 0 ]
	[[ "$output" == *"No help file found"* ]]
}

@test "show_help: real command help stays plain off a TTY" {
	export PNIX_ASSUME_TTY=0
	run "$PNIX_ROOT/bin/pnix-install.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"# pnix-install"* ]]
	[[ "$output" == *"# xbpsix-install"* ]]
}
