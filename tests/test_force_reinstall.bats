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

@test "force-reinstall: xbps -f/--force bypasses up-to-date skip, passes -f and preserves -- flags" {
	make_profile void demo
	run "$PNIX_ROOT/bin/pnix-install.sh" demo
	[ "$status" -eq 0 ]
	local rec ver
	rec="$(pnix_record_get "pnix-deadbeef00-demo")"
	ver="${rec#* }"

	# Without --force, unchanged profile is skipped.
	rm -f "$BATS_TEST_TMPDIR/backend-args"
	export MOCK_INSTALLED="pnix-deadbeef00-demo"
	export MOCK_PKG_VERSIONS="pnix-deadbeef00-demo=${ver}"
	run "$PNIX_ROOT/bin/pnix-install.sh" demo
	[ "$status" -eq 0 ]
	[[ "$output" == *"is up to date"* ]]
	[ ! -f "$BATS_TEST_TMPDIR/backend-args" ]

	# With -f and passthrough -- -D, driver rebuilds, passes -f and keeps -D.
	run "$PNIX_ROOT/bin/pnix-install.sh" -f demo -- -D
	[ "$status" -eq 0 ]
	grep -q -- 'xbps-install -Suy -f ' "$BATS_TEST_TMPDIR/backend-args"
	grep -q -- ' -D pnix-deadbeef00-demo' "$BATS_TEST_TMPDIR/backend-args"
	[ -f "$PNIX_STATE_DIR/void/installed/demo/meta" ]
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

@test "force-reinstall: xbps isolates PNIX_FORCE=0 when ensure_src_tooling runs" {
	if [ -d "$PROFILES_ROOT/cached_profiles/void/xbps-src-tools" ]; then
		cp -a "$PROFILES_ROOT/cached_profiles/void/xbps-src-tools" \
			"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/xbps-src-tools"
	fi
	mkdir -p "$PNIX_SRC_DIR/etc"
	cp "$BATS_TEST_DIRNAME/mocks/xbps-src" "$PNIX_SRC_DIR/xbps-src"
	chmod +x "$PNIX_SRC_DIR/xbps-src"

	# Install xbps-src-tools first so it is up-to-date.
	run "$PNIX_ROOT/bin/pnix-install.sh" xbps-src-tools
	[ "$status" -eq 0 ]
	local trec tver
	trec="$(pnix_record_get "pnix-deadbeef00-xbps-src-tools")"
	tver="${trec#* }"

	make_profile void srcapp 'SRC_DEPS="brave-bin"'
	rm -f "$BATS_TEST_TMPDIR/backend-args"
	export MOCK_INSTALLED="pnix-deadbeef00-xbps-src-tools"
	export MOCK_PKG_VERSIONS="pnix-deadbeef00-xbps-src-tools=${tver}"

	run "$PNIX_ROOT/bin/pnix-install.sh" --force srcapp
	[ "$status" -eq 0 ]
	grep -q 'pnix-deadbeef00-srcapp' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-deadbeef00-xbps-src-tools' "$BATS_TEST_TMPDIR/backend-args"
}

@test "force-reinstall: apt passes --reinstall and bypasses up-to-date skip" {
	make_profile debian debapp
	PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt \
		run "$PNIX_ROOT/bin/pnix-install.sh" debapp
	[ "$status" -eq 0 ]
	local rec ver
	rec="$(pnix_record_get "pnix-deadbeef00-debapp")"
	ver="${rec#* }"

	rm -f "$BATS_TEST_TMPDIR/backend-args"
	export MOCK_INSTALLED="pnix-deadbeef00-debapp"
	export MOCK_PKG_VERSION="${ver}"
	PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt \
		run "$PNIX_ROOT/bin/pnix-install.sh" --force debapp
	[ "$status" -eq 0 ]
	grep -q -- 'apt-get install -y --reinstall ' "$BATS_TEST_TMPDIR/backend-args"
}

@test "force-reinstall: pacman bypasses up-to-date skip and runs pacman -U" {
	make_profile arch archapp
	PNIX_FORCE_DISTRO=arch PNIX_FORCE_BACKEND=pacman \
		run "$PNIX_ROOT/bin/pnix-install.sh" archapp
	[ "$status" -eq 0 ]
	local rec ver
	rec="$(pnix_record_get "pnix-deadbeef00-archapp")"
	ver="${rec#* }"

	rm -f "$BATS_TEST_TMPDIR/backend-args"
	export MOCK_INSTALLED="pnix-deadbeef00-archapp"
	export MOCK_PKG_VERSION="${ver}"
	PNIX_FORCE_DISTRO=arch PNIX_FORCE_BACKEND=pacman \
		run "$PNIX_ROOT/bin/pnix-install.sh" -f archapp
	[ "$status" -eq 0 ]
	grep -q -- 'pacman -U --noconfirm ' "$BATS_TEST_TMPDIR/backend-args"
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
	grep -qx -- '--force -y tools' "$BATS_TEST_TMPDIR/call-install"
	grep -qx -- '--force -y alpha' "$BATS_TEST_TMPDIR/call-install"
}

@test "list-reinstall: confirmation defaults to no, --assume-no aborts, and partial failure continues and exits 1" {
	make_profile void tools
	make_profile void alpha
	make_list_stubs
	tty_env
	export MOCK_INSTALLED="pnix-deadbeef00-tools"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-tools-1.0_1"

	# Declining confirmation does nothing.
	MOCK_FZF_MATCH="tools" MOCK_GUM_CONFIRM=1 \
		run "$PNIX_ROOT/bin/pnix-list.sh" --installed --action reinstall
	[ "$status" -eq 0 ]
	[ ! -f "$BATS_TEST_TMPDIR/call-install" ]

	# --assume-no wins over -y.
	MOCK_FZF_MATCH="tools" \
		run "$PNIX_ROOT/bin/pnix-list.sh" --installed --action reinstall -y --assume-no
	[ "$status" -eq 0 ]
	[ ! -f "$BATS_TEST_TMPDIR/call-install" ]

	# Partial failure continues remaining profiles and exits 1.
	MOCK_FZF_MATCH="tools,alpha" MOCK_INSTALL_FAIL="tools" \
		run "$PNIX_ROOT/bin/pnix-list.sh" --action reinstall -y
	[ "$status" -eq 1 ]
	grep -qx -- '--force -y tools' "$BATS_TEST_TMPDIR/call-install"
	grep -qx -- '--force -y alpha' "$BATS_TEST_TMPDIR/call-install"
	[[ "$output" == *"1 profile(s) succeeded, 1 failed."* ]]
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
