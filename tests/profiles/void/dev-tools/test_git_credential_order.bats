#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# dev-tools hook: git credential order, shell aliases and assume flags.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export HOME="$BATS_TEST_TMPDIR/home"
	export XDG_CONFIG_HOME="$HOME/.config"
	export GIT_CONFIG_NOSYSTEM=1
	unset GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM
	mkdir -p "$HOME" "$XDG_CONFIG_HOME"
	export PNIX_UI=plain
	unset PNIX_NO_PROMPT PNIX_ASSUME_YES PNIX_ASSUME_NO
	export PKG_NAME=test
	export PNIX_CONF_FILE="$PROFILES_ROOT/cached_profiles/void/dev-tools/dev-tools.conf"
	export PNIX_PROFILE_DIR="$PROFILES_ROOT/cached_profiles/void/dev-tools"
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/hook.sh
	source "$PNIX_ROOT/utils/hook.sh"
	# shellcheck source=/dev/null
	source "$PNIX_PROFILE_DIR/dev-tools-hooks.sh"
}

teardown() {
	pnix_test_assert_clean_repo
}

reset_git_config() {
	rm -f "$XDG_CONFIG_HOME/git/config" "$HOME/.gitconfig"
	mkdir -p "$XDG_CONFIG_HOME/git"
}

set_helpers() {
	local value
	reset_git_config
	for value in "$@"; do
		git config --global --add credential.helper "$value"
	done
}

helpers() {
	git config --global --get-all credential.helper || true
}

make_conf() {
	local path="$1"
	mkdir -p "$(dirname "$path")"
	cat >"$path" <<EOF
NAME=myapp
VERSION="1.0"
DESC="test profile"
DEPS=""
TAGS="pnix"
EOF
}

make_hooks() {
	local path="$1" body="$2"
	printf '%s\n' "$body" >"$path"
}

install() {
	run "$PNIX_ROOT/bin/pnix-install.sh" "$@"
}

@test "git credential: assume helpers read the frontend flags" {
	run pnix_hook_assume_yes
	[ "$status" -eq 1 ]
	run pnix_hook_assume_no
	[ "$status" -eq 1 ]

	PNIX_ASSUME_YES=1
	run pnix_hook_assume_yes
	[ "$status" -eq 0 ]
	run pnix_hook_assume_no
	[ "$status" -eq 1 ]

	PNIX_ASSUME_YES=0
	PNIX_ASSUME_NO=1
	run pnix_hook_assume_yes
	[ "$status" -eq 1 ]
	run pnix_hook_assume_no
	[ "$status" -eq 0 ]
}

@test "git credential: assume-no wins over assume-yes in confirm" {
	PNIX_ASSUME_YES=1
	run pnix_hook_confirm "Continue?"
	[ "$status" -eq 0 ]

	PNIX_ASSUME_YES=0
	PNIX_ASSUME_NO=1
	run pnix_hook_confirm --default yes "Continue?"
	[ "$status" -eq 1 ]

	PNIX_ASSUME_YES=1
	PNIX_ASSUME_NO=1
	run pnix_hook_confirm --default yes "Continue?"
	[ "$status" -eq 1 ]
}

@test "git credential: adds missing helpers" {
	set_helpers
	PNIX_ASSUME_YES=1
	run dev_tools_git_credential_configure
	[ "$status" -eq 0 ]
	[ "$(helpers)" = $'libsecret\noauth' ]
}

@test "git credential: keeps store after oauth" {
	set_helpers store
	PNIX_ASSUME_YES=1
	run dev_tools_git_credential_configure
	[ "$status" -eq 0 ]
	[ "$(helpers)" = $'libsecret\noauth\nstore' ]
}

@test "git credential: reorders existing helpers with -y" {
	set_helpers oauth libsecret
	PNIX_ASSUME_YES=1
	run dev_tools_git_credential_configure
	[ "$status" -eq 0 ]
	[ "$(helpers)" = $'libsecret\noauth' ]
}

