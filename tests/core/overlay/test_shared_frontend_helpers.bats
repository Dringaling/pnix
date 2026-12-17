#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Unit and integration tests for Module 117 shared frontend helpers:
# utils/cli.sh, utils/profile-picker.sh, utils/search.sh session helpers,
# and pnix-edit hooks localization via utils/profile.sh.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export PNIX_PROFILES_ROOT="$BATS_TEST_TMPDIR/profiles-repo"
	export PNIX_LOCAL_PROFILES_ROOT="$PNIX_PROFILES_ROOT/local"
	mkdir -p \
		"$PNIX_PROFILES_ROOT/cached_profiles/void" \
		"$PNIX_PROFILES_ROOT/templates/void" \
		"$PNIX_PROFILES_ROOT/templates/lang/vi" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/unused/void"

	STUB="$BATS_TEST_TMPDIR/stub"
	mkdir -p "$STUB"
	export FZF_LOG="$BATS_TEST_TMPDIR/fzf.log"
	export FZF_INPUT="$BATS_TEST_TMPDIR/fzf.input"
	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >"${FZF_LOG:?}"
if [ -n "${FZF_PREVIEW_LOG:-}" ]; then
  prev_next=0
  for arg in "$@"; do
    if [ "$prev_next" -eq 1 ]; then
      printf '%s\n' "$arg" >"$FZF_PREVIEW_LOG"
      break
    fi
    [ "$arg" = "--preview" ] && prev_next=1
  done
fi
if [ -n "${FZF_ROWS_COPY:-}" ] && [ -n "${PNIX_LIST_ROWS_FILE:-}" ] && [ -f "$PNIX_LIST_ROWS_FILE" ]; then
  cp "$PNIX_LIST_ROWS_FILE" "$FZF_ROWS_COPY"
fi
cat >"${FZF_INPUT:?}"
if [ "${MOCK_FZF_CANCEL:-0}" = "1" ]; then
  exit 130
fi
if [ -n "${MOCK_FZF_PICK:-}" ]; then
  printf '%b' "$MOCK_FZF_PICK"
  exit 0
fi
skip=0
for arg in "$@"; do
  [ "$arg" = "--header-lines" ] && skip=1
done
sed -n "$((1 + skip))p" "${FZF_INPUT:?}"
EOF
	chmod +x "$STUB/fzf"
	export PNIX_FZF_BIN="$STUB/fzf"
	export PNIX_UI=auto
	export PNIX_UI_PICKER=fzf
	export PNIX_ASSUME_TTY=1
	unset PNIX_NO_PROMPT
	unset MOCK_FZF_CANCEL
	unset MOCK_FZF_PICK
}

teardown() {
	pnix_test_assert_clean_repo
}

make_profile_unit() {
	local dir="$1" name="$2" desc="${3:-Test profile}"
	mkdir -p "$dir"
	cat >"$dir/${name}.conf" <<EOF
NAME="$name"
VERSION="1.0_1"
DESC="$desc"
DEPS="git"
TAGS="pnix"
EOF
}

@test "picker: --source available --single selects one profile and excludes template/unused" {
	make_profile_unit "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/alpha" alpha "Local alpha"
	make_profile_unit "$PNIX_PROFILES_ROOT/cached_profiles/void/beta" beta "Upstream beta"
	make_profile_unit "$PNIX_LOCAL_PROFILES_ROOT/unused/void/old" old "Archived old"
	printf 'NAME="tmpl"\nVERSION="1"\nDESC="Template"\nDEPS=""\n' \
		>"$PNIX_PROFILES_ROOT/templates/void/pnix-profile.conf.template"

	run bash -c '
    . "$PNIX_ROOT/utils/detect.sh"
    . "$PNIX_ROOT/utils/common.sh"
    . "$PNIX_ROOT/utils/profile-picker.sh"
    pnix_detect_env
    pnix_pick_profiles --source available --single --prompt "Pick one"
  '
	[ "$status" -eq 0 ]
	[ "$output" = "alpha" ]
	! grep -q -- '--multi' "$FZF_LOG"
	! grep -q 'old' "$FZF_INPUT"
	! grep -q 'tmpl' "$FZF_INPUT"
}

@test "picker: --source enabled --multi filters enabled profiles only" {
	make_profile_unit "$PNIX_PROFILES_ROOT/cached_profiles/void/up-a" up-a "Upstream A"
	make_profile_unit "$PNIX_PROFILES_ROOT/cached_profiles/void/up-b" up-b "Upstream B"
	ln -s "$PNIX_PROFILES_ROOT/cached_profiles/void/up-a" "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/up-a"

	export MOCK_FZF_PICK='profile:up-a\tup-a\n'
	run bash -c '
    . "$PNIX_ROOT/utils/detect.sh"
    . "$PNIX_ROOT/utils/common.sh"
    . "$PNIX_ROOT/utils/profile-picker.sh"
    pnix_detect_env
    pnix_pick_profiles --source available --state enabled --multi
  '
	[ "$status" -eq 0 ]
	[ "$output" = "up-a" ]
	grep -q -- '--multi' "$FZF_LOG"
	grep -q '^profile:up-a	' "$FZF_INPUT"
	! grep -q 'up-b' "$FZF_INPUT"
}

