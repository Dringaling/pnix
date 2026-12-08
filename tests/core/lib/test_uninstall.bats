#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Module 125: Advisory uninstall.sh (fonts prompt, read-only 1a/1b/clean check,
# TTY menu & non-TTY safety, symlink protection, sealed snapshot cleanup).

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export HOME="$BATS_TEST_TMPDIR/home"
	mkdir -p "$HOME"
	export PNIX_LANG=en
	export PNIX_UI=plain
	export PNIX_NO_PROMPT=1
	export PNIX_DISTRO=void
	export PNIX_FORCE_DISTRO=void
	export PNIX_FORCE_BACKEND=xbps
	unset PNIX_TOKEN PNIX_STATE_DIR PNIX_STATE_FILE PNIX_CONFIG_FILE PNIX_LOCAL_PROFILES_ROOT
	unset XDG_DATA_HOME XDG_CONFIG_HOME XDG_STATE_HOME XDG_CACHE_HOME
	cp "$REAL_ROOT/install.sh" "$REAL_ROOT/uninstall.sh" "$PNIX_ROOT/"
	cp "$REAL_ROOT/.pnix.config" "$PNIX_ROOT/" 2>/dev/null || true
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/snapshot.sh
	source "$PNIX_ROOT/utils/snapshot.sh"

	# Stub fc-cache so font uninstall never touches host font cache
	STUB="$BATS_TEST_TMPDIR/stub-bin"
	mkdir -p "$STUB"
	printf '#!/bin/sh\nexit 0\n' >"$STUB/fc-cache"
	chmod +x "$STUB/fc-cache"
	export PNIX_FC_CACHE_BIN="$STUB/fc-cache"

	# Install pnix (--copy) into sandbox $HOME
	bash "$PNIX_ROOT/install.sh" --copy --no-rc --no-configure --no-fonts --no-prompt >/dev/null
	mkdir -p "$HOME/.config/pnix" "$HOME/.local/state/pnix/void" "$HOME/.cache/pnix"
	printf 'PNIX_LANG=en\n' >"$HOME/.config/pnix/config"
	printf 'PNIX_TOKEN=deadbeef00\nPNIX_TOKEN_CREATED=2025-01-01T00:00:00Z\n' >"$HOME/.local/state/pnix/void/state"
	printf 'cached\n' >"$HOME/.cache/pnix/dummy"
}

teardown() {
	chmod -R u+w "$BATS_TEST_TMPDIR" 2>/dev/null || true
	pnix_test_assert_clean_repo
}

make_valid_snapshot() {
	local name="$1" pkg="pnix-deadbeef00-${1}"
	local src="$HOME/.config/pnix/local/cached_profiles/void/${name}"
	mkdir -p "$src"
	printf 'NAME="%s"\nVERSION="1.0_1"\nDEPS="curl"\n' "$name" >"$src/${name}.conf"
	export PNIX_BACKEND=xbps
	export PNIX_TOKEN=deadbeef00
	pnix_snapshot_prepare "$src/${name}.conf" "$name" "$pkg" "deadbeef00" >/dev/null
	pnix_snapshot_finalize "$name" >/dev/null
	unset PNIX_TOKEN
}

@test "uninstall: clean state non-TTY keeps fonts, config, and state and prints hints" {
	mkdir -p "$HOME/.local/share/fonts/pnix"
	printf 'font\n' >"$HOME/.local/share/fonts/pnix/Noto.ttf"

	run bash "$PNIX_ROOT/uninstall.sh" --no-rc
	[ "$status" -eq 0 ]
	[ ! -L "$HOME/.local/bin/pnix" ]
	[ ! -e "$HOME/.local/share/pnix/cores" ]
	[ -d "$HOME/.local/share/fonts/pnix" ]
	[ -f "$HOME/.config/pnix/config" ]
	[ -f "$HOME/.local/state/pnix/void/state" ]
	[[ "$output" == *"--remove-fonts"* ]]
	[[ "$output" == *"--purge-data"* ]]
}

