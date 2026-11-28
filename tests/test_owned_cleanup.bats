#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export HOME="$BATS_TEST_TMPDIR/home"
	export XDG_DATA_HOME="$HOME/.local/share"
	export PNIX_UI=plain
	export PNIX_TRASH_BIN=none
	mkdir -p "$HOME"
}

teardown() {
	pnix_test_assert_clean_repo
}

make_owned_conf() {
	local conf="$PNIX_ROOT/profiles/void/demo.conf"
	cat >"$conf" <<'EOF'
NAME="demo"
VERSION="1.0_1"
DESC="demo"
DEPS=""
TAGS="pnix"
OWNED_PATHS="
  ~/.local/bin/demo-script
  ~/.config/autostart/demo.desktop
"
CONFIG_PATHS="
  ~/.config/demo
"
EOF
	mkdir -p "$HOME/.local/bin" "$HOME/.config/autostart" "$HOME/.config/demo"
	printf '#!/bin/sh\n' >"$HOME/.local/bin/demo-script"
	chmod +x "$HOME/.local/bin/demo-script"
	printf '[Desktop Entry]\n' >"$HOME/.config/autostart/demo.desktop"
	printf 'config\n' >"$HOME/.config/demo/settings"
}

add_conf_line() {
	printf '%s\n' "$1" >>"$PNIX_ROOT/profiles/void/demo.conf"
}

add_owned_path() {
	local conf="$PNIX_ROOT/profiles/void/demo.conf" line="$1" tmp
	tmp="$(mktemp)"
	awk -v line="$line" '
		/^OWNED_PATHS="$/ { in_owned = 1; print; next }
		in_owned && /^"$/ { print line; in_owned = 0; print; next }
		{ print }
	' "$conf" >"$tmp" && mv "$tmp" "$conf"
}

trash_path() {
	printf '%s\n' "$HOME/.local/share/Trash/files/$1"
}

@test "owned: -y deletes owned files and trashes config" {
	make_owned_conf
	run "$PNIX_ROOT/bin/pnix-remove.sh" -y demo
	[ "$status" -eq 0 ]
	[ ! -e "$HOME/.local/bin/demo-script" ]
	[ ! -e "$HOME/.config/autostart/demo.desktop" ]
	[ -e "$(trash_path demo)" ]
	[ -f "$BATS_TEST_TMPDIR/gc-called" ]
}

@test "owned: --assume-no trashes owned files and keeps config" {
	make_owned_conf
	run "$PNIX_ROOT/bin/pnix-remove.sh" --assume-no demo
	[ "$status" -eq 0 ]
	[ -e "$(trash_path demo-script)" ]
	[ -e "$(trash_path demo.desktop)" ]
	[ -f "$HOME/.config/demo/settings" ]
	[ ! -f "$BATS_TEST_TMPDIR/gc-called" ]
}

@test "owned: non-interactive without flags trashes owned files" {
	make_owned_conf
	run "$PNIX_ROOT/bin/pnix-remove.sh" demo
	[ "$status" -eq 0 ]
	[ -e "$(trash_path demo-script)" ]
	[ -f "$HOME/.config/demo/settings" ]
}

@test "owned: --no-hooks skips owned cleanup" {
	make_owned_conf
	run "$PNIX_ROOT/bin/pnix-remove.sh" --no-hooks demo
	[ "$status" -eq 0 ]
	[ -e "$HOME/.local/bin/demo-script" ]
	[ -e "$HOME/.config/autostart/demo.desktop" ]
	[ -f "$HOME/.config/demo/settings" ]
}

@test "owned: interactive delete choice" {
	make_owned_conf
	add_conf_line 'REMOVE_CONFIG_PROMPT=false'
	unset PNIX_NO_PROMPT
	export PNIX_ASSUME_TTY=1
	run bash -c "printf '1\nn\n' | '$PNIX_ROOT/bin/pnix-remove.sh' demo"
	[ "$status" -eq 0 ]
	[ ! -e "$HOME/.local/bin/demo-script" ]
}

@test "owned: interactive trash choice" {
	make_owned_conf
	add_conf_line 'REMOVE_CONFIG_PROMPT=false'
	unset PNIX_NO_PROMPT
	export PNIX_ASSUME_TTY=1
	run bash -c "printf '2\nn\n' | '$PNIX_ROOT/bin/pnix-remove.sh' demo"
	[ "$status" -eq 0 ]
	[ -e "$(trash_path demo-script)" ]
}

