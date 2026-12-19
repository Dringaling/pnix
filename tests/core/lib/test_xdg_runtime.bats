#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Module 123: XDG runtime paths, PNIX_TOKEN_CREATED, symlinked local/, and
# user-only install (--copy / --link / --local-dir / in-place).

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
	export PNIX_DISTRO=void
	export PNIX_UI=plain
	export PNIX_NO_PROMPT=1
	unset PNIX_TOKEN PNIX_STATE_DIR PNIX_STATE_FILE PNIX_CONFIG_FILE PNIX_LOCAL_PROFILES_ROOT
	unset XDG_DATA_HOME XDG_CONFIG_HOME XDG_STATE_HOME XDG_CACHE_HOME
	cp "$REAL_ROOT/install.sh" "$REAL_ROOT/uninstall.sh" "$PNIX_ROOT/"
	cp "$REAL_ROOT/.pnix.config" "$PNIX_ROOT/" 2>/dev/null || true
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
}

teardown() {
	chmod -R u+w "$BATS_TEST_TMPDIR" 2>/dev/null || true
	pnix_test_assert_clean_repo
}

@test "xdg: default paths resolve under ~/.local/state, ~/.config/pnix/{config,local}" {
	[ "$(pnix_state_dir)" = "$HOME/.local/state/pnix" ]
	[ "$(pnix_config_file)" = "$HOME/.config/pnix/config" ]
	[ "$(pnix_local_profiles_root)" = "$HOME/.config/pnix/local" ]
}

@test "xdg: XDG_STATE_HOME and XDG_CONFIG_HOME overrides are honoured" {
	export XDG_STATE_HOME="$BATS_TEST_TMPDIR/xdg-state"
	export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/xdg-config"
	[ "$(pnix_state_dir)" = "$BATS_TEST_TMPDIR/xdg-state/pnix" ]
	[ "$(pnix_config_file)" = "$BATS_TEST_TMPDIR/xdg-config/pnix/config" ]
	[ "$(pnix_local_profiles_root)" = "$BATS_TEST_TMPDIR/xdg-config/pnix/local" ]
}

@test "xdg: PNIX_* env overrides win over XDG_* variables" {
	export XDG_STATE_HOME="$BATS_TEST_TMPDIR/xdg-state"
	export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/xdg-config"
	export PNIX_STATE_DIR="$BATS_TEST_TMPDIR/custom-state"
	export PNIX_CONFIG_FILE="$BATS_TEST_TMPDIR/custom.conf"
	export PNIX_LOCAL_PROFILES_ROOT="$BATS_TEST_TMPDIR/custom-local"
	[ "$(pnix_state_dir)" = "$BATS_TEST_TMPDIR/custom-state" ]
	[ "$(pnix_config_file)" = "$BATS_TEST_TMPDIR/custom.conf" ]
	[ "$(pnix_local_profiles_root)" = "$BATS_TEST_TMPDIR/custom-local" ]
}

@test "xdg: relative or traversal PNIX_CONFIG_FILE is rejected" {
	export PNIX_CONFIG_FILE="relative/config"
	run pnix_config_file
	[ "$status" -ne 0 ]
	export PNIX_CONFIG_FILE="/tmp/../etc/pnix.conf"
	run pnix_config_file
	[ "$status" -ne 0 ]
}

@test "xdg: pnix_config_ensure copies read-only template into writable user config" {
	chmod 0444 "$PNIX_ROOT/.pnix.config"
	run pnix_config_ensure
	[ "$status" -eq 0 ]
	[ -f "$HOME/.config/pnix/config" ]
	[ -w "$HOME/.config/pnix/config" ]
	[ ! -e "$PNIX_ROOT/.pnix.local.config" ]
}

@test "xdg: pnix_token_ensure writes PNIX_TOKEN_CREATED and records preserve it" {
	export PNIX_BUILD_EPOCH=1700000000
	token="$(pnix_token_ensure)"
	[ "${#token}" -eq 10 ]
	created="$(pnix_token_created)"
	[ "$created" = "2023-11-14T22:13:20Z" ]
	pnix_record_set "pnix-${token}-demo" "abc123" "1.0.1700000000_1"
	pnix_record_del "pnix-${token}-demo"
	[ "$(pnix_token)" = "$token" ]
	[ "$(pnix_token_created)" = "2023-11-14T22:13:20Z" ]
}

@test "xdg: symlinked ~/.config/pnix/local works with pnix_profile_is_local, pnix_profile_link, and contribute validation" {
	local ext_local="$BATS_TEST_TMPDIR/my-local"
	local upstream="$BATS_TEST_TMPDIR/upstream-profiles"
	mkdir -p "$HOME/.config/pnix" \
		"$ext_local/cached_profiles/void/myprof" \
		"$ext_local/profiles/void" \
		"$upstream/cached_profiles/void/upprof"
	ln -s "$ext_local" "$HOME/.config/pnix/local"
	cat >"$ext_local/cached_profiles/void/myprof/myprof.conf" <<'EOF'
NAME="myprof"
VERSION="1.0"
DEPS="git"
TAGS="pkg"
EOF
	cat >"$upstream/cached_profiles/void/upprof/upprof.conf" <<'EOF'
NAME="upprof"
VERSION="1.0"
DEPS="curl"
TAGS="pkg"
EOF
	export PNIX_PROFILES_ROOT="$upstream"

	local resolved
	resolved="$(pnix_resolve_conf myprof)"
	pnix_profile_is_local "$resolved"
	pnix_profile_link myprof
	pnix_profile_link upprof
	[ -L "$HOME/.config/pnix/local/profiles/void/myprof" ]
	[ -e "$HOME/.config/pnix/local/profiles/void/myprof/myprof.conf" ]
	[ -L "$HOME/.config/pnix/local/profiles/void/upprof" ]
	[ -e "$HOME/.config/pnix/local/profiles/void/upprof/upprof.conf" ]

	# shellcheck source=../utils/contribute.sh
	source "$PNIX_ROOT/utils/contribute.sh"
	pnix_contribute_validate_profile "$HOME/.config/pnix/local/cached_profiles/void/myprof"
}