@test "uninstall: clean state with --remove-fonts --purge-data removes sealed snapshots cleanly" {
	mkdir -p "$HOME/.local/share/fonts/pnix"
	printf 'font\n' >"$HOME/.local/share/fonts/pnix/Noto.ttf"
	make_valid_snapshot "sealedprof"
	# Verify snapshot is sealed 0500 before uninstall
	[ "$(stat -c '%a' "$HOME/.local/state/pnix/void/installed/sealedprof")" = "500" ]

	run bash "$PNIX_ROOT/uninstall.sh" --remove-fonts --purge-data --no-rc
	[ "$status" -eq 0 ]
	[ ! -d "$HOME/.local/share/fonts/pnix" ]
	[ ! -e "$HOME/.config/pnix/config" ]
	[ ! -e "$HOME/.local/state/pnix" ]
	[ ! -e "$HOME/.cache/pnix" ]
}

@test "uninstall: --keep-fonts and --remove-fonts conflict" {
	run bash "$PNIX_ROOT/uninstall.sh" --keep-fonts --remove-fonts
	[ "$status" -eq 2 ]
}

@test "uninstall: case 1a (missing snapshot) prints recover + pnix-list guidance and keeps state/config" {
	make_valid_snapshot "goodprof"
	export MOCK_INSTALLED="pnix-deadbeef00-goodprof pnix-deadbeef00-lostprof"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-goodprof-1.0_1 pnix-deadbeef00-lostprof-1.0_1"

	run bash "$PNIX_ROOT/uninstall.sh" --no-rc
	[ "$status" -eq 0 ]
	[[ "$output" == *"pnix-recover --all"* ]]
	[[ "$output" == *"pnix-list"* ]]
	[[ "$output" == *"lostprof"* ]]
	[[ "$output" == *"keep"* ]]
	[ -f "$HOME/.config/pnix/config" ]
	[ -f "$HOME/.local/state/pnix/void/state" ]
	[ ! -e "$BATS_TEST_TMPDIR/backend-args" ]
}

@test "uninstall: case 1b (all snapshots valid) prints pnix-list guidance without recover and keeps state/config" {
	make_valid_snapshot "goodprof"
	export MOCK_INSTALLED="pnix-deadbeef00-goodprof"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-goodprof-1.0_1"

	run bash "$PNIX_ROOT/uninstall.sh" --no-rc
	[ "$status" -eq 0 ]
	[[ "$output" == *"pnix-list"* ]]
	[[ "$output" != *"pnix-recover --all"* ]]
	[ -f "$HOME/.config/pnix/config" ]
	[ -f "$HOME/.local/state/pnix/void/state" ]
}

@test "uninstall: case 1a/1b non-TTY refuses --purge-data without -y" {
	export MOCK_INSTALLED="pnix-deadbeef00-lostprof"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-lostprof-1.0_1"

	run bash "$PNIX_ROOT/uninstall.sh" --purge-data --no-rc
	[ "$status" -eq 1 ]
	[[ "$output" == *"--purge-data -y"* ]]
	[ -L "$HOME/.local/bin/pnix" ]
	[ -f "$HOME/.local/state/pnix/void/state" ]
}

@test "uninstall: case 1a/1b non-TTY with --purge-data -y warns and removes data" {
	export MOCK_INSTALLED="pnix-deadbeef00-lostprof"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-lostprof-1.0_1"

	run bash "$PNIX_ROOT/uninstall.sh" --purge-data -y --no-rc
	[ "$status" -eq 0 ]
	[[ "$output" == *"WARNING"* ]]
	[ ! -e "$HOME/.local/state/pnix" ]
	[ ! -e "$HOME/.config/pnix/config" ]
}

@test "uninstall: case 1a on TTY pauses cleanly on default choice 1 (Enter)" {
	export MOCK_INSTALLED="pnix-deadbeef00-lostprof"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-lostprof-1.0_1"

	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 bash -c 'printf "\n" | bash "$1/uninstall.sh" --no-rc' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" == *"paused"* ]]
	[ -L "$HOME/.local/bin/pnix" ]
	[ -d "$HOME/.local/share/pnix/cores" ]
	[ -f "$HOME/.local/state/pnix/void/state" ]
}

