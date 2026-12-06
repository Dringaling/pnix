#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Terminal markdown formatting: word wrap, tables and file separators.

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
	unset PNIX_NO_PROMPT PNIX_UI_MARKDOWN PNIX_UI_MARKDOWN_LINES GUM_FORMAT_THEME
	export PNIX_UI=auto
	export PNIX_ASSUME_TTY=1
	export PNIX_UI_MARKDOWN_LINES=100
	STUB_DIR="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB_DIR"
	HELP_DIR="$BATS_TEST_TMPDIR/help"
	mkdir -p "$HELP_DIR"
	export GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	export GUM_THEME_LOG="$BATS_TEST_TMPDIR/theme.log"
	export GUM_STDIN="$BATS_TEST_TMPDIR/gum.stdin"
	export GUM_COLOR_LOG="$BATS_TEST_TMPDIR/color.log"
	: >"$GUM_LOG"
	: >"$GUM_THEME_LOG"
	: >"$GUM_STDIN"
	: >"$GUM_COLOR_LOG"
	make_gum_stub
}

teardown() {
	pnix_test_assert_clean_repo
}

# Stub gum that records args, theme and stdin, then prints a marker.
make_gum_stub() {
	cat >"$STUB_DIR/gum" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${GUM_LOG:?}"
printf '%s\n' "${GUM_FORMAT_THEME:-}" >>"${GUM_THEME_LOG:?}"
printf '%s\n' "${CLICOLOR_FORCE:-}" >>"${GUM_COLOR_LOG:?}"
case "${1:-}" in
	format)
		case "${GUM_FORMAT_MODE:-ok}" in
			fail)
				cat > /dev/null
				exit 1
				;;
			ansi)
				cat > /dev/null
				printf '\033[38;5;215m%s\033[0m\n' \
					'one two three four five six seven eight nine ten'
				;;
		esac
		cat >"${GUM_STDIN:?}"
		printf 'FORMATTED\n'
		;;
	pager)
		cat > /dev/null
		printf 'PAGED\n'
		;;
esac
EOF
	chmod +x "$STUB_DIR/gum"
	export PNIX_GUM_BIN="$STUB_DIR/gum"
}

format_md() {
	local width="$1" input="$2"
	awk -v width="$width" -f "$PNIX_ROOT/utils/markdown.awk" "$input"
}

wrap_ansi() {
	local width="$1"
	awk -v width="$width" -f "$PNIX_ROOT/utils/ansi-wrap.awk"
}

write_help() {
	local name="$1" lang="$2" text="$3"
	printf '%s\n' "$text" >"$HELP_DIR/${name}.${lang}.help"
}

@test "format: wraps a paragraph at word boundaries" {
	printf '%s\n' 'one two three four five six seven eight nine ten' >"$BATS_TEST_TMPDIR/in.md"
	run format_md 20 "$BATS_TEST_TMPDIR/in.md"
	[ "$status" -eq 0 ]
	[ "$output" = $'one two three four\nfive six seven eight\nnine ten' ]
}

@test "format: keeps a word longer than the width intact" {
	printf '%s\n' 'supercalifragilisticexpialidocious short' >"$BATS_TEST_TMPDIR/in.md"
	run format_md 10 "$BATS_TEST_TMPDIR/in.md"
	[ "$status" -eq 0 ]
	[ "$output" = $'supercalifragilisticexpialidocious\nshort' ]
}

@test "format: keeps an inline code span together" {
	printf '%s\n' '`xbps-install -Suy` now' >"$BATS_TEST_TMPDIR/in.md"
	run format_md 12 "$BATS_TEST_TMPDIR/in.md"
	[ "$status" -eq 0 ]
	[ "$output" = $'`xbps-install -Suy`\nnow' ]
}

@test "format: wraps a bullet with a hanging indent" {
	printf '%s\n' '- alpha beta gamma delta' >"$BATS_TEST_TMPDIR/in.md"
	run format_md 14 "$BATS_TEST_TMPDIR/in.md"
	[ "$status" -eq 0 ]
	[ "$output" = $'- alpha beta\n  gamma delta' ]
}