@test "git credential: preserves unknown helper slots" {
	set_helpers oauth cache libsecret store
	PNIX_ASSUME_YES=1
	run dev_tools_git_credential_configure
	[ "$status" -eq 0 ]
	[ "$(helpers)" = $'libsecret\ncache\noauth\nstore' ]
}

@test "git credential: removes duplicate managed helpers when reordering" {
	set_helpers libsecret libsecret oauth
	PNIX_ASSUME_YES=1
	run dev_tools_git_credential_configure
	[ "$status" -eq 0 ]
	[ "$(helpers)" = $'libsecret\noauth' ]
}

@test "git credential: assume-no only adds missing helpers" {
	set_helpers oauth libsecret
	PNIX_ASSUME_NO=1
	run dev_tools_git_credential_configure
	[ "$status" -eq 0 ]
	[ "$(helpers)" = $'oauth\nlibsecret' ]
}

@test "git credential: non-interactive runs keep the current order" {
	set_helpers oauth libsecret
	PNIX_NO_PROMPT=1
	run dev_tools_git_credential_configure
	[ "$status" -eq 0 ]
	[ "$(helpers)" = $'oauth\nlibsecret' ]
}

@test "git credential: empty helper is left untouched" {
	set_helpers "" oauth libsecret
	PNIX_ASSUME_YES=1
	run dev_tools_git_credential_configure
	[ "$status" -eq 0 ]
	run bash -c 'git config --global --get-all credential.helper | wc -l'
	[ "$output" -eq 3 ]
	run bash -c 'git config --global --get-all credential.helper | sed -n "1p"'
	[ -z "$output" ]
	run bash -c 'git config --global --get-all credential.helper | sed -n "2p"'
	[ "$output" = "oauth" ]
}

@test "git credential: multi-line helper is preserved" {
	reset_git_config
	git config --global --add credential.helper $'!f() {\n  echo token\n}\nf'
	PNIX_ASSUME_YES=1
	run dev_tools_git_credential_configure
	[ "$status" -eq 0 ]
	run git config --global --get-all credential.helper
	[[ "$output" == *"echo token"* ]]
	[[ "$output" == *"libsecret"* ]]
	[[ "$output" == *"oauth"* ]]
}

@test "git credential: remove keeps store and unknown helpers" {
	set_helpers libsecret oauth store cache
	dev_tools_git_credential_remove
	[ "$(helpers)" = $'store\ncache' ]
}

@test "alias: adds npm -> pnpm to existing rc files" {
	printf 'alias ll="ls -l"\n' >"$HOME/.bashrc"
	printf 'alias gs="git status"\n' >"$HOME/.zshrc"
	dev_tools_write_npm_alias_blocks
	[ "$(grep -c '^# >>> pnpm npm alias >>>$' "$HOME/.bashrc")" -eq 1 ]
	[ "$(grep -c '^# >>> pnpm npm alias >>>$' "$HOME/.zshrc")" -eq 1 ]
	run grep -q "^alias npm='pnpm'$" "$HOME/.bashrc"
	[ "$status" -eq 0 ]
}

@test "alias: does not create missing rc files" {
	rm -f "$HOME/.bashrc" "$HOME/.zshrc"
	dev_tools_write_npm_alias_blocks
	[ ! -e "$HOME/.bashrc" ]
	[ ! -e "$HOME/.zshrc" ]
}

@test "alias: is idempotent" {
	printf 'alias ll="ls -l"\n' >"$HOME/.bashrc"
	dev_tools_write_npm_alias_blocks
	dev_tools_write_npm_alias_blocks
	[ "$(grep -c '^# >>> pnpm npm alias >>>$' "$HOME/.bashrc")" -eq 1 ]
}

@test "alias: warns but wins over an existing npm alias" {
	printf "alias npm='npm'\n" >"$HOME/.bashrc"
	run dev_tools_write_npm_alias_blocks
	[ "$status" -eq 0 ]
	local old_line new_line
	old_line="$(grep -n "alias npm='npm'" "$HOME/.bashrc" | cut -d: -f1)"
	new_line="$(grep -n "alias npm='pnpm'" "$HOME/.bashrc" | cut -d: -f1)"
	[ -n "$old_line" ]
	[ -n "$new_line" ]
	[ "$old_line" -lt "$new_line" ]
}