@test "uninstall: case 1b on TTY choice 2 uninstalls app and keeps fonts, config, state" {
	mkdir -p "$HOME/.local/share/fonts/pnix"
	printf 'font\n' >"$HOME/.local/share/fonts/pnix/Noto.ttf"
	make_valid_snapshot "goodprof"
	export MOCK_INSTALLED="pnix-deadbeef00-goodprof"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-goodprof-1.0_1"

	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 bash -c 'printf "2\nn\n" | bash "$1/uninstall.sh" --no-rc' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ ! -L "$HOME/.local/bin/pnix" ]
	[ -d "$HOME/.local/share/fonts/pnix" ]
	[ -f "$HOME/.config/pnix/config" ]
	[ -f "$HOME/.local/state/pnix/void/state" ]
}

@test "uninstall: case 1a on TTY choice 3 downgrades to keeping data when re-confirmation is declined" {
	export MOCK_INSTALLED="pnix-deadbeef00-lostprof"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-lostprof-1.0_1"

	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 bash -c 'printf "3\nn\n" | bash "$1/uninstall.sh" --no-rc' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Keeping config and state"* ]]
	[ ! -L "$HOME/.local/bin/pnix" ]
	[ -f "$HOME/.config/pnix/config" ]
	[ -f "$HOME/.local/state/pnix/void/state" ]
}

@test "uninstall: case 1a on TTY choice 3 with y confirmation deletes config and state" {
	export MOCK_INSTALLED="pnix-deadbeef00-lostprof"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-lostprof-1.0_1"

	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 bash -c 'printf "3\ny\n" | bash "$1/uninstall.sh" --no-rc' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ ! -L "$HOME/.local/bin/pnix" ]
	[ ! -e "$HOME/.config/pnix/config" ]
	[ ! -e "$HOME/.local/state/pnix" ]
}

@test "uninstall: clean state on TTY removes fonts on y and keeps config/state on Enter" {
	mkdir -p "$HOME/.local/share/fonts/pnix"
	printf 'font\n' >"$HOME/.local/share/fonts/pnix/Noto.ttf"

	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 bash -c 'printf "y\n\n" | bash "$1/uninstall.sh" --no-rc' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ ! -d "$HOME/.local/share/fonts/pnix" ]
	[ -f "$HOME/.config/pnix/config" ]
	[ -f "$HOME/.local/state/pnix/void/state" ]
}

@test "uninstall: symlinked app (--link) and symlinked local/ never delete target directories" {
	local src_repo="$BATS_TEST_TMPDIR/git-src"
	local ext_local="$BATS_TEST_TMPDIR/user-dotfiles-local"
	mkdir -p "$src_repo/pnix-cores" "$src_repo/pnix-profiles/cached_profiles/void" "$ext_local/cached_profiles/void/mine"
	cp -a "$PNIX_ROOT/." "$src_repo/pnix-cores/"
	printf 'KEEP_REPO\n' >"$src_repo/pnix-cores/KEEP_REPO"
	printf 'KEEP_DOTFILES\n' >"$ext_local/cached_profiles/void/mine/mine.conf"

	rm -rf "$HOME/.config/pnix/local"
	bash "$src_repo/pnix-cores/install.sh" --link --local-dir "$ext_local" --no-rc --no-configure --no-fonts --no-prompt >/dev/null
	[ -L "$HOME/.local/share/pnix/cores" ]
	[ -L "$HOME/.config/pnix/local" ]

	run bash "$src_repo/pnix-cores/uninstall.sh" --purge-data --no-rc
	[ "$status" -eq 0 ]
	[ ! -L "$HOME/.local/share/pnix/cores" ]
	[ ! -L "$HOME/.config/pnix/local" ]
	[ -f "$src_repo/pnix-cores/KEEP_REPO" ]
	[ -f "$ext_local/cached_profiles/void/mine/mine.conf" ]
}