@test "picker: Esc cancel returns 2 and empty candidate set returns 1" {
	make_profile_unit "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/alpha" alpha "Local alpha"

	MOCK_FZF_CANCEL=1 run bash -c '
    . "$PNIX_ROOT/utils/detect.sh"
    . "$PNIX_ROOT/utils/common.sh"
    . "$PNIX_ROOT/utils/profile-picker.sh"
    pnix_detect_env
    pnix_pick_profiles --source local --multi
  '
	[ "$status" -eq 2 ]

	rm -rf "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/alpha"
	run bash -c '
    . "$PNIX_ROOT/utils/detect.sh"
    . "$PNIX_ROOT/utils/common.sh"
    . "$PNIX_ROOT/utils/profile-picker.sh"
    pnix_detect_env
    pnix_pick_profiles --source local --multi
  '
	[ "$status" -eq 1 ]
}

@test "picker: --candidates-file attaches pnix-core preview for recover flow" {
	local cands="$BATS_TEST_TMPDIR/cands.txt"
	printf 'broken-a\nbroken-b\n' >"$cands"
	export MOCK_FZF_PICK='profile:broken-a\tbroken-a\nprofile:broken-b\tbroken-b\n'

	run bash -c '
    . "$PNIX_ROOT/utils/detect.sh"
    . "$PNIX_ROOT/utils/common.sh"
    . "$PNIX_ROOT/utils/profile-picker.sh"
    pnix_detect_env
    pnix_pick_profiles --candidates-file "$1" --multi --prompt "Recover"
  ' _ "$cands"
	[ "$status" -eq 0 ]
	[ "$output" = $'broken-a\nbroken-b' ]
	grep -q -- '--id {1}' "$FZF_LOG"
}

@test "cli: pnix_is_interactive honors PNIX_NO_PROMPT and PNIX_ASSUME_TTY" {
	run bash -c '
    . "$PNIX_ROOT/utils/common.sh"
    PNIX_NO_PROMPT=1 PNIX_ASSUME_TTY=1 pnix_is_interactive && echo yes || echo no
    PNIX_NO_PROMPT=0 PNIX_ASSUME_TTY=1 pnix_is_interactive && echo yes || echo no
    PNIX_NO_PROMPT=0 PNIX_ASSUME_TTY=0 pnix_is_interactive < /dev/null && echo yes || echo no
  '
	[ "$status" -eq 0 ]
	[ "$output" = $'no\nyes\nno' ]
}

@test "cli: pnix_cli_resolve_yes_no lets --assume-no win for both 1/0 and true/false" {
	run bash -c '
    . "$PNIX_ROOT/utils/common.sh"
    Y1=1; N1=1
    pnix_cli_resolve_yes_no Y1 N1
    printf "int=%s:%s\n" "$Y1" "$N1"
    Y2=true; N2=true
    pnix_cli_resolve_yes_no Y2 N2
    printf "bool=%s:%s\n" "$Y2" "$N2"
  '
	[ "$status" -eq 0 ]
	[[ "$output" == *"--assume-no wins"* ]]
	[[ "$output" == *"int=0:1"* ]]
	[[ "$output" == *"bool=false:true"* ]]
}

@test "cli: pnix_cli_collect_packages merges positional, csv without trailing newline, and file" {
	local pkg_file="$BATS_TEST_TMPDIR/pkgs.txt"
	printf '  # comment line\n  ripgrep  \nfd # inline comment\n\n  jq\t\n' >"$pkg_file"

	run bash -c '
    . "$PNIX_ROOT/utils/common.sh"
    OUT=()
    pnix_cli_collect_packages OUT "git, curl,wget" "$1" vim tmux
    printf "%s\n" "${OUT[@]}"
  ' _ "$pkg_file"
	[ "$status" -eq 0 ]
	[ "$output" = $'vim\ntmux\ngit\ncurl\nwget\nripgrep\nfd\njq' ]

	run bash -c '
    . "$PNIX_ROOT/utils/common.sh"
    OUT=()
    pnix_cli_collect_packages OUT "" "/nonexistent/pkgs.txt"
  '
	[ "$status" -ne 0 ]
}

