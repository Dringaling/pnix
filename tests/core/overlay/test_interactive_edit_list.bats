#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Module 118 tests: interactive flows for pnix-edit, pnix-list (--action edit /
# Edit menu item), and pnix-recommend (no-arg profile picker).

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
		"$PNIX_PROFILES_ROOT/catalog/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/unused/void"

	STUB="$BATS_TEST_TMPDIR/stub"
	mkdir -p "$STUB"
	export FZF_LOG="$BATS_TEST_TMPDIR/fzf.log"
	export FZF_INPUT="$BATS_TEST_TMPDIR/fzf.input"
	export MENU_ITEMS="$BATS_TEST_TMPDIR/menu-items"
	export GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	export EDITOR_LOG="$BATS_TEST_TMPDIR/editor.log"
	export INSTALL_LOG="$BATS_TEST_TMPDIR/install.log"
	export EDIT_LOG="$BATS_TEST_TMPDIR/edit-bin.log"
	export GC_LOG="$BATS_TEST_TMPDIR/gc.log"

	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
is_menu=0
for arg in "$@"; do
  [ "$arg" = "--nth=1" ] && is_menu=1
done
if [ "$is_menu" -eq 1 ]; then
  mapfile -t lines
  : >"${MENU_ITEMS:?}"
  for line in "${lines[@]}"; do
    printf '%s\n' "${line%%$'\t'*}" >>"${MENU_ITEMS:?}"
  done
  if [ -n "${MOCK_MENU_PICK:-}" ]; then
    for line in "${lines[@]}"; do
      if [ "${line%%$'\t'*}" = "$MOCK_MENU_PICK" ]; then
        printf '%s\n' "$line"
        exit 0
      fi
    done
    printf '%s\n' "$MOCK_MENU_PICK"
    exit 0
  fi
  head -n 1 "${MENU_ITEMS:?}"
  exit 0
fi
printf '%s\n' "$*" >"${FZF_LOG:?}"
cat >"${FZF_INPUT:?}"
if [ "${MOCK_FZF_CANCEL:-0}" = "1" ]; then
  exit 130
fi
if [ -n "${MOCK_FZF_MATCH:-}" ]; then
  IFS=',' read -ra pats <<< "$MOCK_FZF_MATCH"
  for p in "${pats[@]}"; do
    grep -F "$p" "${FZF_INPUT:?}" | head -n 1 || true
  done
  exit 0
fi
head -n 1 "${FZF_INPUT:?}"
EOF

	cat >"$STUB/gum" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${GUM_LOG:?}"
cmd="${1:-}"
shift || true
case "$cmd" in
  confirm)
    exit "${MOCK_GUM_CONFIRM:-1}"
    ;;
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
  *)
    exit 0
    ;;
esac
EOF

	cat >"$STUB/editor" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${EDITOR_LOG:?}"
if [ "${MOCK_EDITOR_BREAK:-0}" = "1" ]; then
  printf 'broken() {\n' >"$1"
fi
exit 0
EOF

	cat >"$STUB/pnix-install" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${INSTALL_LOG:?}"
exit 0
EOF

	cat >"$STUB/pnix-edit" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${EDIT_LOG:?}"
exit 0
EOF

	cat >"$STUB/pnix-gc" <<'EOF'
#!/usr/bin/env bash
printf 'gc\n' >>"${GC_LOG:?}"
exit 0
EOF

	chmod +x "$STUB/fzf" "$STUB/gum" "$STUB/editor" "$STUB/pnix-install" "$STUB/pnix-edit" "$STUB/pnix-gc"
	export PNIX_FZF_BIN="$STUB/fzf"
	export PNIX_GUM_BIN="$STUB/gum"
	export PNIX_EDITOR="$STUB/editor"
	export PNIX_INSTALL_BIN="$STUB/pnix-install"
	export PNIX_GC_BIN="$STUB/pnix-gc"
	export PNIX_UI=auto
	export PNIX_UI_PICKER=fzf
	export PNIX_EDIT_HELP=0
	export PNIX_EDIT_HOOKS=0
	export PNIX_ASSUME_TTY=1
	unset PNIX_NO_PROMPT
	unset MOCK_FZF_CANCEL MOCK_FZF_MATCH MOCK_MENU_PICK MOCK_GUM_CONFIRM MOCK_EDITOR_BREAK
}

teardown() {
	pnix_test_assert_clean_repo
}

make_profile() {
	local dir="$1" name="$2" desc="${3:-Test profile}" tags="${4:-pnix}"
	mkdir -p "$dir"
	cat >"$dir/${name}.conf" <<EOF
NAME="$name"
VERSION="1.0_1"
DESC="$desc"
DEPS="git"
TAGS="$tags"
EOF
}