@test "format: wraps a numbered item with a hanging indent" {
	printf '%s\n' '1. alpha beta gamma' >"$BATS_TEST_TMPDIR/in.md"
	run format_md 12 "$BATS_TEST_TMPDIR/in.md"
	[ "$status" -eq 0 ]
	[ "$output" = $'1. alpha\n   beta\n   gamma' ]
}

@test "format: leaves headings unchanged" {
	printf '%s\n' '## A very long heading with many words' >"$BATS_TEST_TMPDIR/in.md"
	run format_md 20 "$BATS_TEST_TMPDIR/in.md"
	[ "$status" -eq 0 ]
	[ "$output" = '## A very long heading with many words' ]
}

@test "format: leaves a horizontal rule unchanged" {
	printf 'a\n\n---\n\nb\n' >"$BATS_TEST_TMPDIR/in.md"
	run format_md 80 "$BATS_TEST_TMPDIR/in.md"
	[ "$status" -eq 0 ]
	[ "$output" = $'a\n\n---\n\nb' ]
}

@test "format: keeps blank lines" {
	printf 'a\n\nb\n' >"$BATS_TEST_TMPDIR/in.md"
	run format_md 80 "$BATS_TEST_TMPDIR/in.md"
	[ "$status" -eq 0 ]
	[ "$output" = $'a\n\nb' ]
}

@test "format: does not wrap fenced code" {
	cat >"$BATS_TEST_TMPDIR/in.md" <<'EOF'
```
this is a very long code line that must not wrap at all
```
EOF
	run format_md 20 "$BATS_TEST_TMPDIR/in.md"
	[ "$status" -eq 0 ]
	[[ "$output" == *"this is a very long code line that must not wrap at all"* ]]
}

@test "format: keeps a table that fits the viewport" {
	cat >"$BATS_TEST_TMPDIR/in.md" <<'EOF'
| Flag | Description |
| --- | --- |
| `-a` | All |
EOF
	run format_md 80 "$BATS_TEST_TMPDIR/in.md"
	[ "$status" -eq 0 ]
	[ "$output" = $'| Flag | Description |\n| --- | --- |\n| `-a` | All |' ]
}

@test "format: turns a wide two-column table into a list" {
	cat >"$BATS_TEST_TMPDIR/in.md" <<'EOF'
| Flag | Description |
| --- | --- |
| `-a` | Install every profile in the enabled set |
EOF
	run format_md 30 "$BATS_TEST_TMPDIR/in.md"
	[ "$status" -eq 0 ]
	[ "$output" = $'- `-a`: Install every profile\n  in the enabled set' ]
}

@test "format: turns a wide three-column table into labeled bullets" {
	cat >"$BATS_TEST_TMPDIR/in.md" <<'EOF'
| Key | Default | Meaning |
| --- | --- | --- |
| `PNIX_EDITOR` | unset | Preferred editor command |
EOF
	run format_md 30 "$BATS_TEST_TMPDIR/in.md"
	[ "$status" -eq 0 ]
	[ "$output" = $'- `PNIX_EDITOR`\n  - Default: unset\n  - Meaning: Preferred editor\n    command' ]
}

@test "format: does not split an escaped pipe in a cell" {
	cat >"$BATS_TEST_TMPDIR/in.md" <<'EOF'
| Flag | Description |
| --- | --- |
| `--kind <a\|b>` | Choose a or b |
EOF
	run format_md 20 "$BATS_TEST_TMPDIR/in.md"
	[ "$status" -eq 0 ]
	[[ "$output" == *'`--kind <a\|b>`'* ]]
	[[ "$output" != *'---'* ]]
}

@test "format: keeps a table separator row out of the list output" {
	cat >"$BATS_TEST_TMPDIR/in.md" <<'EOF'
| Flag | Description |
| --- | --- |
| `-a` | Install every profile in the enabled set |
EOF
	run format_md 30 "$BATS_TEST_TMPDIR/in.md"
	[ "$status" -eq 0 ]
	[[ "$output" != *'---'* ]]
}

@test "show_help: inserts a rule between frontend and backend" {
	write_help pnix-test en '# PNIX HELP'
	write_help xbpsix-test en '# BACKEND HELP'
	export PNIX_UI_MARKDOWN_WIDTH=40
	run show_help pnix-test "$HELP_DIR" xbpsix-test
	[ "$status" -eq 0 ]
	grep -q '^─\{40\}$' "$GUM_STDIN"
	grep -q 'PNIX HELP' "$GUM_STDIN"
	grep -q 'BACKEND HELP' "$GUM_STDIN"
}

