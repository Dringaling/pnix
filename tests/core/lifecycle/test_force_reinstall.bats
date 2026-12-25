#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Module 129: pnix-install -f/--force (PNIX_FORCE=1 across xbps/apt/pacman)
# and unified pnix-list --action reinstall / TTY Reinstall (--force) menu.

load helper

bats_require_minimum_version 1.5.0

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export HOME="$BATS_TEST_TMPDIR/home"
	mkdir -p "$HOME"
	export PNIX_LANG=en
	export PNIX_NO_SELF_UPDATE_CHECK=1
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"

	STUB="$BATS_TEST_TMPDIR/stub-bin"
	mkdir -p "$STUB"
}

teardown() {
	pnix_test_assert_clean_repo
}

make_profile() {
	local distro="$1" name="$2" extra="${3:-}"
	local dir="$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/${distro}/${name}"
	mkdir -p "$dir"
	cat >"${dir}/${name}.conf" <<EOF
NAME="${name}"
VERSION="1.0_1"
DESC="Test profile ${name}"
DEPS="pkg-${name}"
TAGS="test"
${extra}
EOF
}

make_list_stubs() {
	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >"${BATS_TEST_TMPDIR}/fzf-args"
is_menu=0
for arg in "$@"; do
  [ "$arg" = "--nth=1" ] && is_menu=1
done
if [ "$is_menu" -eq 1 ]; then
  mapfile -t opts
  : >"${BATS_TEST_TMPDIR}/menu-items"
  for o in "${opts[@]}"; do
    printf '%s\n' "${o%%$'\t'*}" >>"${BATS_TEST_TMPDIR}/menu-items"
  done
  for o in "${opts[@]}"; do
    label="${o%%$'\t'*}"
    case "$label" in *"${MOCK_MENU_PICK:-Cancel}"*) printf '%s\n' "$o"; exit 0 ;; esac
  done
  exit 130
fi
cat >"${BATS_TEST_TMPDIR}/fzf-input"
if [ -n "${MOCK_FZF_MATCH:-}" ]; then
  IFS=',' read -r -a pats <<<"$MOCK_FZF_MATCH"
  while IFS= read -r line; do
    for pat in "${pats[@]}"; do
      if [[ "$line" == *"$pat"* ]]; then
        printf '%s\n' "$line"
        break
      fi
    done
  done <"${BATS_TEST_TMPDIR}/fzf-input"
else
  sed -n '1p' "${BATS_TEST_TMPDIR}/fzf-input"
fi
EOF
	cat >"$STUB/gum" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  choose)
    shift
    opts=()
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --header | --height | --limit) shift 2 ;;
        --*) shift ;;
        *) opts+=("$1"); shift ;;
      esac
    done
    printf '%s\n' "${opts[@]}" >"${BATS_TEST_TMPDIR}/menu-items"
    for o in "${opts[@]}"; do
      case "$o" in *"${MOCK_MENU_PICK:-Cancel}"*) printf '%s\n' "$o"; exit 0 ;; esac
    done
    exit 130
    ;;
  confirm)
    [ "${MOCK_GUM_CONFIRM:-1}" = "0" ] && exit 0
    exit 1
    ;;
  style | join)
    printf '%s\n' "${*: -1}"
    exit 0
    ;;
esac
exit 0
EOF
	cat >"$STUB/pnix-install" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${BATS_TEST_TMPDIR}/call-install"
if [ -n "${MOCK_INSTALL_FAIL:-}" ] && [[ " $* " == *" ${MOCK_INSTALL_FAIL} "* ]]; then
  exit 1
