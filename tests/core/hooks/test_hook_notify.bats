#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# CONFIG_PATHS/NOTES summary and the remove-to-trash prompt.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/notify.sh
	source "$PNIX_ROOT/utils/notify.sh"
	export PNIX_UI=plain
	export HOME="$BATS_TEST_TMPDIR/home"
	export XDG_DATA_HOME="$HOME/.local/share"
	mkdir -p "$HOME/.config/foo"
	printf 'data\n' >"$HOME/.config/foo/file"
	unset PNIX_NO_PROMPT
	unset PNIX_ASSUME_TTY
}

teardown() {
	pnix_test_assert_clean_repo
}

make_conf() {
	local path="$1" extra="${2:-}"
	mkdir -p "$(dirname "$path")"
	cat >"$path" <<EOF
NAME=myapp
VERSION="1.0"
DESC="test profile"
DEPS=""
TAGS="pnix"
$extra
EOF
}

make_remove_profile() {
	local extra="${1:-}"
	mkdir -p "$PNIX_ROOT/cached_profiles/void/myapp"
	make_conf "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf" "$extra"
	ln -s "../../cached_profiles/void/myapp" "$PNIX_ROOT/profiles/void/myapp"
	export MOCK_PKG_INSTALLED=1
}

@test "hook notify: install prints the summary" {
	make_conf "$WORK/myapp.conf" $'CONFIG_PATHS="~/.config/foo"\nNOTES="Hello notes"'
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[[ "$output" == *"[OK] Installed pnix-deadbeef00-myapp"* ]]
	[[ "$output" == *"$HOME/.config/foo"* ]]
	[[ "$output" == *"Hello notes"* ]]
}

@test "hook notify: no fields means no summary block" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[[ "$output" != *"Configuration files:"* ]]
}

@test "hook notify: summary expands the home directory" {
	make_conf "$WORK/myapp.conf" 'CONFIG_PATHS="~/.config/foo"'
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[[ "$output" == *"$HOME/.config/foo"* ]]
	[[ "$output" != *"~/.config/foo"* ]]
}

@test "hook notify: list details shows config paths and notes" {
	make_conf "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf" \
		$'CONFIG_PATHS="~/.config/foo"\nNOTES="Hello notes"'
	run "$PNIX_ROOT/bin/pnix-list.sh" --details myapp
	[ "$status" -eq 0 ]
	[[ "$output" == *"Configuration files:"* ]]
	[[ "$output" == *"$HOME/.config/foo"* ]]
	[[ "$output" == *"Hello notes"* ]]
}

@test "hook notify: remove prompts and moves the path to the trash" {
	make_remove_profile 'CONFIG_PATHS="~/.config/foo"'
	export PNIX_TRASH_BIN=none
	export PNIX_ASSUME_TTY=1
	run bash -c "printf 'y\nn\n' | '$PNIX_ROOT/bin/pnix-remove.sh' myapp"
	[ "$status" -eq 0 ]
	[ ! -e "$HOME/.config/foo" ]
	[ -e "$XDG_DATA_HOME/Trash/files/foo" ]
}

@test "hook notify: REMOVE_CONFIG_PROMPT=false skips the prompt" {
	make_remove_profile $'CONFIG_PATHS="~/.config/foo"\nREMOVE_CONFIG_PROMPT=false'
	export PNIX_ASSUME_TTY=1
	run bash -c "printf 'n\n' | '$PNIX_ROOT/bin/pnix-remove.sh' myapp"
	[ "$status" -eq 0 ]
	[ -e "$HOME/.config/foo" ]
}

@test "hook notify: non-interactive remove never moves config" {
	make_remove_profile 'CONFIG_PATHS="~/.config/foo"'
	export PNIX_NO_PROMPT=1
	run "$PNIX_ROOT/bin/pnix-remove.sh" myapp
	[ "$status" -eq 0 ]
	[ -e "$HOME/.config/foo" ]
}

@test "hook notify: --no-hooks never moves config" {
	make_remove_profile 'CONFIG_PATHS="~/.config/foo"'
	export PNIX_ASSUME_TTY=1
	run bash -c "printf 'y\nn\n' | '$PNIX_ROOT/bin/pnix-remove.sh' --no-hooks myapp"
	[ "$status" -eq 0 ]
	[ -e "$HOME/.config/foo" ]
}

@test "hook notify: answering no keeps the config" {
	make_remove_profile 'CONFIG_PATHS="~/.config/foo"'
	export PNIX_ASSUME_TTY=1
	run bash -c "printf 'n\nn\n' | '$PNIX_ROOT/bin/pnix-remove.sh' myapp"
	[ "$status" -eq 0 ]
	[ -e "$HOME/.config/foo" ]
}

@test "hook notify: PNIX_TRASH_BIN is used when set" {
	make_remove_profile 'CONFIG_PATHS="~/.config/foo"'
	local stub="$BATS_TEST_TMPDIR/trash-stub"
	cat >"$stub" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_TRASH_LOG:-/dev/null}"
