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
	mkdir -p "$HOME"
	export PNIX_UI=plain
	export PNIX_NO_PROMPT=1
	export PNIX_DISTRO=void
	export PNIX_BACKEND=xbps
	export MOCK_PKG_INSTALLED=1
	unset PNIX_STATE_FILE
	export PNIX_STATE_DIR="$BATS_TEST_TMPDIR/state"
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/snapshot.sh
	source "$PNIX_ROOT/utils/snapshot.sh"
}

teardown() {
	chmod -R u+w "$PNIX_STATE_DIR" 2>/dev/null || true
	pnix_test_assert_clean_repo
}

make_profile() {
	local name="$1" extra="${2:-}"
	local dir="$PNIX_ROOT/cached_profiles/void/$name"
	mkdir -p "$dir"
	cat >"$dir/$name.conf" <<EOF
NAME="$name"
VERSION="1.0_1"
DESC="Test profile"
DEPS=""
$extra
TAGS="pkg"
EOF
	printf 'post_install() { :; }\n' >"$dir/$name-hooks.sh"
	printf '%s\n' "$dir/$name.conf"
}

install_profile() {
	run "$PNIX_ROOT/bin/pnix-install.sh" "$@"
}

make_snapshot() {
	local conf="$1" name="$2"
	pnix_snapshot_write "$conf" "pnix-deadbeef00-$name" deadbeef00 0
	pnix_snapshot_commit "$name"
}

@test "prune: a path removed from OWNED_PATHS is deleted" {
	mkdir -p "$HOME/.local/bin"
	printf 'a\n' >"$HOME/.local/bin/a"
	printf 'b\n' >"$HOME/.local/bin/b"
	make_profile myapp 'OWNED_PATHS="
~/.local/bin/a
~/.local/bin/b
"' >/dev/null
	install_profile myapp
	[ "$status" -eq 0 ]
	make_profile myapp 'OWNED_PATHS="~/.local/bin/a"' >/dev/null
	install_profile myapp
	[ "$status" -eq 0 ]
	[ -f "$HOME/.local/bin/a" ]
	[ ! -e "$HOME/.local/bin/b" ]
	[[ "$output" == *"Pruned"* ]]
}

@test "prune: a path moved to CONFIG_PATHS is kept" {
	mkdir -p "$HOME/.config/app"
	printf 'x\n' >"$HOME/.config/app/foo"
	make_profile myapp 'OWNED_PATHS="~/.config/app/foo"' >/dev/null
	install_profile myapp
	[ "$status" -eq 0 ]
	make_profile myapp 'CONFIG_PATHS="~/.config/app/foo"' >/dev/null
	install_profile myapp
	[ "$status" -eq 0 ]
	[ -f "$HOME/.config/app/foo" ]
}

@test "prune: a path owned by another snapshot is kept" {
	mkdir -p "$HOME/.local/bin"
	printf 'x\n' >"$HOME/.local/bin/shared"
	make_profile myapp 'OWNED_PATHS="~/.local/bin/shared"' >/dev/null
	install_profile myapp
	[ "$status" -eq 0 ]
	other="$(make_profile otherapp 'OWNED_PATHS="~/.local/bin/shared"')"
	make_snapshot "$other" otherapp
	make_profile myapp >/dev/null
	install_profile myapp
	[ "$status" -eq 0 ]
	[ -f "$HOME/.local/bin/shared" ]
}

@test "prune: duplicate OWNED_PATHS refuses the install" {
	other="$(make_profile otherapp 'OWNED_PATHS="~/.local/bin/shared"')"
	make_snapshot "$other" otherapp
	make_profile myapp 'OWNED_PATHS="~/.local/bin/shared"' >/dev/null
	install_profile myapp
	[ "$status" -ne 0 ]
	[[ "$output" == *"another snapshot"* ]]
}