fi
exit 0
EOF
	chmod +x "$STUB"/*
	export PNIX_FZF_BIN="$STUB/fzf" PNIX_GUM_BIN="$STUB/gum"
	export PNIX_INSTALL_BIN="$STUB/pnix-install"
}

tty_env() {
	unset PNIX_NO_PROMPT
	export PNIX_ASSUME_TTY=1 PNIX_UI=auto PNIX_NO_SELF_UPDATE_CHECK=1
}

@test "force-reinstall: hooks receive PNIX_HOOK_PHASE=upgrade and PNIX_HOOK_REASON=reinstall" {
	make_profile void hookapp
	local dir="$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/hookapp"
	cat >"${dir}/hookapp-hooks.sh" <<'EOF'
post_install() { printf 'POST_INSTALL:%s:%s\n' "$PNIX_HOOK_PHASE" "$PNIX_HOOK_REASON" >>"${HOOK_LOG:?}"; }
pre_upgrade()  { printf 'PRE_UPGRADE:%s:%s\n'  "$PNIX_HOOK_PHASE" "$PNIX_HOOK_REASON" >>"${HOOK_LOG:?}"; }
post_upgrade() { printf 'POST_UPGRADE:%s:%s\n' "$PNIX_HOOK_PHASE" "$PNIX_HOOK_REASON" >>"${HOOK_LOG:?}"; }
EOF
	export HOOK_LOG="$BATS_TEST_TMPDIR/hooks.log"
	run "$PNIX_ROOT/bin/pnix-install.sh" hookapp
	[ "$status" -eq 0 ]
	grep -qx 'POST_INSTALL:install:fresh' "$HOOK_LOG"

	local rec ver
	rec="$(pnix_record_get "pnix-deadbeef00-hookapp")"
	ver="${rec#* }"
	: >"$HOOK_LOG"
	export MOCK_INSTALLED="pnix-deadbeef00-hookapp"
	export MOCK_PKG_VERSIONS="pnix-deadbeef00-hookapp=${ver}"

	run "$PNIX_ROOT/bin/pnix-install.sh" --force hookapp
	[ "$status" -eq 0 ]
	grep -qx 'PRE_UPGRADE:upgrade:reinstall' "$HOOK_LOG"
	grep -qx 'POST_UPGRADE:upgrade:reinstall' "$HOOK_LOG"
	! grep -q 'POST_INSTALL' "$HOOK_LOG"

	# --no-hooks still skips hooks even with --force.
	: >"$HOOK_LOG"
	run "$PNIX_ROOT/bin/pnix-install.sh" --force --no-hooks hookapp
	[ "$status" -eq 0 ]
	[ ! -s "$HOOK_LOG" ]
}

@test "list-reinstall: menu hides Reinstall (--force) when only uninstalled profiles are picked" {
	make_profile void fresh
	make_list_stubs
	tty_env
	export MOCK_INSTALLED="" MOCK_MANUAL_PKGS=""

	MOCK_FZF_MATCH="fresh" MOCK_MENU_PICK="Cancel" run "$PNIX_ROOT/bin/pnix-list.sh"
	[ "$status" -eq 0 ]
	grep -qx 'Install' "$BATS_TEST_TMPDIR/menu-items"
	! grep -q 'Reinstall' "$BATS_TEST_TMPDIR/menu-items"
}

@test "list-reinstall: menu shows Reinstall (--force) consistently across default, --installed and --all-tokens" {
	make_profile void tools
	make_list_stubs
	tty_env
	export MOCK_INSTALLED="pnix-deadbeef00-tools"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-tools-1.0_1"

	local mode
	for mode in "" "--installed" "--all-tokens"; do
		rm -f "$BATS_TEST_TMPDIR/menu-items" "$BATS_TEST_TMPDIR/call-install"
		# shellcheck disable=SC2086
		MOCK_FZF_MATCH="tools" MOCK_MENU_PICK="Reinstall" \
			run "$PNIX_ROOT/bin/pnix-list.sh" $mode -y
		[ "$status" -eq 0 ]
		grep -qx 'Reinstall (--force)' "$BATS_TEST_TMPDIR/menu-items"
		grep -qx -- '--force -y tools' "$BATS_TEST_TMPDIR/call-install"
	done
}

@test "list-reinstall: mixed selection (installed + uninstalled) shows Reinstall (--force) and runs --force on all .conf items" {
	make_profile void tools
	make_profile void alpha
	make_list_stubs
	tty_env
	export MOCK_INSTALLED="pnix-deadbeef00-tools"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-tools-1.0_1"

	MOCK_FZF_MATCH="tools,alpha" MOCK_MENU_PICK="Reinstall" \
		run "$PNIX_ROOT/bin/pnix-list.sh" -y
	[ "$status" -eq 0 ]
	grep -qx 'Reinstall (--force)' "$BATS_TEST_TMPDIR/menu-items"
	grep -qx -- '--force -y alpha tools' "$BATS_TEST_TMPDIR/call-install"
}

@test "list-reinstall: passes --force batch to pnix-install without outer confirm and propagates failure" {
	make_profile void tools
	make_profile void alpha
	make_list_stubs
	tty_env
	export MOCK_INSTALLED="pnix-deadbeef00-tools"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-tools-1.0_1"

	# No outer confirm in pnix-list; forwards batch to pnix-install once.
	MOCK_FZF_MATCH="tools" \
		run "$PNIX_ROOT/bin/pnix-list.sh" --installed --action reinstall
	[ "$status" -eq 0 ]
	grep -qx -- '--force tools' "$BATS_TEST_TMPDIR/call-install"
	rm -f "$BATS_TEST_TMPDIR/call-install"

	# Failure from pnix-install propagates exit 1 and reports failed batch.
	MOCK_FZF_MATCH="tools,alpha" MOCK_INSTALL_FAIL="tools" \
		run "$PNIX_ROOT/bin/pnix-list.sh" --action reinstall -y
	[ "$status" -eq 1 ]
	grep -qx -- '--force -y alpha tools' "$BATS_TEST_TMPDIR/call-install"
	[[ "$output" == *"0 profile(s) succeeded, 2 failed."* ]]
}

@test "list-reinstall: orphan or foreign selection with --action reinstall exits 0 without calling pnix-install" {
	make_list_stubs
	tty_env
	export MOCK_INSTALLED="pnix-a1b2c3d4e5-foreign"
	export MOCK_MANUAL_PKGS="pnix-a1b2c3d4e5-foreign-1.0_1"

	MOCK_FZF_MATCH="foreign" \
		run "$PNIX_ROOT/bin/pnix-list.sh" --all-tokens --action reinstall -y
	[ "$status" -eq 0 ]
	[ ! -f "$BATS_TEST_TMPDIR/call-install" ]
	[[ "$output" == *"pnix-a1b2c3d4e5-foreign"* ]]
	[[ "$output" == *"no profile .conf found"* ]]
}

@test "force-reinstall: EN/VI help documents -f/--force scope on pnix-install and reinstall on pnix-list" {
	run "$PNIX_ROOT/bin/pnix-install.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"-f, --force"* ]]
	[[ "$output" == *"Scope of \`-f, --force\`"* ]]

	PNIX_LANG=vi run "$PNIX_ROOT/bin/pnix-install.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"-f, --force"* ]]
	[[ "$output" == *"Phạm vi tác động của \`-f, --force\`"* ]]

	run "$PNIX_ROOT/bin/pnix-list.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"reinstall"* ]]
	[[ "$output" == *"Reinstall (\`--force\`)"* ]]

	PNIX_LANG=vi run "$PNIX_ROOT/bin/pnix-list.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"reinstall"* ]]
	[[ "$output" == *"Cài lại (\`--force\`)"* ]]
}
