#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix-list: discover profiles/templates, search, and detail view.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	mkdir -p "$PNIX_ROOT/templates/void"
	mkdir -p "$PNIX_ROOT/cached_profiles/void/brave-src"
	mkdir -p "$PNIX_ROOT/profiles/void/vscode"
	mkdir -p "$PNIX_ROOT/unused/void/old"
	make_conf "$PNIX_ROOT/profiles/void/vscode/vscode.conf" vscode "seahorse"
	make_conf "$PNIX_ROOT/cached_profiles/void/brave-src/brave-src.conf" brave-src "git"
	make_conf "$PNIX_ROOT/unused/void/old/old.conf" old ""
	cat >"$PNIX_ROOT/templates/void/nix-brave.conf.template" <<'TEMPLATE'
NAME="__NAME__"
VERSION="1.0"
DESC="Brave via Nix"
DEPS=""
TAGS="pnix"
TEMPLATE
}

teardown() {
	pnix_test_assert_clean_repo
}

make_conf() {
	local path="$1" name="$2" deps="${3:-}"
	cat >"$path" <<EOF
NAME="$name"
VERSION="1.0"
DESC="test profile"
DEPS="
  $deps
"
TAGS="pnix"
EOF
}

@test "list available: shows enabled and cached profiles, excluding templates and unused" {
	run "$PNIX_ROOT/bin/pnix-list.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"vscode"* ]]
	[[ "$output" == *"brave-src"* ]]
	[[ "$output" != *"nix-brave"* ]]
	[[ "$output" != *"old"* ]]

	run "$PNIX_ROOT/bin/pnix-list.sh" --source template
	[ "$status" -eq 0 ]
	[[ "$output" == *"nix-brave"* ]]
}

@test "list available: search is case-insensitive" {
	run "$PNIX_ROOT/bin/pnix-list.sh" BRAVE
	[ "$status" -eq 0 ]
	[[ "$output" == *"brave-src"* ]]
	[[ "$output" != *"nix-brave"* ]]
	[[ "$output" != *"vscode"* ]]
}

@test "list available: no match exits non-zero" {
	run "$PNIX_ROOT/bin/pnix-list.sh" definitely-not-a-profile
	[ "$status" -ne 0 ]
	[[ "$output" == *"No profile or template"* ]]
}

@test "list available: --source cached filters entries" {
	run "$PNIX_ROOT/bin/pnix-list.sh" --source cached
	[ "$status" -eq 0 ]
	[[ "$output" == *"brave-src"* ]]
	[[ "$output" != *"vscode"* ]]
	[[ "$output" != *"nix-brave"* ]]
}

@test "list available: --names prints only names" {
	run "$PNIX_ROOT/bin/pnix-list.sh" --names
	[ "$status" -eq 0 ]
	[[ "$output" == *"vscode"* ]]
	[[ "$output" != *"NAME"* ]]
	[[ "$output" != *"SOURCE"* ]]
}

@test "list available: --long prints the path" {
	run "$PNIX_ROOT/bin/pnix-list.sh" --long
	[ "$status" -eq 0 ]
	[[ "$output" == *"PATH"* ]]
	[[ "$output" == *"vscode.conf"* ]]
}

@test "list details: prints dependencies with comments and hook timing" {
	cat >"$PNIX_ROOT/profiles/void/vscode/vscode.conf" <<'CONF'
NAME="vscode"
VERSION="1.0"
DESC="VS Code"
DEPS="
  vscode>=0
  #GUI to change keyring
  seahorse
"
TAGS="pnix"
WARNING="Uses an external repository."
CONF
	cat >"$PNIX_ROOT/profiles/void/vscode/vscode-hooks.sh" <<HOOKS
post_install() { touch "$BATS_TEST_TMPDIR/hook_ran"; }
post_remove() { :; }
HOOKS
	run "$PNIX_ROOT/bin/pnix-list.sh" --details vscode
	[ "$status" -eq 0 ]
	[[ "$output" == *"vscode"* ]]
	[[ "$output" == *"seahorse"* ]]
	[[ "$output" == *"GUI to change keyring"* ]]
	[[ "$output" == *"post_install()"* ]]
	[[ "$output" == *"post_remove()"* ]]
	[[ "$output" == *"runs after the metapackage is installed"* ]]
	[[ "$output" == *"Uses an external repository"* ]]
	[[ "$output" == *"AI assistant"* ]]
	[ ! -e "$BATS_TEST_TMPDIR/hook_ran" ]
}

@test "list details: profile without hooks says so" {
	run "$PNIX_ROOT/bin/pnix-list.sh" --details vscode
	[ "$status" -eq 0 ]
	[[ "$output" == *"no hooks"* ]]
}

@test "list details: ambiguous query lists matches and exits non-zero" {
	mkdir -p "$PNIX_ROOT/cached_profiles/void/brave-bin"
	make_conf "$PNIX_ROOT/cached_profiles/void/brave-bin/brave-bin.conf" brave-bin "curl"
	run "$PNIX_ROOT/bin/pnix-list.sh" --details brave
	[ "$status" -ne 0 ]
	[[ "$output" == *"Multiple entries"* ]]
	[[ "$output" == *"brave-src"* ]]
	[[ "$output" == *"brave-bin"* ]]
}

@test "list details: template prints a creation hint" {
	run "$PNIX_ROOT/bin/pnix-list.sh" --details nix-brave
	[ "$status" -eq 0 ]
	[[ "$output" == *"Template"* ]]
	[[ "$output" == *"pnix-init -t nix-brave"* ]]
}

@test "list details: --installed and --details conflict" {
	run "$PNIX_ROOT/bin/pnix-list.sh" --installed --details vscode
	[ "$status" -ne 0 ]
	[[ "$output" == *"cannot be used together"* ]]
}
