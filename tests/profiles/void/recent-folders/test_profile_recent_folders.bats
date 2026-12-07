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
	PROFILE_SRC="$PROFILES_ROOT/cached_profiles/void/recent-folders"
	PROFILE_DIR="$PNIX_ROOT/cached_profiles/void/recent-folders"
	cp -a "$PROFILE_SRC" "$PROFILE_DIR"
	export HOME="$BATS_TEST_TMPDIR/home"
	mkdir -p "$HOME/.local/share"
	export PNIX_PROFILE_DIR="$PROFILE_DIR"
	export PNIX_CONF_FILE="$PROFILE_DIR/recent-folders.conf"
	export PNIX_UI=plain
	export PNIX_NO_PROMPT=1
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/notify.sh
	source "$PNIX_ROOT/utils/notify.sh"
	# shellcheck source=../utils/hook.sh
	source "$PNIX_ROOT/utils/hook.sh"
	# shellcheck source=/dev/null
	source "$PROFILE_DIR/recent-folders-hooks.sh"
}

teardown() {
	pnix_test_assert_clean_repo
}

write_xbel() {
	mkdir -p "$HOME/Projects" "$HOME/Documents" "$HOME/.config"
	cat >"$HOME/.local/share/recently-used.xbel" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<xbel version="1.0">
  <bookmark href="file://$HOME/Projects/one.txt" modified="2026-01-01T10:00:00Z"/>
  <bookmark href="file://$HOME/Documents/two.txt" modified="2026-01-01T11:00:00Z"/>
  <bookmark href="file://$HOME/.config/three.txt" modified="2026-01-01T12:00:00Z"/>
  <bookmark href="file:///tmp/four.txt" modified="2026-01-01T13:00:00Z"/>
  <bookmark href="file://$HOME/five.txt" modified="2026-01-01T14:00:00Z"/>
</xbel>
EOF
}

@test "recent-folders: post_install deploys the watcher and bookmarks" {
	write_xbel
	run post_install
	[ "$status" -eq 0 ]
	[ -x "$HOME/.local/bin/pnix-recent-folders" ]
	[ -f "$HOME/.config/autostart/pnix-recent-folders.desktop" ]
	[ "$(readlink "$HOME/.local/share/pnix/recent-folders/00_Recent")" = "$HOME/Documents" ]
	[ -L "$HOME/.local/share/pnix/recent-folders/01_Recent_Folders/1_Documents" ]
	[ -L "$HOME/.local/share/pnix/recent-folders/01_Recent_Folders/2_Projects" ]
	[ ! -e "$HOME/.local/share/pnix/recent-folders/01_Recent_Folders/3_config" ]
	grep -q '00_Recent 00_Recent' "$HOME/.config/gtk-3.0/bookmarks"
	grep -q '01_Recent_Folders 01_Recent_Folders' "$HOME/.config/gtk-3.0/bookmarks"
}

@test "recent-folders: bookmarks preserve user lines and are not duplicated" {
	write_xbel
	mkdir -p "$HOME/.config/gtk-3.0"
	printf 'file:///tmp/user  User\n' >"$HOME/.config/gtk-3.0/bookmarks"
	run post_install
	[ "$status" -eq 0 ]
	run post_upgrade
	[ "$status" -eq 0 ]
	[ "$(grep -c '00_Recent 00_Recent' "$HOME/.config/gtk-3.0/bookmarks")" -eq 1 ]
	[ "$(grep -c '01_Recent_Folders 01_Recent_Folders' "$HOME/.config/gtk-3.0/bookmarks")" -eq 1 ]
	grep -q 'User' "$HOME/.config/gtk-3.0/bookmarks"
}

@test "recent-folders: duplicate basenames get distinct links" {
	mkdir -p "$HOME/a/Projects" "$HOME/b/Projects"
	cat >"$HOME/.local/share/recently-used.xbel" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<xbel version="1.0">
  <bookmark href="file://$HOME/a/Projects/a.txt" modified="2026-01-01T11:00:00Z"/>
  <bookmark href="file://$HOME/b/Projects/b.txt" modified="2026-01-01T10:00:00Z"/>
</xbel>
EOF
	run post_install
	[ "$status" -eq 0 ]
	[ -L "$HOME/.local/share/pnix/recent-folders/01_Recent_Folders/1_Projects" ]
	[ -L "$HOME/.local/share/pnix/recent-folders/01_Recent_Folders/2_Projects_2" ]
}

@test "recent-folders: malformed XBEL does not fail the hook" {
	printf 'not xml\n' >"$HOME/.local/share/recently-used.xbel"
	run post_install
	[ "$status" -eq 0 ]
	[ -x "$HOME/.local/bin/pnix-recent-folders" ]
}

@test "recent-folders: post_upgrade updates the deployed script" {
	write_xbel
	run post_install
	[ "$status" -eq 0 ]
	printf '\n# marker\n' >>"$PROFILE_DIR/assets/pnix-recent-folders"
	run post_upgrade
	[ "$status" -eq 0 ]
	grep -q '# marker' "$HOME/.local/bin/pnix-recent-folders"
}

@test "recent-folders: post_remove removes program files and bookmarks" {
	write_xbel
	mkdir -p "$HOME/.config/gtk-3.0"
	printf 'file:///tmp/user  User\n' >"$HOME/.config/gtk-3.0/bookmarks"
	run post_install
	[ "$status" -eq 0 ]
	run post_remove
	[ "$status" -eq 0 ]
	[ ! -e "$HOME/.local/bin/pnix-recent-folders" ]
	[ ! -e "$HOME/.config/autostart/pnix-recent-folders.desktop" ]
	[ ! -e "$HOME/.local/share/pnix/recent-folders/00_Recent" ]
	[ -d "$HOME/.local/share/pnix/recent-folders/01_Recent_Folders" ]
	grep -q 'User' "$HOME/.config/gtk-3.0/bookmarks"
	! grep -q '00_Recent 00_Recent' "$HOME/.config/gtk-3.0/bookmarks"
}

@test "recent-folders: missing asset aborts deploy" {
	rm -f "$PROFILE_DIR/assets/pnix-recent-folders"
	run post_install
	[ "$status" -ne 0 ]
	[ ! -e "$HOME/.local/bin/pnix-recent-folders" ]
}

@test "recent-folders: CONFIG_PATHS exposes the data directory" {
	local paths
	paths="$(pnix_config_paths "$PNIX_CONF_FILE")"
	[[ "$paths" == *"$HOME/.local/share/pnix/recent-folders"* ]]
}

@test "recent-folders: pnix-install runs the hook" {
	write_xbel
	run "$PNIX_ROOT/bin/pnix-install.sh" recent-folders
	[ "$status" -eq 0 ]
	[ -x "$HOME/.local/bin/pnix-recent-folders" ]
	[ -f "$HOME/.config/autostart/pnix-recent-folders.desktop" ]
}
