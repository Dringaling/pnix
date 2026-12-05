#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# install.sh and uninstall.sh: scope selection, symlinks, shell rc PATH block.
#
# Every test runs against a sandbox copy of the checkout, a sandbox $HOME and,
# for system scope, a sandbox DESTDIR. Root is simulated with PNIX_FAKE_UID so
# the suite never calls sudo.

load helper

SCRIPTS=(init install remove gc list why edit search select create-profile update-profile add-profile)

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	cp "$REAL_ROOT/install.sh" "$REAL_ROOT/uninstall.sh" "$REAL_ROOT/Makefile" "$PNIX_ROOT/"
	cp "$REAL_ROOT/.pnix.config" "$PNIX_ROOT/" 2>/dev/null || true
	mkdir -p "$PNIX_ROOT/vendor"
	cp "$REAL_ROOT"/vendor/*-docs.zip "$PNIX_ROOT/vendor/" 2>/dev/null || true
	export HOME="$BATS_TEST_TMPDIR/home"
	mkdir -p "$HOME"
	INSTALL="$PNIX_ROOT/install.sh"
	UNINSTALL="$PNIX_ROOT/uninstall.sh"
	export PNIX_INSTALL_NO_ELEVATE=1
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "installer: --user symlinks every command into ~/.local/bin" {
	run "$INSTALL" --user --no-configure
	[ "$status" -eq 0 ]
	[ -L "$HOME/.local/bin/pnix" ]
	[ "$(readlink -f "$HOME/.local/bin/pnix")" = "$(readlink -f "$PNIX_ROOT/bin/pnix.sh")" ]
	for s in "${SCRIPTS[@]}"; do
		[ -L "$HOME/.local/bin/pnix-$s" ]
		[ "$(readlink -f "$HOME/.local/bin/pnix-$s")" = "$(readlink -f "$PNIX_ROOT/bin/pnix-$s.sh")" ]
	done
}

@test "installer: adds the PATH block only to existing rc files" {
	printf 'alias ll=ls\n' >"$HOME/.bashrc"
	printf 'setopt promptsubst\n' >"$HOME/.zshrc"
	run "$INSTALL" --user --no-configure
	[ "$status" -eq 0 ]
	grep -qx '# >>> pnix path >>>' "$HOME/.bashrc"
	grep -qx '# >>> pnix path >>>' "$HOME/.zshrc"
	grep -q 'PATH="$HOME/.local/bin:$PATH"' "$HOME/.bashrc"
	[ ! -e "$HOME/.profile" ]
}

@test "installer: a second run does not duplicate the PATH block" {
	printf 'alias ll=ls\n' >"$HOME/.bashrc"
	run "$INSTALL" --user --no-configure
	[ "$status" -eq 0 ]
	run "$INSTALL" --user --no-configure
	[ "$status" -eq 0 ]
	[ "$(grep -cx '# >>> pnix path >>>' "$HOME/.bashrc")" -eq 1 ]
	[ "$(grep -cx '# <<< pnix path <<<' "$HOME/.bashrc")" -eq 1 ]
}

@test "installer: leaves rc files alone when PATH already has ~/.local/bin" {
	printf 'alias ll=ls\n' >"$HOME/.bashrc"
	cp "$HOME/.bashrc" "$BATS_TEST_TMPDIR/bashrc.before"
	run env PATH="$HOME/.local/bin:$PATH" "$INSTALL" --user --no-configure
	[ "$status" -eq 0 ]
	cmp "$BATS_TEST_TMPDIR/bashrc.before" "$HOME/.bashrc"
}

@test "installer: --no-rc never writes to rc files" {
	printf 'alias ll=ls\n' >"$HOME/.bashrc"
	cp "$HOME/.bashrc" "$BATS_TEST_TMPDIR/bashrc.before"
	run "$INSTALL" --user --no-configure --no-rc
	[ "$status" -eq 0 ]
	cmp "$BATS_TEST_TMPDIR/bashrc.before" "$HOME/.bashrc"
}

@test "installer: non-interactive runs default to system scope" {
	dest="$BATS_TEST_TMPDIR/dest"
	run env PNIX_FAKE_UID=0 DESTDIR="$dest" "$INSTALL" --no-configure
	[ "$status" -eq 0 ]
	[ -L "$dest/usr/local/bin/pnix-list" ]
}

@test "installer: TTY choice 1 installs for the user" {
	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 bash -c "printf '1\n' | '$INSTALL' --no-configure"
	[ "$status" -eq 0 ]
	[ -L "$HOME/.local/bin/pnix-list" ]
}

@test "installer: TTY choice 2 installs system-wide" {
	dest="$BATS_TEST_TMPDIR/dest"
	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 PNIX_FAKE_UID=0 DESTDIR="$dest" \
		bash -c "printf '2\n' | '$INSTALL' --no-configure"
	[ "$status" -eq 0 ]
	[ -L "$dest/usr/local/bin/pnix-list" ]
}

@test "installer: Enter keeps the user default" {
	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 bash -c "printf '\n' | '$INSTALL' --no-configure"
	[ "$status" -eq 0 ]
	[ -L "$HOME/.local/bin/pnix-list" ]
}

@test "installer: an invalid TTY choice falls back to user scope" {
	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 bash -c "printf '9\n' | '$INSTALL' --no-configure"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Invalid choice '9'"* ]]
	[ -L "$HOME/.local/bin/pnix-list" ]
}

@test "installer: PNIX_INSTALL_SCOPE selects the scope without prompting" {
	run env PNIX_INSTALL_SCOPE=user "$INSTALL" --no-configure
	[ "$status" -eq 0 ]
	[ -L "$HOME/.local/bin/pnix-list" ]
}

@test "installer: --user as root without SUDO_USER fails cleanly" {
	run env PNIX_FAKE_UID=0 "$INSTALL" --user --no-configure
	[ "$status" -ne 0 ]
	[[ "$output" == *"Cannot resolve a user home"* ]]
}

@test "installer: forwards --lang to the configuration step" {
	run "$INSTALL" --user --lang vi
	[ "$status" -eq 0 ]
	[ "$(pnix_config_get PNIX_LANG)" = "vi" ]
}

@test "installer: --no-configure leaves the local config untouched" {
	run "$INSTALL" --user --no-configure
	[ "$status" -eq 0 ]
	[ ! -f "$PNIX_ROOT/.pnix.local.config" ]
}

@test "installer: works when the vendor archives are missing" {
	rm -f "$PNIX_ROOT"/vendor/*-docs.zip
	run "$INSTALL" --user --no-configure
	[ "$status" -eq 0 ]
	[ -L "$HOME/.local/bin/pnix-list" ]
}

@test "uninstaller: --user removes the links and the PATH block" {
	printf 'alias ll=ls\n' >"$HOME/.bashrc"
	run "$INSTALL" --user --no-configure
	[ "$status" -eq 0 ]
	printf '#!/bin/sh\n' >"$HOME/.local/bin/other-tool"
	run "$UNINSTALL" --user
	[ "$status" -eq 0 ]
	[ ! -L "$HOME/.local/bin/pnix" ]
	for s in "${SCRIPTS[@]}"; do
		[ ! -L "$HOME/.local/bin/pnix-$s" ]
	done
	[ -f "$HOME/.local/bin/other-tool" ]
	grep -qx 'alias ll=ls' "$HOME/.bashrc"
	run grep -q '# >>> pnix path >>>' "$HOME/.bashrc"
	[ "$status" -ne 0 ]
}

@test "uninstaller: --no-rc keeps the PATH block" {
	printf 'alias ll=ls\n' >"$HOME/.bashrc"
	run "$INSTALL" --user --no-configure
	[ "$status" -eq 0 ]
	run "$UNINSTALL" --user --no-rc
	[ "$status" -eq 0 ]
	[ ! -L "$HOME/.local/bin/pnix-list" ]
	grep -qx '# >>> pnix path >>>' "$HOME/.bashrc"
}

@test "uninstaller: keeps foreign symlinks unless --force is given" {
	mkdir -p "$HOME/.local/bin"
	ln -s /bin/true "$HOME/.local/bin/pnix-list"
	run "$UNINSTALL" --user --no-rc
	[ "$status" -eq 0 ]
	[[ "$output" == *"Skipped"* ]]
	[ -L "$HOME/.local/bin/pnix-list" ]
	run "$UNINSTALL" --user --no-rc --force
	[ "$status" -eq 0 ]
	[ ! -L "$HOME/.local/bin/pnix-list" ]
}

@test "uninstaller: --system removes links in DESTDIR" {
	dest="$BATS_TEST_TMPDIR/dest"
	run env PNIX_FAKE_UID=0 DESTDIR="$dest" "$INSTALL" --system --no-configure
	[ "$status" -eq 0 ]
	run env PNIX_FAKE_UID=0 DESTDIR="$dest" "$UNINSTALL" --system
	[ "$status" -eq 0 ]
	[ ! -L "$dest/usr/local/bin/pnix-list" ]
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

@test "make install: a user install completes without the old vendor error" {
	run env PNIX_INSTALL_SCOPE=user PNIX_INSTALL_NO_CONFIGURE=1 make -C "$PNIX_ROOT" install
	[ "$status" -eq 0 ]
	[ -L "$HOME/.local/bin/pnix-list" ]
}

# Fake sudo: record the arguments, then run the command as "root" by setting
# PNIX_FAKE_UID. Keeps the suite from ever calling the real sudo.
make_fake_sudo() {
	local dir="$1"
	mkdir -p "$dir"
	cat >"$dir/sudo" <<'EOF'
#!/bin/sh
printf '%s\n' "$@" >"$PNIX_TEST_SUDO_ARGS"
PNIX_FAKE_UID=0 exec "$@"
EOF
	chmod +x "$dir/sudo"
}

make_fake_getent() {
	local dir="$1" home="$2"
	mkdir -p "$dir"
	{
		printf '#!/bin/sh\n'
		printf 'printf "tester:x:1000:1000::%%s:/bin/bash\\n" "%s"\n' "$home"
	} >"$dir/getent"
	chmod +x "$dir/getent"
}

list_links() {
	local dir="$1" f
	for f in "$dir"/*; do
		printf '%s -> %s\n' "$(basename "$f")" "$(readlink "$f")"
	done
}

@test "installer: the scope prompt spells out the Enter default" {
	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 bash -c "printf '1\n' | '$INSTALL' --no-configure"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Enter = user"* ]]
}

@test "installer: system scope elevates through sudo as a normal user" {
	dest="$BATS_TEST_TMPDIR/dest"
	fake="$BATS_TEST_TMPDIR/fakebin"
	make_fake_sudo "$fake"
	run env -u PNIX_INSTALL_NO_ELEVATE PATH="$fake:$PATH" \
		PNIX_TEST_SUDO_ARGS="$BATS_TEST_TMPDIR/sudo.args" \
		DESTDIR="$dest" bash -c "printf '2\n' | '$INSTALL' --no-configure"
	[ "$status" -eq 0 ]
	[ -L "$dest/usr/local/bin/pnix-list" ]
	grep -q -- '--system' "$BATS_TEST_TMPDIR/sudo.args"
	grep -q 'install.sh' "$BATS_TEST_TMPDIR/sudo.args"
}

@test "installer: sudo plus user scope installs into SUDO_USER's home" {
	fake="$BATS_TEST_TMPDIR/fakebin"
	make_fake_getent "$fake" "$HOME"
	printf 'alias ll=ls\n' >"$HOME/.bashrc"
	run env PNIX_FAKE_UID=0 SUDO_USER=tester PATH="$fake:$PATH" \
		"$INSTALL" --user --no-configure
	[ "$status" -eq 0 ]
	[ -L "$HOME/.local/bin/pnix-list" ]
	grep -qx '# >>> pnix path >>>' "$HOME/.bashrc"
}

@test "installer: sudo user scope and a normal user install the same layout" {
	normal="$BATS_TEST_TMPDIR/normal-home"
	sudo_home="$BATS_TEST_TMPDIR/sudo-home"
	mkdir -p "$normal" "$sudo_home"
	printf 'alias ll=ls\n' >"$normal/.bashrc"
	printf 'alias ll=ls\n' >"$sudo_home/.bashrc"
	run env HOME="$normal" "$INSTALL" --user --no-configure
	[ "$status" -eq 0 ]
	fake="$BATS_TEST_TMPDIR/fakebin"
	make_fake_getent "$fake" "$sudo_home"
	run env HOME="$sudo_home" PNIX_FAKE_UID=0 SUDO_USER=tester PATH="$fake:$PATH" \
		"$INSTALL" --user --no-configure
	[ "$status" -eq 0 ]
	diff <(list_links "$normal/.local/bin") <(list_links "$sudo_home/.local/bin")
	diff "$normal/.bashrc" "$sudo_home/.bashrc"
}

@test "uninstaller: system scope elevates through sudo as a normal user" {
	dest="$BATS_TEST_TMPDIR/dest"
	fake="$BATS_TEST_TMPDIR/fakebin"
	make_fake_sudo "$fake"
	env PNIX_FAKE_UID=0 DESTDIR="$dest" "$INSTALL" --system --no-configure
	[ -L "$dest/usr/local/bin/pnix-list" ]
	run env -u PNIX_INSTALL_NO_ELEVATE PATH="$fake:$PATH" \
		PNIX_TEST_SUDO_ARGS="$BATS_TEST_TMPDIR/sudo.args" \
		DESTDIR="$dest" "$UNINSTALL" --system
	[ "$status" -eq 0 ]
	[ ! -L "$dest/usr/local/bin/pnix-list" ]
	grep -q 'uninstall.sh' "$BATS_TEST_TMPDIR/sudo.args"
}
