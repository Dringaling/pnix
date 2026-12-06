#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Module 121 tests: pnix README viewer (language resolution, fallback, --lang,
# --plain, gum markdown rendering, -h/--help) and README priority sections.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export PNIX_NO_SELF_UPDATE_CHECK=1
	export PNIX_LANG=en
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "pnix: PNIX_LANG=en renders README.md with prioritized command tiers" {
	run "$PNIX_ROOT/bin/pnix.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"### Main commands (start here)"* ]]
	[[ "$output" == *"### Supporting & standalone commands"* ]]
	[[ "$output" == *"### Update, sync & contribute"* ]]
	[[ "$output" == *'`pnix`'* ]]
}

@test "pnix: PNIX_LANG=vi renders README.vi.md with Vietnamese prioritized tiers" {
	PNIX_LANG=vi run "$PNIX_ROOT/bin/pnix.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"### Các lệnh chính (ưu tiên dùng trước)"* ]]
	[[ "$output" == *"### Các lệnh hỗ trợ & thao tác lẻ"* ]]
	[[ "$output" == *"### Cập nhật, đồng bộ & đóng góp"* ]]
}

@test "pnix: reads PNIX_LANG=vi from .pnix.local.config when env is unset" {
	printf 'PNIX_LANG=vi\n' >"$PNIX_ROOT/.pnix.local.config"
	run env -u PNIX_LANG "$PNIX_ROOT/bin/pnix.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"### Các lệnh chính (ưu tiên dùng trước)"* ]]
}

@test "pnix: falls back to README.md when README.<lang>.md does not exist" {
	PNIX_LANG=fr run "$PNIX_ROOT/bin/pnix.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"### Main commands (start here)"* ]]
}

@test "pnix: --lang overrides language (normalizing locale) and requires a value" {
	run "$PNIX_ROOT/bin/pnix.sh" --lang vi
	[ "$status" -eq 0 ]
	[[ "$output" == *"### Các lệnh chính (ưu tiên dùng trước)"* ]]

	PNIX_LANG=vi run "$PNIX_ROOT/bin/pnix.sh" --lang en_US.UTF-8
	[ "$status" -eq 0 ]
	[[ "$output" == *"### Main commands (start here)"* ]]

	run "$PNIX_ROOT/bin/pnix.sh" --lang
	[ "$status" -ne 0 ]
}

@test "pnix: --plain prints raw Markdown without gum or brand header" {
	local stub="$BATS_TEST_TMPDIR/stub"
	local gum_log="$BATS_TEST_TMPDIR/gum.log"
	mkdir -p "$stub"
	cat >"$stub/gum" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$gum_log"
exit 0
EOF
	chmod +x "$stub/gum"

	PNIX_GUM_BIN="$stub/gum" PNIX_UI=gum PNIX_ASSUME_TTY=1 PNIX_HEADER=always \
		run env -u PNIX_NO_PROMPT "$PNIX_ROOT/bin/pnix.sh" --plain
	[ "$status" -eq 0 ]
	[ ! -e "$gum_log" ]
	[[ "$output" == *"# pnix — A Poor Man's Nix"* ]]
}

@test "pnix: uses pnix_ui_markdown (gum format) on TTY when gum is available" {
	local stub="$BATS_TEST_TMPDIR/stub"
	local gum_log="$BATS_TEST_TMPDIR/gum.log"
	mkdir -p "$stub"
	cat >"$stub/gum" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$gum_log"
cmd="\${1:-}"
shift || true
case "\$cmd" in
  format)
    printf 'FORMATTED_README\n'
    cat >/dev/null
    ;;
  pager)
    cat
    ;;
  style)
    printf 'HEADER\n'
    ;;
  *)
    exit 0
    ;;
esac
EOF
	chmod +x "$stub/gum"

	PNIX_GUM_BIN="$stub/gum" PNIX_UI=gum PNIX_ASSUME_TTY=1 PNIX_HEADER=off \
		run env -u PNIX_NO_PROMPT "$PNIX_ROOT/bin/pnix.sh"
	[ "$status" -eq 0 ]
	grep -q '^format' "$gum_log"
	[[ "$output" == *"FORMATTED_README"* ]]
}

@test "pnix: -h displays English and Vietnamese help with required sections" {
	PNIX_LANG=en run "$PNIX_ROOT/bin/pnix.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"# pnix"* ]]
	[[ "$output" == *"- **Scope:**"* ]]
	[[ "$output" == *"## Usage"* ]]
	[[ "$output" == *"## Options"* ]]
	[[ "$output" == *"## Examples"* ]]

	PNIX_LANG=vi run "$PNIX_ROOT/bin/pnix.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"Phạm vi:"* ]]
	[[ "$output" == *"## Cách dùng"* ]]
	[[ "$output" == *"## Tùy chọn"* ]]
	[[ "$output" == *"## Ví dụ"* ]]
}

@test "pnix: missing README.md reports msg.readme_missing and exits 1" {
	rm -f "$PNIX_ROOT"/README*.md
	run "$PNIX_ROOT/bin/pnix.sh"
	[ "$status" -eq 1 ]
	[[ "$output" == *"README.md not found"* ]]
}

@test "pnix: unknown flag exits 1 with msg.unknown_option" {
	run "$PNIX_ROOT/bin/pnix.sh" --does-not-exist
	[ "$status" -eq 1 ]
	[[ "$output" == *"Unknown option"* ]]
}