@test "alias: post_remove removes the block from both files" {
	dev_tools_remove_pnpm_tools() { :; }
	dev_tools_remove_cargo_tools() { :; }
	dev_tools_git_credential_remove() { :; }
	dev_tools_remove_bashrc_blocks() { :; }
	printf 'alias ll="ls -l"\n' >"$HOME/.bashrc"
	printf 'alias gs="git status"\n' >"$HOME/.zshrc"
	dev_tools_write_npm_alias_blocks
	post_remove >/dev/null
	run grep -q 'pnpm npm alias' "$HOME/.bashrc"
	[ "$status" -eq 1 ]
	run grep -q 'pnpm npm alias' "$HOME/.zshrc"
	[ "$status" -eq 1 ]
	run grep -q 'alias ll=' "$HOME/.bashrc"
	[ "$status" -eq 0 ]
}

@test "hook: post_install and post_upgrade use the same call order" {
	local calls="$BATS_TEST_TMPDIR/calls"
	dev_tools_update_uv_shell() { echo uv >>"$calls"; }
	dev_tools_git_credential_configure() { echo git >>"$calls"; }
	dev_tools_install_pnpm_tools() { echo pnpm-install >>"$calls"; }
	dev_tools_install_cargo_tools() { echo cargo-install >>"$calls"; }
	dev_tools_write_pnpm_bashrc() { echo pnpm-bashrc >>"$calls"; }
	dev_tools_write_cargo_bashrc() { echo cargo-bashrc >>"$calls"; }
	dev_tools_write_npm_alias_blocks() { echo npm-alias >>"$calls"; }

	: >"$calls"
	post_install >/dev/null
	cp "$calls" "$BATS_TEST_TMPDIR/calls.install"
	: >"$calls"
	post_upgrade >/dev/null
	diff -u "$BATS_TEST_TMPDIR/calls.install" "$calls"
}

@test "hook: post_remove calls the remove helpers in order" {
	local calls="$BATS_TEST_TMPDIR/calls"
	dev_tools_remove_pnpm_tools() { echo pnpm-remove >>"$calls"; }
	dev_tools_remove_cargo_tools() { echo cargo-remove >>"$calls"; }
	dev_tools_git_credential_remove() { echo git-remove >>"$calls"; }
	dev_tools_remove_bashrc_blocks() { echo bashrc-remove >>"$calls"; }
	dev_tools_remove_npm_alias_blocks() { echo alias-remove >>"$calls"; }

	: >"$calls"
	post_remove >/dev/null
	[ "$(cat "$calls")" = $'pnpm-remove\ncargo-remove\ngit-remove\nbashrc-remove\nalias-remove' ]
}

@test "install: exports assume flags to hooks" {
	make_conf "$WORK/myapp.conf"
	make_hooks "$WORK/myapp-hooks.sh" \
		'post_install() { printf "%s|%s\n" "${PNIX_ASSUME_YES:-unset}" "${PNIX_ASSUME_NO:-unset}" > "$BATS_TEST_TMPDIR/assume"; }'
	install -y "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ "$(cat "$BATS_TEST_TMPDIR/assume")" = "1|0" ]

	rm -f "$BATS_TEST_TMPDIR/assume"
	install --assume-no "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ "$(cat "$BATS_TEST_TMPDIR/assume")" = "0|1" ]
}

@test "install: assume-no wins when both flags are present" {
	make_conf "$WORK/myapp.conf"
	make_hooks "$WORK/myapp-hooks.sh" \
		'post_install() { if pnix_hook_confirm --default yes "Continue?"; then answer=yes; else answer=no; fi; printf "%s|%s|%s\n" "${PNIX_ASSUME_YES:-unset}" "${PNIX_ASSUME_NO:-unset}" "$answer" > "$BATS_TEST_TMPDIR/assume"; }'
	install -y --assume-no "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ "$(cat "$BATS_TEST_TMPDIR/assume")" = "1|1|no" ]
}
