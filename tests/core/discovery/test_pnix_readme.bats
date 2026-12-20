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

@test "pnix: PNIX_LANG=en renders README.md with streamlined guide and roadmap links" {
	run "$PNIX_ROOT/bin/pnix.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"## Get started in 2 steps"* ]]
	[[ "$output" == *"pnix-flow"* ]]
	[[ "$output" == *"pnix-list"* ]]
	[[ "$output" == *"ROADMAP.md"* ]]
	[[ "$output" == *'`pnix`'* ]]
}

@test "pnix: PNIX_LANG=vi renders README.vi.md with Vietnamese streamlined guide" {
	PNIX_LANG=vi run "$PNIX_ROOT/bin/pnix.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"## Bắt đầu trong 2 bước"* ]]
	[[ "$output" == *"pnix-flow"* ]]
	[[ "$output" == *"pnix-list"* ]]
	[[ "$output" == *"ROADMAP.vi.md"* ]]
}

@test "pnix: reads PNIX_LANG=vi from .pnix.local.config when env is unset" {
	printf 'PNIX_LANG=vi\n' >"$PNIX_ROOT/.pnix.local.config"
	run env -u PNIX_LANG "$PNIX_ROOT/bin/pnix.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"## Bắt đầu trong 2 bước"* ]]
}

@test "pnix: falls back to README.md when README.<lang>.md does not exist" {
	PNIX_LANG=fr run "$PNIX_ROOT/bin/pnix.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"## Get started in 2 steps"* ]]
}

@test "pnix: --lang overrides language (normalizing locale) and requires a value" {
	run "$PNIX_ROOT/bin/pnix.sh" --lang vi
	[ "$status" -eq 0 ]
	[[ "$output" == *"## Bắt đầu trong 2 bước"* ]]

	PNIX_LANG=vi run "$PNIX_ROOT/bin/pnix.sh" --lang en_US.UTF-8
	[ "$status" -eq 0 ]
	[[ "$output" == *"## Get started in 2 steps"* ]]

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

@test "pnix: TTY launcher menu lists 9 items in order with EN/VI descriptions and execs choice" {
	local stub="$BATS_TEST_TMPDIR/stub"
	local fzf_in="$BATS_TEST_TMPDIR/fzf_input.tsv"
	local exec_marker="$BATS_TEST_TMPDIR/exec_marker"
	mkdir -p "$stub"
	cat >"$stub/fzf" <<EOF
#!/usr/bin/env bash
cat >"$fzf_in"
printf '%s\n' "pnix-list	stub"
EOF
	chmod +x "$stub/fzf"

	cat >"$PNIX_ROOT/bin/pnix-list.sh" <<EOF
#!/usr/bin/env bash
printf 'EXEC_LIST_OK\n' >"$exec_marker"
EOF
	chmod +x "$PNIX_ROOT/bin/pnix-list.sh"

	PNIX_FZF_BIN="$stub/fzf" PNIX_UI=fzf PNIX_ASSUME_TTY=1 PNIX_UI_MARKDOWN=plain PNIX_HEADER=off \
		PNIX_LANG=en run env -u PNIX_NO_PROMPT "$PNIX_ROOT/bin/pnix.sh"
	[ "$status" -eq 0 ]
	[ "$(cat "$exec_marker")" = "EXEC_LIST_OK" ]

	run cut -f1 "$fzf_in"
	[ "$status" -eq 0 ]
	[ "$output" = $'pnix-list\npnix-flow\npnix-install\npnix-profile-sync\npnix-recover\npnix-edit\npnix-remove\npnix-contribute\nExit' ]
	grep -q '^pnix-list	.*(recommended)' "$fzf_in"
	grep -q '^pnix-flow	.*(recommended)' "$fzf_in"

	rm -f "$fzf_in" "$exec_marker"
	PNIX_FZF_BIN="$stub/fzf" PNIX_UI=fzf PNIX_ASSUME_TTY=1 PNIX_UI_MARKDOWN=plain PNIX_HEADER=off \
		PNIX_LANG=vi run env -u PNIX_NO_PROMPT "$PNIX_ROOT/bin/pnix.sh"
	[ "$status" -eq 0 ]
	grep -q '^pnix-list	.*(khuyên dùng)' "$fzf_in"
	grep -q '^pnix-flow	.*(khuyên dùng)' "$fzf_in"
	grep -q '^Thoát	' "$fzf_in"
}

@test "pnix: TTY launcher menu exits 0 on Exit selection or cancel" {
	local stub="$BATS_TEST_TMPDIR/stub"
	mkdir -p "$stub"
	cat >"$stub/fzf" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
printf 'Exit\tstub\n'
EOF
	chmod +x "$stub/fzf"

	PNIX_FZF_BIN="$stub/fzf" PNIX_UI=fzf PNIX_ASSUME_TTY=1 PNIX_UI_MARKDOWN=plain PNIX_HEADER=off \
		PNIX_LANG=en run env -u PNIX_NO_PROMPT "$PNIX_ROOT/bin/pnix.sh"
	[ "$status" -eq 0 ]

	cat >"$stub/fzf" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
exit 130
EOF
	chmod +x "$stub/fzf"

	PNIX_FZF_BIN="$stub/fzf" PNIX_UI=fzf PNIX_ASSUME_TTY=1 PNIX_UI_MARKDOWN=plain PNIX_HEADER=off \
		PNIX_LANG=en run env -u PNIX_NO_PROMPT "$PNIX_ROOT/bin/pnix.sh"
	[ "$status" -eq 0 ]
}

@test "pnix: non-TTY, PNIX_NO_PROMPT=1, and --plain skip launcher menu" {
	local stub="$BATS_TEST_TMPDIR/stub"
	local fzf_log="$BATS_TEST_TMPDIR/fzf.log"
	mkdir -p "$stub"
	cat >"$stub/fzf" <<EOF
#!/usr/bin/env bash
touch "$fzf_log"
cat >/dev/null
EOF
	chmod +x "$stub/fzf"

	PNIX_FZF_BIN="$stub/fzf" PNIX_UI=fzf PNIX_NO_PROMPT=1 PNIX_ASSUME_TTY=1 PNIX_UI_MARKDOWN=plain PNIX_HEADER=off \
		run "$PNIX_ROOT/bin/pnix.sh"
	[ "$status" -eq 0 ]
	[ ! -e "$fzf_log" ]

	PNIX_FZF_BIN="$stub/fzf" PNIX_UI=fzf PNIX_ASSUME_TTY=1 PNIX_HEADER=off \
		run env -u PNIX_NO_PROMPT "$PNIX_ROOT/bin/pnix.sh" --plain
	[ "$status" -eq 0 ]
	[ ! -e "$fzf_log" ]
}