@test "edit-interactive: bare pnix-edit on TTY picks one profile and opens editor" {
	make_profile "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/alpha" alpha "Local alpha"
	make_profile "$PNIX_PROFILES_ROOT/cached_profiles/void/beta" beta "Upstream beta"

	MOCK_FZF_MATCH="alpha" MOCK_GUM_CONFIRM=1 run "$PNIX_ROOT/bin/pnix-edit.sh"
	[ "$status" -eq 0 ]
	[ -s "$EDITOR_LOG" ]
	grep -q 'alpha/alpha.conf' "$EDITOR_LOG"
	! grep -q -- '--multi' "$FZF_LOG"
	[ ! -e "$INSTALL_LOG" ]
}

@test "edit-interactive: cancelling bare pnix-edit picker with Esc exits 0 cleanly" {
	make_profile "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/alpha" alpha "Local alpha"

	MOCK_FZF_CANCEL=1 run "$PNIX_ROOT/bin/pnix-edit.sh"
	[ "$status" -eq 0 ]
	[ ! -e "$EDITOR_LOG" ]
}

@test "edit-interactive: bare pnix-edit with PNIX_NO_PROMPT=1 prints help and exits 1" {
	make_profile "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/alpha" alpha "Local alpha"

	PNIX_NO_PROMPT=1 run "$PNIX_ROOT/bin/pnix-edit.sh"
	[ "$status" -eq 1 ]
	[ ! -e "$EDITOR_LOG" ]
	[ ! -e "$FZF_LOG" ]
}

@test "edit-interactive: after valid edit on TTY, confirming yes runs pnix-install -y and declining skips" {
	make_profile "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/alpha" alpha "Local alpha"

	MOCK_GUM_CONFIRM=0 run "$PNIX_ROOT/bin/pnix-edit.sh" alpha
	[ "$status" -eq 0 ]
	grep -qx -- '-y alpha' "$INSTALL_LOG"

	rm -f "$INSTALL_LOG"
	MOCK_GUM_CONFIRM=1 run "$PNIX_ROOT/bin/pnix-edit.sh" alpha
	[ "$status" -eq 0 ]
	[ ! -e "$INSTALL_LOG" ]
	[[ "$output" == *"pnix-install alpha"* ]]
}

@test "edit-interactive: --no-install skips install prompt and syntax error never prompts install" {
	make_profile "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/alpha" alpha "Local alpha"

	MOCK_GUM_CONFIRM=0 run "$PNIX_ROOT/bin/pnix-edit.sh" --no-install alpha
	[ "$status" -eq 0 ]
	[ ! -e "$INSTALL_LOG" ]

	MOCK_EDITOR_BREAK=1 MOCK_GUM_CONFIRM=0 run "$PNIX_ROOT/bin/pnix-edit.sh" alpha
	[ "$status" -eq 1 ]
	[ ! -e "$INSTALL_LOG" ]
}

@test "list-edit: Edit menu item and --action edit invoke PNIX_EDIT_BIN without running pnix-gc" {
	make_profile "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/alpha" alpha "Local alpha"
	make_profile "$PNIX_PROFILES_ROOT/cached_profiles/void/beta" beta "Upstream beta"

	PNIX_EDIT_BIN="$STUB/pnix-edit" MOCK_FZF_MATCH="alpha" MOCK_MENU_PICK="Edit" \
		run "$PNIX_ROOT/bin/pnix-list.sh"
	[ "$status" -eq 0 ]
	grep -qx "Edit" "$MENU_ITEMS"
	grep -qx "alpha" "$EDIT_LOG"
	[ ! -e "$GC_LOG" ]

	rm -f "$EDIT_LOG"
	PNIX_EDIT_BIN="$STUB/pnix-edit" MOCK_FZF_MATCH="alpha,beta" MOCK_GUM_CONFIRM=1 \
		run "$PNIX_ROOT/bin/pnix-list.sh" --action edit
	[ "$status" -eq 0 ]
	grep -qx -- '--no-install alpha' "$EDIT_LOG"
	grep -qx -- '--no-install beta' "$EDIT_LOG"
	[ ! -e "$GC_LOG" ]
}

@test "recommend-interactive: bare pnix-recommend on TTY picks source profile and prints table" {
	make_profile "$PNIX_PROFILES_ROOT/cached_profiles/void/office" office "Office suite" "office productivity"
	make_profile "$PNIX_PROFILES_ROOT/cached_profiles/void/fonts" fonts "Office fonts" "fonts office"
	cat >"$PNIX_PROFILES_ROOT/catalog/void/void-recommend.tsv" <<'EOF'
source_kind	source	target_kind	target	weight	reason_key
profile	office	profile	fonts	90	fonts
EOF

	MOCK_FZF_MATCH="office" run "$PNIX_ROOT/bin/pnix-recommend.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"fonts"* ]]

	MOCK_FZF_CANCEL=1 run "$PNIX_ROOT/bin/pnix-recommend.sh"
	[ "$status" -eq 0 ]
}

@test "recommend-interactive: bare pnix-recommend with PNIX_NO_PROMPT=1 exits 1 without picker" {
	make_profile "$PNIX_PROFILES_ROOT/cached_profiles/void/office" office "Office suite"

	PNIX_NO_PROMPT=1 run "$PNIX_ROOT/bin/pnix-recommend.sh"
	[ "$status" -eq 1 ]
	[ ! -e "$FZF_LOG" ]
}
