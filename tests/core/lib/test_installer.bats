#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# install.sh and uninstall.sh: per-user XDG install, copy/link modes, symlinks,
# shell rc PATH block, and rejection of removed --system scope.

load helper

SCRIPTS=(init install remove gc list why edit search select create-profile update-profile add-profile update profile-sync contribute recommend flow cart recover)

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	cp "$REAL_ROOT/install.sh" "$REAL_ROOT/uninstall.sh" "$REAL_ROOT/Makefile" "$PNIX_ROOT/"
	cp "$REAL_ROOT/views.tsv" "$PNIX_ROOT/" 2>/dev/null || true
	cp "$REAL_ROOT/.pnix.config" "$PNIX_ROOT/" 2>/dev/null || true
	mkdir -p "$PNIX_ROOT/vendor"
	cp "$REAL_ROOT"/vendor/*-docs.zip "$PNIX_ROOT/vendor/" 2>/dev/null || true
	export HOME="$BATS_TEST_TMPDIR/home"
	mkdir -p "$HOME"
	unset PNIX_CONFIG_FILE PNIX_LOCAL_PROFILES_ROOT PNIX_STATE_DIR PNIX_STATE_FILE
	unset XDG_DATA_HOME XDG_CONFIG_HOME XDG_STATE_HOME XDG_CACHE_HOME
	INSTALL="$PNIX_ROOT/install.sh"
	UNINSTALL="$PNIX_ROOT/uninstall.sh"
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "installer: default copy installs into ~/.local/share/pnix and symlinks every command into ~/.local/bin" {
	run "$INSTALL" --no-configure --no-fonts
	[ "$status" -eq 0 ]
	[ -d "$HOME/.local/share/pnix/cores" ]
	[ ! -L "$HOME/.local/share/pnix/cores" ]
	[ -w "$HOME/.local/share/pnix/cores/bin/pnix.sh" ]
	[ -L "$HOME/.local/bin/pnix" ]
	[ "$(readlink -f "$HOME/.local/bin/pnix")" = "$(readlink -f "$HOME/.local/share/pnix/cores/bin/pnix.sh")" ]
	for s in "${SCRIPTS[@]}"; do
		[ -L "$HOME/.local/bin/pnix-$s" ]
		[ "$(readlink -f "$HOME/.local/bin/pnix-$s")" = "$(readlink -f "$HOME/.local/share/pnix/cores/bin/pnix-$s.sh")" ]
	done
}

@test "installer: --link symlinks ~/.local/share/pnix/cores to the checkout" {
	run "$INSTALL" --link --no-configure --no-fonts
	[ "$status" -eq 0 ]
	[ -L "$HOME/.local/share/pnix/cores" ]
	[ "$(readlink -f "$HOME/.local/share/pnix/cores")" = "$(readlink -f "$PNIX_ROOT")" ]
	[ "$(readlink -f "$HOME/.local/bin/pnix")" = "$(readlink -f "$PNIX_ROOT/bin/pnix.sh")" ]
}

@test "installer: adds the PATH block only to existing rc files" {
	printf 'alias ll=ls\n' >"$HOME/.bashrc"
	printf 'setopt promptsubst\n' >"$HOME/.zshrc"
	run "$INSTALL" --copy --no-configure --no-fonts
	[ "$status" -eq 0 ]
	grep -qx '# >>> pnix path >>>' "$HOME/.bashrc"
	grep -qx '# >>> pnix path >>>' "$HOME/.zshrc"
	grep -q 'PATH="$HOME/.local/bin:$PATH"' "$HOME/.bashrc"
	[ ! -e "$HOME/.profile" ]
}

@test "installer: a second run does not duplicate the PATH block" {
	printf 'alias ll=ls\n' >"$HOME/.bashrc"
	run "$INSTALL" --copy --no-configure --no-fonts
	[ "$status" -eq 0 ]
	run "$INSTALL" --copy --no-configure --no-fonts
	[ "$status" -eq 0 ]
	[ "$(grep -cx '# >>> pnix path >>>' "$HOME/.bashrc")" -eq 1 ]
	[ "$(grep -cx '# <<< pnix path <<<' "$HOME/.bashrc")" -eq 1 ]
}

@test "installer: leaves rc files alone when PATH already has ~/.local/bin" {
	printf 'alias ll=ls\n' >"$HOME/.bashrc"
	cp "$HOME/.bashrc" "$BATS_TEST_TMPDIR/bashrc.before"
	run env PATH="$HOME/.local/bin:$PATH" "$INSTALL" --copy --no-configure --no-fonts
	[ "$status" -eq 0 ]
	cmp "$BATS_TEST_TMPDIR/bashrc.before" "$HOME/.bashrc"
}

@test "installer: --no-rc never writes to rc files" {
	printf 'alias ll=ls\n' >"$HOME/.bashrc"
	cp "$HOME/.bashrc" "$BATS_TEST_TMPDIR/bashrc.before"
	run "$INSTALL" --copy --no-configure --no-fonts --no-rc
	[ "$status" -eq 0 ]
	cmp "$BATS_TEST_TMPDIR/bashrc.before" "$HOME/.bashrc"
}

@test "installer: --system and --prefix are rejected cleanly" {
	run "$INSTALL" --system --no-configure
	[ "$status" -eq 2 ]
	[[ "$output" == *"--system"* ]]
	run "$INSTALL" --prefix /opt --no-configure
	[ "$status" -eq 2 ]
}

@test "installer: --copy and --link cannot be combined" {
	run "$INSTALL" --copy --link --no-configure
	[ "$status" -eq 2 ]
}

@test "installer: TTY choice 1 selects copy mode and Enter keeps copy default" {
	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 bash -c "printf '1\n\n\n' | '$INSTALL' --no-configure --no-fonts"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Enter = copy"* ]]
	[ -d "$HOME/.local/share/pnix/cores" ]
	[ ! -L "$HOME/.local/share/pnix/cores" ]
}

@test "installer: TTY choice 2 selects link mode" {
	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 bash -c "printf '2\n\n\n' | '$INSTALL' --no-configure --no-fonts"
	[ "$status" -eq 0 ]
	[ -L "$HOME/.local/share/pnix/cores" ]
	[ "$(readlink -f "$HOME/.local/share/pnix/cores")" = "$(readlink -f "$PNIX_ROOT")" ]
}

@test "installer: an invalid TTY mode choice falls back to copy mode" {
	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 bash -c "printf '9\n\n\n' | '$INSTALL' --no-configure --no-fonts"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Invalid choice '9'"* ]]
	[ -d "$HOME/.local/share/pnix/cores" ]
	[ ! -L "$HOME/.local/share/pnix/cores" ]
}

@test "installer: refuses to run as root unless PNIX_ALLOW_ROOT=1" {
	run env PNIX_FAKE_UID=0 "$INSTALL" --no-configure --no-fonts
	[ "$status" -ne 0 ]
	[[ "$output" == *"root"* ]]
}

@test "installer: forwards --lang to XDG user config" {
	run "$INSTALL" --copy --lang vi --no-fonts
	[ "$status" -eq 0 ]
	[ -f "$HOME/.config/pnix/config" ]
	grep -qx 'PNIX_LANG=vi' "$HOME/.config/pnix/config"
}

@test "installer: --no-configure leaves the user config untouched" {
	run "$INSTALL" --copy --no-configure --no-fonts
	[ "$status" -eq 0 ]
	[ ! -f "$HOME/.config/pnix/config" ]
	[ ! -f "$PNIX_ROOT/.pnix.local.config" ]
}

@test "installer: works when the vendor archives are missing" {
	rm -f "$PNIX_ROOT"/vendor/*-docs.zip
	run "$INSTALL" --copy --no-configure --no-fonts
	[ "$status" -eq 0 ]
	[ -L "$HOME/.local/bin/pnix-list" ]
}

@test "uninstaller: removes links, PATH block, and app copy while keeping XDG config/state" {
	printf 'alias ll=ls\n' >"$HOME/.bashrc"
	run "$INSTALL" --copy --lang vi --no-fonts
	[ "$status" -eq 0 ]
	mkdir -p "$HOME/.local/state/pnix/void"
	printf 'PNIX_TOKEN=deadbeef00\n' >"$HOME/.local/state/pnix/void/state"
	printf '#!/bin/sh\n' >"$HOME/.local/bin/other-tool"
	run "$UNINSTALL"
	[ "$status" -eq 0 ]
	[ ! -L "$HOME/.local/bin/pnix" ]
	for s in "${SCRIPTS[@]}"; do
		[ ! -L "$HOME/.local/bin/pnix-$s" ]
	done
	[ ! -e "$HOME/.local/share/pnix/cores" ]
	[ -f "$HOME/.local/bin/other-tool" ]
	[ -f "$HOME/.config/pnix/config" ]
	[ -f "$HOME/.local/state/pnix/void/state" ]
	grep -qx 'alias ll=ls' "$HOME/.bashrc"
	run grep -q '# >>> pnix path >>>' "$HOME/.bashrc"
	[ "$status" -ne 0 ]
}

@test "uninstaller: --no-rc keeps the PATH block" {
	printf 'alias ll=ls\n' >"$HOME/.bashrc"
	run "$INSTALL" --copy --no-configure --no-fonts
	[ "$status" -eq 0 ]
	run "$UNINSTALL" --no-rc
	[ "$status" -eq 0 ]
	[ ! -L "$HOME/.local/bin/pnix-list" ]
	grep -qx '# >>> pnix path >>>' "$HOME/.bashrc"
}

@test "uninstaller: keeps foreign symlinks unless --force is given" {
	mkdir -p "$HOME/.local/bin"
	ln -s /bin/true "$HOME/.local/bin/pnix-list"
	run "$UNINSTALL" --no-rc
	[ "$status" -eq 0 ]
	[[ "$output" == *"Skipped"* ]]
	[ -L "$HOME/.local/bin/pnix-list" ]
	run "$UNINSTALL" --no-rc --force
	[ "$status" -eq 0 ]
	[ ! -L "$HOME/.local/bin/pnix-list" ]
}

@test "uninstaller: --system is rejected cleanly" {
	run "$UNINSTALL" --system
	[ "$status" -eq 2 ]
}

@test "Makefile: install and uninstall only route to the scripts" {
	run make -C "$PNIX_ROOT" -n install
	[ "$status" -eq 0 ]
	[[ "$output" == *"install.sh"* ]]
	run make -C "$PNIX_ROOT" -n uninstall
	[ "$status" -eq 0 ]
	[[ "$output" == *"uninstall.sh"* ]]
	run grep -q 'ln -sf' "$REAL_ROOT/Makefile"
	[ "$status" -ne 0 ]
	run grep -q 'chmod +x' "$REAL_ROOT/Makefile"
	[ "$status" -ne 0 ]
}

@test "make install: a user install completes without error" {
	run env PNIX_INSTALL_NO_CONFIGURE=1 make -C "$PNIX_ROOT" install
	[ "$status" -eq 0 ]
	[ -L "$HOME/.local/bin/pnix-list" ]
}

@test "installer: ships views.tsv and libexec/pnix-core without overwriting user views.tsv" {
	mkdir -p "$PNIX_ROOT/libexec" "$HOME/.config/pnix"
	printf '#!/bin/sh\necho pnix-core\n' >"$PNIX_ROOT/libexec/pnix-core"
	chmod +x "$PNIX_ROOT/libexec/pnix-core"
	printf 'plain\tlist\tname desc\n' >"$HOME/.config/pnix/views.tsv"

	run "$INSTALL" --copy --no-configure --no-fonts --no-rc
	[ "$status" -eq 0 ]
	[ -f "$HOME/.local/share/pnix/cores/views.tsv" ]
	[ -x "$HOME/.local/share/pnix/cores/libexec/pnix-core" ]
	[ -L "$HOME/.local/bin/pnix-core" ]
	[ "$(readlink -f "$HOME/.local/bin/pnix-core")" = "$(readlink -f "$HOME/.local/share/pnix/cores/libexec/pnix-core")" ]
	grep -qx 'plain	list	name desc' "$HOME/.config/pnix/views.tsv"

	run "$UNINSTALL" --no-rc
	[ "$status" -eq 0 ]
	[ ! -L "$HOME/.local/bin/pnix-core" ]
	[ ! -e "$HOME/.local/share/pnix/cores" ]
	[ -f "$HOME/.config/pnix/views.tsv" ]
	grep -qx 'plain	list	name desc' "$HOME/.config/pnix/views.tsv"
}