@test "edit: creating hooks file uses pnix_profile_hooks_template and injects Vietnamese comments" {
	make_profile_unit "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/demo" demo "Demo"
	cat >"$PNIX_PROFILES_ROOT/templates/void/pnix-profile-hooks.sh.template" <<'EOF'
# Hooks for __NAME__
# [settings]
# [hooks]
# post_install() {
#   :
# }
EOF
	printf 'hooks.post_install|Chay sau khi cai dat xong\n' \
		>"$PNIX_PROFILES_ROOT/templates/lang/vi/common.log"

	local editor="$BATS_TEST_TMPDIR/editor"
	printf '#!/usr/bin/env bash\nexit 0\n' >"$editor"
	chmod +x "$editor"

	PNIX_LANG=vi PNIX_NO_PROMPT=1 PNIX_EDITOR="$editor" \
		run "$PNIX_ROOT/bin/pnix-edit.sh" -n demo-hooks
	[ "$status" -eq 0 ]
	local hooks="$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/demo/demo-hooks.sh"
	[ -f "$hooks" ]
	grep -q 'Hooks for demo' "$hooks"
	grep -q 'Chay sau khi cai dat xong' "$hooks"
}

@test "search: pnix_search_session_init creates 3 temp files and cleanup removes them" {
	run bash -c '
    . "$PNIX_ROOT/utils/detect.sh"
    . "$PNIX_ROOT/utils/common.sh"
    . "$PNIX_ROOT/utils/search.sh"
    pnix_detect_env
    unset PNIX_SEARCH_DEPS_CACHE
    pnix_search_session_init unit
    [ -f "$PNIX_SEARCH_CACHE" ]
    [ -f "$PNIX_SEARCH_ROWS_FILE" ]
    [ -f "$PNIX_SEARCH_DEPS_CACHE" ]
    c="$PNIX_SEARCH_CACHE"
    r="$PNIX_SEARCH_ROWS_FILE"
    d="$PNIX_SEARCH_DEPS_CACHE"
    pnix_search_session_cleanup
    [ ! -e "$c" ]
    [ ! -e "$r" ]
    [ ! -e "$d" ]
  '
	[ "$status" -eq 0 ]
}

@test "picker: --source available uses pnix-core preview and renders selected conf" {
	make_profile_unit "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/alpha" alpha "Local alpha desc"
	export FZF_PREVIEW_LOG="$BATS_TEST_TMPDIR/fzf.preview"
	local inst="$BATS_TEST_TMPDIR/inst.tsv"
	printf 'name\tstate\ttoken\towner_uid\n' >"$inst"

	run bash -c '
    . "$PNIX_ROOT/utils/detect.sh"
    . "$PNIX_ROOT/utils/common.sh"
    . "$PNIX_ROOT/utils/profile-picker.sh"
    pnix_detect_env
    pnix_pick_profiles --source available --installed-file "$1" --single
  ' _ "$inst"
	[ "$status" -eq 0 ]
	[ "$output" = "alpha" ]
	[ -s "$FZF_PREVIEW_LOG" ]

	local preview_cmd payload cmd
	preview_cmd="$(cat "$FZF_PREVIEW_LOG")"
	payload="$(sed -n '2p' "$FZF_INPUT" | cut -f1)"
	cmd="${preview_cmd//\{1\}/\"$payload\"}"

	run bash -c "$cmd"
	[ "$status" -eq 0 ]
	[[ "$output" == *'DESC="Local alpha desc"'* ]]
	[[ "$output" == *'DEPS="git"'* ]]
	[[ "$output" == *'NAME="alpha"'* ]]
}

@test "picker: --preview quotes PNIX_ROOT containing spaces" {
	make_profile_unit "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/alpha" alpha "Spaced root desc"
	local spaced_root="$BATS_TEST_TMPDIR/pnix with spaces"
	ln -s "$PNIX_ROOT" "$spaced_root"
	export FZF_PREVIEW_LOG="$BATS_TEST_TMPDIR/fzf.preview"
	local inst="$BATS_TEST_TMPDIR/inst.tsv"
	printf 'name\tstate\ttoken\towner_uid\n' >"$inst"

	PNIX_ROOT="$spaced_root" run bash -c '
    . "$PNIX_ROOT/utils/detect.sh"
    . "$PNIX_ROOT/utils/common.sh"
    . "$PNIX_ROOT/utils/profile-picker.sh"
    pnix_detect_env
    pnix_pick_profiles --source available --installed-file "$1" --single
  ' _ "$inst"
	[ "$status" -eq 0 ]
	[ "$output" = "alpha" ]

	local preview_cmd payload cmd
	preview_cmd="$(cat "$FZF_PREVIEW_LOG")"
	payload="$(sed -n '2p' "$FZF_INPUT" | cut -f1)"
	cmd="${preview_cmd//\{1\}/\"$payload\"}"

	PNIX_ROOT="$spaced_root" run bash -c "$cmd"
	[ "$status" -eq 0 ]
	[[ "$output" == *'DESC="Spaced root desc"'* ]]
	[[ "$output" == *'DEPS="git"'* ]]
}