@test "show_help: uses the bundled markdown theme when unset" {
	write_help pnix-test en '# PNIX HELP'
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[ "$(tail -n 1 "$GUM_THEME_LOG")" = "$PNIX_ROOT/utils/gum-markdown.json" ]
}

@test "show_help: keeps a user GUM_FORMAT_THEME" {
	write_help pnix-test en '# PNIX HELP'
	export GUM_FORMAT_THEME=dark
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[ "$(tail -n 1 "$GUM_THEME_LOG")" = "dark" ]
}

@test "show_help: PNIX_UI_MARKDOWN_WIDTH controls wrapping" {
	write_help pnix-test en 'one two three four five six seven eight nine ten'
	export PNIX_UI_MARKDOWN_WIDTH=20
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	run awk 'length($0) > 20 { exit 1 }' "$GUM_STDIN"
	[ "$status" -eq 0 ]
}

@test "show_help: no TTY skips formatting" {
	write_help pnix-test en '# PNIX HELP'
	export PNIX_ASSUME_TTY=0
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[[ "$output" == *"# PNIX HELP"* ]]
	[ ! -s "$GUM_STDIN" ]
}

@test "show_help: format failure falls back to raw markdown" {
	write_help pnix-test en '# PNIX HELP'
	export GUM_FORMAT_MODE=fail
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[[ "$output" == *"# PNIX HELP"* ]]
	[[ "$output" != *"FORMATTED"* ]]
}

@test "show_help: pager mode still formats first" {
	write_help pnix-test en '# PNIX HELP'
	export PNIX_UI_MARKDOWN=pager
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[[ "$output" == *"PAGED"* ]]
	grep -q '^format' "$GUM_LOG"
	grep -q '^pager' "$GUM_LOG"
}

@test "ansi-wrap: leaves a short coloured line unchanged" {
	local line=$'\033[38;5;215mshort\033[0m'
	run wrap_ansi 40 <<<"$line"
	[ "$status" -eq 0 ]
	[ "$output" = "$line" ]
}

@test "ansi-wrap: wraps a long coloured line and keeps the colour" {
	local line=$'\033[38;5;215mone two three four five six seven eight nine ten\033[0m'
	run wrap_ansi 20 <<<"$line"
	[ "$status" -eq 0 ]
	[[ "$output" == *$'\033[38;5;215m'* ]]
	[[ "$output" == *$'\033[0m'* ]]
	local visible
	visible="$(printf '%s\n' "$output" | sed -r 's/\x1B\[[0-9;]*[A-Za-z]//g')"
	run awk 'length($0) > 20 { exit 1 }' <<<"$visible"
	[ "$status" -eq 0 ]
}

@test "ansi-wrap: leaves a background-coloured code line alone" {
	local line=$'\033[38;5;230;48;5;236mthis is a very long code line that must not wrap at all\033[0m'
	run wrap_ansi 20 <<<"$line"
	[ "$status" -eq 0 ]
	[ "$output" = "$line" ]
}

@test "show_help: forces colour unless NO_COLOR is set" {
	write_help pnix-test en '# PNIX HELP'
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[ "$(tail -n 1 "$GUM_COLOR_LOG")" = "1" ]

	: >"$GUM_COLOR_LOG"
	export NO_COLOR=1
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[ -z "$(tail -n 1 "$GUM_COLOR_LOG")" ]
}

@test "show_help: wraps the rendered output after gum" {
	write_help pnix-test en '# PNIX HELP'
	export GUM_FORMAT_MODE=ansi
	export PNIX_UI_MARKDOWN_WIDTH=20
	run show_help pnix-test "$HELP_DIR"
	[ "$status" -eq 0 ]
	[[ "$output" == *$'\033[38;5;215m'* ]]
	local visible
	visible="$(printf '%s\n' "$output" | sed -r 's/\x1B\[[0-9;]*[A-Za-z]//g')"
	run awk 'length($0) > 20 { exit 1 }' <<<"$visible"
	[ "$status" -eq 0 ]
}