@test "uninstall: self-running from ~/.local/share/pnix/cores/uninstall.sh succeeds cleanly" {
	make_valid_snapshot "goodprof"
	export MOCK_INSTALLED="pnix-deadbeef00-goodprof"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-goodprof-1.0_1"

	run bash "$HOME/.local/share/pnix/cores/uninstall.sh" --no-rc
	[ "$status" -eq 0 ]
	[[ "$output" == *"pnix-list"* ]]
	[ ! -e "$HOME/.local/share/pnix/cores" ]
	[ -f "$HOME/.local/state/pnix/void/state" ]
}

@test "uninstall: stays backend-neutral and never invokes sudo or elevate" {
	! grep -Eq '\b(sudo|doas|elevate|xbps-|apt-get|pacman)\b' "$REAL_ROOT/uninstall.sh"
	run "$REAL_ROOT/scripts/check-frontend-neutral.sh"
	[ "$status" -eq 0 ]
}

@test "uninstall: detects old/legacy-token B/E packages, refuses non-TTY --purge-data without -y, and ignores C/D" {
	export PNIX_FAKE_UID=1000
	export PNIX_FAKE_USER=usera
	export MOCK_INSTALLED="pnix-1111111111-oldapp pnix-2222222222-otherapp"
	export MOCK_MANUAL_PKGS="pnix-1111111111-oldapp-1.0_1 pnix-2222222222-otherapp-1.0_1"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-2222222222-otherapp.meta" \
		pnix-2222222222-otherapp otherapp 2222222222 1001 userb \
		"2025-01-01T00:00:00Z" "2025-01-01T00:00:00Z" "void"

	run bash "$PNIX_ROOT/uninstall.sh" --purge-data --no-rc
	[ "$status" -eq 1 ]
	[[ "$output" == *"pnix-1111111111-oldapp"* ]]
	[[ "$output" == *"legacy-token"* ]]
	[[ "$output" != *"pnix-2222222222-otherapp"* ]]
	[[ "$output" == *"--purge-data -y"* ]]
	[ -L "$HOME/.local/bin/pnix" ]
	[ -f "$HOME/.local/state/pnix/void/state" ]

	# If only C/D packages exist, uninstall remains clean
	export MOCK_INSTALLED="pnix-2222222222-otherapp"
	export MOCK_MANUAL_PKGS="pnix-2222222222-otherapp-1.0_1"
	run bash "$PNIX_ROOT/uninstall.sh" --no-rc
	[ "$status" -eq 0 ]
	[ ! -L "$HOME/.local/bin/pnix" ]
}

@test "uninstall: piped non-TTY run with auto UI skips gum/fzf without breaking" {
	make_valid_snapshot "goodprof"
	export MOCK_INSTALLED="pnix-deadbeef00-goodprof"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-goodprof-1.0_1"
	printf '#!/usr/bin/env bash\necho "$*" >>"%s/gum.log"\nexit 1\n' "$BATS_TEST_TMPDIR" >"$STUB/gum"
	printf '#!/usr/bin/env bash\necho "$*" >>"%s/fzf.log"\nexit 1\n' "$BATS_TEST_TMPDIR" >"$STUB/fzf"
	chmod +x "$STUB/gum" "$STUB/fzf"

	run env -u PNIX_NO_PROMPT -u PNIX_ASSUME_TTY PNIX_UI=auto PNIX_GUM_BIN="$STUB/gum" PNIX_FZF_BIN="$STUB/fzf" \
		setsid -w bash -c 'printf "2\nn\n" | bash "$1/uninstall.sh" --no-rc' _ "$PNIX_ROOT" </dev/null
	[ "$status" -eq 0 ]
	[ ! -s "$BATS_TEST_TMPDIR/gum.log" ]
	[ ! -s "$BATS_TEST_TMPDIR/fzf.log" ]
	[ -f "$HOME/.local/state/pnix/void/state" ]
}