@test "owned: interactive keep choice" {
	make_owned_conf
	add_conf_line 'REMOVE_CONFIG_PROMPT=false'
	unset PNIX_NO_PROMPT
	export PNIX_ASSUME_TTY=1
	run bash -c "printf '3\nn\n' | '$PNIX_ROOT/bin/pnix-remove.sh' demo"
	[ "$status" -eq 0 ]
	[ -e "$HOME/.local/bin/demo-script" ]
}

@test "owned: --assume-no wins over -y" {
	make_owned_conf
	run "$PNIX_ROOT/bin/pnix-remove.sh" -y --assume-no demo
	[ "$status" -eq 0 ]
	[ -e "$(trash_path demo-script)" ]
	[ -f "$HOME/.config/demo/settings" ]
}

@test "owned: outside home, glob and directory paths are skipped" {
	make_owned_conf
	mkdir -p "$HOME/.local/share/demo-dir"
	printf 'other\n' >"$HOME/.local/bin/other"
	printf 'outside\n' >"$BATS_TEST_TMPDIR/outside"
	add_owned_path "  $BATS_TEST_TMPDIR/outside"
	add_owned_path '  ~/.local/bin/*'
	add_owned_path '  ~/.local/share/demo-dir'
	run "$PNIX_ROOT/bin/pnix-remove.sh" -y demo
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/outside" ]
	[ -f "$HOME/.local/bin/other" ]
	[ -d "$HOME/.local/share/demo-dir" ]
	[ ! -e "$HOME/.local/bin/demo-script" ]
}

@test "owned: missing owned path is ignored" {
	make_owned_conf
	add_owned_path '  ~/.local/bin/missing-script'
	run "$PNIX_ROOT/bin/pnix-remove.sh" -y demo
	[ "$status" -eq 0 ]
	[ ! -e "$HOME/.local/bin/demo-script" ]
}

@test "owned: backend failure leaves owned files" {
	make_owned_conf
	export MOCK_BACKEND_FAIL=1
	run "$PNIX_ROOT/bin/pnix-remove.sh" -y demo
	[ "$status" -ne 0 ]
	[ -e "$HOME/.local/bin/demo-script" ]
}

@test "owned: help documents the flags" {
	run "$PNIX_ROOT/bin/pnix-remove.sh" -h
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -q -- '--assume-no'
	printf '%s\n' "$output" | grep -q 'OWNED_PATHS'
}

@test "owned: P1 profiles declare OWNED_PATHS" {
	grep -q '^OWNED_PATHS=' "$PROFILES_ROOT/cached_profiles/void/recent-folders/recent-folders.conf"
	grep -q '^OWNED_PATHS=' "$PROFILES_ROOT/cached_profiles/void/copy-image-thunar/copy-image-thunar.conf"
	grep -q '^OWNED_PATHS=' "$PROFILES_ROOT/cached_profiles/void/copy-image-nemo/copy-image-nemo.conf"
	grep -q '^OWNED_PATHS=' "$PROFILES_ROOT/cached_profiles/void/copy-image-dolphin/copy-image-dolphin.conf"
}

@test "owned: recent-folders hook leaves owned files to the frontend" {
	local src="$PROFILES_ROOT/cached_profiles/void/recent-folders"
	local dir="$PNIX_ROOT/cached_profiles/void/recent-folders"
	cp -a "$src" "$dir"
	export PNIX_PROFILE_DIR="$dir"
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=/dev/null
	source "$dir/recent-folders-hooks.sh"
	mkdir -p "$HOME/.local/bin" "$HOME/.config/autostart"
	printf '#!/bin/sh\nexit 0\n' >"$HOME/.local/bin/pnix-recent-folders"
	chmod +x "$HOME/.local/bin/pnix-recent-folders"
	printf '[Desktop Entry]\n' >"$HOME/.config/autostart/pnix-recent-folders.desktop"
	export PNIX_OWNED_CLEANUP=1
	run post_remove
	[ "$status" -eq 0 ]
	[ -x "$HOME/.local/bin/pnix-recent-folders" ]
	[ -f "$HOME/.config/autostart/pnix-recent-folders.desktop" ]
}