@test "prune: hook sees old/new directories and runs before post_upgrade" {
	dir="$PNIX_ROOT/cached_profiles/void/myapp"
	mkdir -p "$dir"
	cat >"$dir/myapp.conf" <<'EOF'
NAME="myapp"
VERSION="1.0_1"
DESC="Test profile"
DEPS=""
TAGS="pkg"
EOF
	cat >"$dir/myapp-hooks.sh" <<EOF
prune() { printf 'prune|%s|%s|%s\\n' "\$PNIX_HOOK_PHASE" "\$PNIX_OLD_PROFILE_DIR" "\$PNIX_NEW_PROFILE_DIR" >> "\$BATS_TEST_TMPDIR/prune.log"; }
post_upgrade() { printf 'post\\n' >> "\$BATS_TEST_TMPDIR/prune.log"; }
EOF
	install_profile myapp
	[ "$status" -eq 0 ]
	: >"$BATS_TEST_TMPDIR/prune.log"
	printf '\n# v2\n' >>"$dir/myapp.conf"
	install_profile myapp
	[ "$status" -eq 0 ]
	grep -q '^prune|prune|.*installed/myapp|.*staging/myapp$' "$BATS_TEST_TMPDIR/prune.log"
	[ "$(sed -n '1p' "$BATS_TEST_TMPDIR/prune.log" | cut -d'|' -f1)" = "prune" ]
	[ "$(sed -n '2p' "$BATS_TEST_TMPDIR/prune.log")" = "post" ]
}

@test "prune: --no-hooks still prunes OWNED_PATHS" {
	mkdir -p "$HOME/.local/bin"
	printf 'a\n' >"$HOME/.local/bin/a"
	printf 'b\n' >"$HOME/.local/bin/b"
	make_profile myapp 'OWNED_PATHS="
~/.local/bin/a
~/.local/bin/b
"' >/dev/null
	install_profile myapp
	[ "$status" -eq 0 ]
	make_profile myapp 'OWNED_PATHS="~/.local/bin/a"' >/dev/null
	install_profile --no-hooks myapp
	[ "$status" -eq 0 ]
	[ ! -e "$HOME/.local/bin/b" ]
}

@test "prune: unchanged digest does not prune" {
	mkdir -p "$HOME/.local/bin"
	printf 'a\n' >"$HOME/.local/bin/a"
	make_profile myapp 'OWNED_PATHS="~/.local/bin/a"' >/dev/null
	install_profile myapp
	[ "$status" -eq 0 ]
	printf 'b\n' >"$HOME/.local/bin/b"
	install_profile myapp
	[ "$status" -eq 0 ]
	[ -f "$HOME/.local/bin/b" ]
}

@test "prune: backend failure keeps the old snapshot and files" {
	mkdir -p "$HOME/.local/bin"
	printf 'a\n' >"$HOME/.local/bin/a"
	printf 'b\n' >"$HOME/.local/bin/b"
	make_profile myapp 'OWNED_PATHS="
~/.local/bin/a
~/.local/bin/b
"' >/dev/null
	install_profile myapp
	[ "$status" -eq 0 ]
	old="$(pnix_snapshot_meta "$(pnix_snapshot_installed_dir myapp)" DIGEST)"
	make_profile myapp 'OWNED_PATHS="~/.local/bin/a"' >/dev/null
	export MOCK_BACKEND_FAIL=1
	install_profile myapp
	[ "$status" -ne 0 ]
	[ -f "$HOME/.local/bin/b" ]
	[ "$(pnix_snapshot_meta "$(pnix_snapshot_installed_dir myapp)" DIGEST)" = "$old" ]
}

@test "prune: a missing old path is ignored" {
	mkdir -p "$HOME/.local/bin"
	printf 'a\n' >"$HOME/.local/bin/a"
	make_profile myapp 'OWNED_PATHS="
~/.local/bin/a
~/.local/bin/b
"' >/dev/null
	install_profile myapp
	[ "$status" -eq 0 ]
	make_profile myapp 'OWNED_PATHS="~/.local/bin/a"' >/dev/null
	install_profile myapp
	[ "$status" -eq 0 ]
	[ -f "$HOME/.local/bin/a" ]
}