@test "xdg: install.sh --copy excludes .git/.pnix.state/local and keeps files user-writable" {
	local src_repo="$BATS_TEST_TMPDIR/src-repo"
	mkdir -p "$src_repo/pnix-cores/.git" "$src_repo/pnix-cores/local" \
		"$src_repo/pnix-profiles/.git" "$src_repo/pnix-profiles/cached_profiles/void/demo" \
		"$src_repo/pnix-profiles/local/cached_profiles/void/secret"
	cp -a "$PNIX_ROOT/." "$src_repo/pnix-cores/"
	printf 'secret-state\n' >"$src_repo/pnix-cores/.pnix.state"
	printf 'PNIX_LANG=en\n' >"$src_repo/pnix-cores/.pnix.local.config"
	printf 'NAME="demo"\n' >"$src_repo/pnix-profiles/cached_profiles/void/demo/demo.conf"
	printf 'NAME="secret"\n' >"$src_repo/pnix-profiles/local/cached_profiles/void/secret/secret.conf"

	run env -u PNIX_PROFILES_ROOT bash "$src_repo/pnix-cores/install.sh" --copy --no-rc --no-configure --no-fonts --no-prompt
	[ "$status" -eq 0 ]
	[ -d "$HOME/.local/share/pnix/cores" ]
	[ -d "$HOME/.local/share/pnix/pnix-profiles/cached_profiles/void/demo" ]
	[ ! -e "$HOME/.local/share/pnix/cores/.git" ]
	[ ! -e "$HOME/.local/share/pnix/cores/.pnix.state" ]
	[ ! -e "$HOME/.local/share/pnix/cores/.pnix.local.config" ]
	[ ! -e "$HOME/.local/share/pnix/pnix-profiles/.git" ]
	[ ! -e "$HOME/.local/share/pnix/pnix-profiles/local" ]
	[ -w "$HOME/.local/share/pnix/cores/utils/common.sh" ]
	[[ "$output" == *"App:"* ]]
	[[ "$output" == *"Config:"* ]]
	[[ "$output" == *"Local:"* ]]
	[[ "$output" == *"State:"* ]]
}

@test "xdg: install.sh --local-dir creates symlink at ~/.config/pnix/local" {
	local custom_local="$BATS_TEST_TMPDIR/custom-local"
	run bash "$PNIX_ROOT/install.sh" --copy --local-dir "$custom_local" --no-rc --no-configure --no-fonts --no-prompt
	[ "$status" -eq 0 ]
	[ -L "$HOME/.config/pnix/local" ]
	[ "$(readlink -f "$HOME/.config/pnix/local")" = "$(readlink -f "$custom_local")" ]
	[ -d "$custom_local/profiles" ]
	[ -d "$custom_local/cached_profiles" ]
}

@test "xdg: install.sh running in-place from ~/.local/share/pnix/cores succeeds without self-clobber" {
	local install_root="$HOME/.local/share/pnix"
	mkdir -p "$install_root/cores"
	cp -a "$PNIX_ROOT/." "$install_root/cores/"
	run env PNIX_INSTALL_ROOT="$install_root" bash "$install_root/cores/install.sh" --no-rc --no-configure --no-fonts --no-prompt
	[ "$status" -eq 0 ]
	[ -x "$install_root/cores/bin/pnix.sh" ]
	[ -L "$HOME/.local/bin/pnix" ]
}

@test "xdg: pnix-update on source-copy install prints clear guidance" {
	local copy_dir="$BATS_TEST_TMPDIR/source-copy"
	mkdir -p "$copy_dir"
	cp -a "$PNIX_ROOT/." "$copy_dir/"
	rm -rf "$copy_dir/.git" "$copy_dir/MANIFEST"
	run bash "$copy_dir/bin/pnix-update.sh" --no-profiles
	[ "$status" -eq 1 ]
	[[ "$output" == *"install.sh --copy"* ]]
}

@test "xdg: uninstall.sh after --link only unlinks symlinks and preserves git repo" {
	local src_repo="$BATS_TEST_TMPDIR/git-src"
	mkdir -p "$src_repo/pnix-cores" "$src_repo/pnix-profiles/cached_profiles/void"
	cp -a "$PNIX_ROOT/." "$src_repo/pnix-cores/"
	printf 'marker\n' >"$src_repo/pnix-cores/KEEP_ME"
	printf 'marker\n' >"$src_repo/pnix-profiles/KEEP_ME"

	bash "$src_repo/pnix-cores/install.sh" --link --no-rc --no-configure --no-fonts --no-prompt >/dev/null
	[ -L "$HOME/.local/share/pnix/cores" ]
	[ -L "$HOME/.local/share/pnix/pnix-profiles" ]

	run bash "$src_repo/pnix-cores/uninstall.sh" --no-rc
	[ "$status" -eq 0 ]
	[ ! -L "$HOME/.local/share/pnix/cores" ]
	[ ! -L "$HOME/.local/share/pnix/pnix-profiles" ]
	[ -f "$src_repo/pnix-cores/KEEP_ME" ]
	[ -f "$src_repo/pnix-profiles/KEEP_ME" ]
}