EOF
	chmod +x "$stub"
	export PNIX_TRASH_BIN="$stub"
	export MOCK_TRASH_LOG="$BATS_TEST_TMPDIR/trash.log"
	export PNIX_ASSUME_TTY=1
	run bash -c "printf 'y\nn\n' | '$PNIX_ROOT/bin/pnix-remove.sh' myapp"
	[ "$status" -eq 0 ]
	grep -q "$HOME/.config/foo" "$MOCK_TRASH_LOG"
}

@test "hook notify: fallback writes a .trashinfo file" {
	make_remove_profile 'CONFIG_PATHS="~/.config/foo"'
	export PNIX_TRASH_BIN=none
	export PNIX_ASSUME_TTY=1
	run bash -c "printf 'y\nn\n' | '$PNIX_ROOT/bin/pnix-remove.sh' myapp"
	[ "$status" -eq 0 ]
	local info="$XDG_DATA_HOME/Trash/info/foo.trashinfo"
	[ -f "$info" ]
	grep -q '^\[Trash Info\]$' "$info"
	grep -q '^Path=' "$info"
	grep -q '^DeletionDate=' "$info"
}

@test "hook notify: a name collision gets a suffix" {
	make_remove_profile 'CONFIG_PATHS="~/.config/foo"'
	mkdir -p "$XDG_DATA_HOME/Trash/files"
	touch "$XDG_DATA_HOME/Trash/files/foo"
	export PNIX_TRASH_BIN=none
	export PNIX_ASSUME_TTY=1
	run bash -c "printf 'y\nn\n' | '$PNIX_ROOT/bin/pnix-remove.sh' myapp"
	[ "$status" -eq 0 ]
	[ -e "$XDG_DATA_HOME/Trash/files/foo.1" ]
}

@test "hook notify: path validation rejects unsafe entries" {
	run pnix_config_path_ok "/"
	[ "$status" -eq 1 ]
	run pnix_config_path_ok "$HOME"
	[ "$status" -eq 1 ]
	run pnix_config_path_ok "$HOME/../etc"
	[ "$status" -eq 1 ]
	run pnix_config_path_ok "$HOME/.config/*"
	[ "$status" -eq 1 ]
	run pnix_config_path_ok "/etc/foo"
	[ "$status" -eq 1 ]
	ln -s "$HOME/.config/foo" "$HOME/link"
	run pnix_config_path_ok "$HOME/link"
	[ "$status" -eq 1 ]
	run pnix_config_path_ok "$HOME/.config/foo"
	[ "$status" -eq 0 ]
}

@test "hook notify: a path with spaces is moved" {
	mkdir -p "$HOME/.config/my app"
	printf 'data\n' >"$HOME/.config/my app/file"
	make_remove_profile 'CONFIG_PATHS="~/.config/my app"'
	export PNIX_TRASH_BIN=none
	export PNIX_ASSUME_TTY=1
	run bash -c "printf 'y\nn\n' | '$PNIX_ROOT/bin/pnix-remove.sh' myapp"
	[ "$status" -eq 0 ]
	[ -e "$XDG_DATA_HOME/Trash/files/my app" ]
}

@test "hook notify: trash failure warns but remove succeeds" {
	make_remove_profile 'CONFIG_PATHS="~/.config/foo"'
	local stub="$BATS_TEST_TMPDIR/trash-fail"
	printf '#!/usr/bin/env bash\nexit 1\n' >"$stub"
	chmod +x "$stub"
	export PNIX_TRASH_BIN="$stub"
	export PNIX_ASSUME_TTY=1
	run bash -c "printf 'y\nn\n' | '$PNIX_ROOT/bin/pnix-remove.sh' myapp"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Could not move"* ]]
}

@test "hook notify: gc never touches config paths" {
	make_conf "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf" \
		'CONFIG_PATHS="~/.config/foo"'
	run "$PNIX_ROOT/bin/pnix-gc.sh" -y
	[ "$status" -eq 0 ]
	[ -e "$HOME/.config/foo" ]
}

@test "hook notify: sourcing conf does not expand tilde but expands \$HOME" {
	local conf_tilde="$WORK/tilde.conf"
	local conf_home="$WORK/home.conf"
	make_conf "$conf_tilde" 'CONFIG_PATHS="~/.config/foo"'
	make_conf "$conf_home" 'CONFIG_PATHS="$HOME/.config/foo"'

	# Sourcing a quoted tilde leaves it literal, so [ -e "$CONFIG_PATHS" ] fails.
	run bash -c 'source "$1"; [ -e "$CONFIG_PATHS" ]' _ "$conf_tilde"
	[ "$status" -ne 0 ]

	# Sourcing $HOME expands it, so [ -e "$CONFIG_PATHS" ] succeeds.
	run bash -c 'source "$1"; [ -e "$CONFIG_PATHS" ]' _ "$conf_home"
	[ "$status" -eq 0 ]
}
