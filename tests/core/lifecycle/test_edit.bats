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
	EDITOR_ARGS="$BATS_TEST_TMPDIR/editor-args"
	make_editor
	export PNIX_EDITOR="$BATS_TEST_TMPDIR/editor"
}

teardown() {
	pnix_test_assert_clean_repo
}

make_editor() {
	cat >"$BATS_TEST_TMPDIR/editor" <<EOF
#!/usr/bin/env bash
printf '%s\\n' "\$*" >>"$EDITOR_ARGS"
if [ -n "\${MOCK_EDITOR_BREAK:-}" ]; then
  printf 'broken() {\\n' >"\$1"
fi
exit 0
EOF
	chmod +x "$BATS_TEST_TMPDIR/editor"
}

make_conf() {
	local path="$1" name="${2:-myapp}"
	mkdir -p "$(dirname "$path")"
	cat >"$path" <<EOF
NAME="$name"
VERSION="1.0"
DESC="test profile"
DEPS=""
TAGS="pnix"
EOF
}

@test "edit: -h prints help and exits 0" {
	run "$PNIX_ROOT/bin/pnix-edit.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"pnix-edit"* ]]
	[[ "$output" == *"no-help"* ]]
}

@test "edit: no arguments prints help and exits non-zero" {
	run "$PNIX_ROOT/bin/pnix-edit.sh"
	[ "$status" -ne 0 ]
}

@test "edit: edits a directory profile by name" {
	make_conf "$PNIX_ROOT/profiles/void/myapp/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-edit.sh" -n myapp
	[ "$status" -eq 0 ]
	[ "$(cat "$EDITOR_ARGS")" = "$(readlink -f "$PNIX_ROOT/profiles/void/myapp/myapp.conf")" ]
}

@test "edit: edits a flat cached profile by name" {
	make_conf "$PNIX_ROOT/cached_profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-edit.sh" -n myapp
	[ "$status" -eq 0 ]
	[ "$(cat "$EDITOR_ARGS")" = "$(readlink -f "$PNIX_ROOT/cached_profiles/void/myapp.conf")" ]
}

@test "edit: accepts .conf and external paths" {
	make_conf "$WORK/other.conf" other
	run "$PNIX_ROOT/bin/pnix-edit.sh" -n "$WORK/other.conf"
	[ "$status" -eq 0 ]
	[ "$(cat "$EDITOR_ARGS")" = "$WORK/other.conf" ]
}

@test "edit: edits the real file behind a symlink" {
	make_conf "$WORK/real.conf" myapp
	ln -s "$WORK/real.conf" "$PNIX_ROOT/profiles/void/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-edit.sh" -n myapp
	[ "$status" -eq 0 ]
	[ "$(cat "$EDITOR_ARGS")" = "$WORK/real.conf" ]
}

@test "edit: missing profile errors" {
	run "$PNIX_ROOT/bin/pnix-edit.sh" -n missing
	[ "$status" -ne 0 ]
	[[ "$output" == *"not found"* ]]
}

@test "edit: -n skips the keymap screen" {
	make_conf "$PNIX_ROOT/profiles/void/myapp/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-edit.sh" -n myapp
	[ "$status" -eq 0 ]
	[[ "$output" != *"quick keys"* ]]
}

@test "edit: keymap is shown for interactive runs and Enter opens" {
	make_conf "$PNIX_ROOT/profiles/void/myapp/myapp.conf"
	run bash -c "unset PNIX_NO_PROMPT; export PNIX_ASSUME_TTY=1; printf '\n' | '$PNIX_ROOT/bin/pnix-edit.sh' myapp"
	[ "$status" -eq 0 ]
	[[ "$output" == *"quick keys"* ]]
	[ -s "$EDITOR_ARGS" ]
}

@test "edit: n cancels at the keymap screen" {
	make_conf "$PNIX_ROOT/profiles/void/myapp/myapp.conf"
	run bash -c "unset PNIX_NO_PROMPT; export PNIX_ASSUME_TTY=1; printf 'n\n' | '$PNIX_ROOT/bin/pnix-edit.sh' myapp"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Cancelled"* ]]
	[ ! -e "$EDITOR_ARGS" ]
}

@test "edit: PNIX_EDIT_HELP=0 hides the keymap" {
	make_conf "$PNIX_ROOT/profiles/void/myapp/myapp.conf"
	run bash -c "unset PNIX_NO_PROMPT; export PNIX_ASSUME_TTY=1; export PNIX_EDIT_HELP=0; printf '' | '$PNIX_ROOT/bin/pnix-edit.sh' myapp"
	[ "$status" -eq 0 ]
	[[ "$output" != *"quick keys"* ]]
	[ -s "$EDITOR_ARGS" ]
}

@test "edit: editor selection falls back to VISUAL/EDITOR" {
	make_conf "$PNIX_ROOT/profiles/void/myapp/myapp.conf"
	unset PNIX_EDITOR
	sed -i '/^PNIX_EDITOR=/d' "$PNIX_ROOT/.pnix.config"
	run env -u EDITOR VISUAL="$BATS_TEST_TMPDIR/editor" "$PNIX_ROOT/bin/pnix-edit.sh" -n myapp
	[ "$status" -eq 0 ]
	[ -s "$EDITOR_ARGS" ]

	rm -f "$EDITOR_ARGS"
	run env -u VISUAL EDITOR="$BATS_TEST_TMPDIR/editor" "$PNIX_ROOT/bin/pnix-edit.sh" -n myapp
	[ "$status" -eq 0 ]
	[ -s "$EDITOR_ARGS" ]
}

@test "edit: creates a missing hooks file from the template" {
	make_conf "$PNIX_ROOT/profiles/void/myapp/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-edit.sh" -n myapp-hooks
	[ "$status" -eq 0 ]
	local hooks="$PNIX_ROOT/profiles/void/myapp/myapp-hooks.sh"
	[ -f "$hooks" ]
	grep -q 'myapp' "$hooks"
	! grep -q '__NAME__' "$hooks"
	[ "$(cat "$EDITOR_ARGS")" = "$(readlink -f "$hooks")" ]
}

@test "edit: edits an existing hooks file" {
	make_conf "$PNIX_ROOT/profiles/void/myapp/myapp.conf"
	printf 'post_install() { :; }\n' >"$PNIX_ROOT/profiles/void/myapp/myapp-hooks.sh"
	run "$PNIX_ROOT/bin/pnix-edit.sh" -n myapp-hooks.sh
	[ "$status" -eq 0 ]
	[ "$(cat "$EDITOR_ARGS")" = "$(readlink -f "$PNIX_ROOT/profiles/void/myapp/myapp-hooks.sh")" ]
}

@test "edit: hooks for a missing profile errors" {
	run "$PNIX_ROOT/bin/pnix-edit.sh" -n ghost-hooks
	[ "$status" -ne 0 ]
	[[ "$output" == *"cannot create or edit its hooks"* ]]
}

@test "edit: reports a syntax error after editing" {
	make_conf "$PNIX_ROOT/profiles/void/myapp/myapp.conf"
	run env MOCK_EDITOR_BREAK=1 "$PNIX_ROOT/bin/pnix-edit.sh" -n myapp
	[ "$status" -ne 0 ]
	[[ "$output" == *"Syntax error"* ]]
}

@test "edit: offers hooks after editing a conf (interactive)" {
	make_conf "$PNIX_ROOT/profiles/void/myapp/myapp.conf"
	run bash -c "unset PNIX_NO_PROMPT; export PNIX_ASSUME_TTY=1; printf '\ny\n\n' | '$PNIX_ROOT/bin/pnix-edit.sh' myapp"
	[ "$status" -eq 0 ]
	[ "$(wc -l <"$EDITOR_ARGS")" -eq 2 ]
	grep -q 'myapp-hooks.sh' "$EDITOR_ARGS"
}

@test "edit: after editing hooks, install prompt targets profile stem instead of -hooks.sh" {
	make_conf "$PNIX_ROOT/profiles/void/myapp/myapp.conf"
	printf 'post_install() { :; }\n' >"$PNIX_ROOT/profiles/void/myapp/myapp-hooks.sh"
	local install_log="$BATS_TEST_TMPDIR/install.log"
	cat >"$BATS_TEST_TMPDIR/pnix-install-stub" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"$install_log"
exit 0
EOF
	chmod +x "$BATS_TEST_TMPDIR/pnix-install-stub"
	run bash -c "unset PNIX_NO_PROMPT; export PNIX_ASSUME_TTY=1 PNIX_UI=plain PNIX_INSTALL_BIN='$BATS_TEST_TMPDIR/pnix-install-stub'; printf 'y\n' | '$PNIX_ROOT/bin/pnix-edit.sh' -n myapp-hooks.sh"
	[ "$status" -eq 0 ]
	grep -qx -- '-y myapp' "$install_log"
	[[ "$output" == *"Install myapp now?"* ]]
	[[ "$output" != *"Install myapp-hooks.sh now?"* ]]
}

@test "edit: PNIX_EDIT_HOOKS=0 never asks about hooks" {
	make_conf "$PNIX_ROOT/profiles/void/myapp/myapp.conf"
	run bash -c "unset PNIX_NO_PROMPT; export PNIX_ASSUME_TTY=1; export PNIX_EDIT_HOOKS=0; printf '\n' | '$PNIX_ROOT/bin/pnix-edit.sh' myapp"
	[ "$status" -eq 0 ]
	[ "$(wc -l <"$EDITOR_ARGS")" -eq 1 ]
}

@test "init: prompts to open the new profile in the editor" {
	run bash -c "unset PNIX_NO_PROMPT; export PNIX_ASSUME_TTY=1; printf 'y\n\n' | '$PNIX_ROOT/bin/pnix-init.sh' --full"
	[ "$status" -eq 0 ]
	[ -s "$EDITOR_ARGS" ]
	grep -q 'work.conf' "$EDITOR_ARGS"
}

@test "init: answering n skips the editor" {
	run bash -c "unset PNIX_NO_PROMPT; export PNIX_ASSUME_TTY=1; printf 'n\n' | '$PNIX_ROOT/bin/pnix-init.sh' --full"
	[ "$status" -eq 0 ]
	[ ! -e "$EDITOR_ARGS" ]
}

@test "init: PNIX_EDIT_AFTER_INIT=0 disables the prompt" {
	run bash -c "unset PNIX_NO_PROMPT; export PNIX_ASSUME_TTY=1; export PNIX_EDIT_AFTER_INIT=0; printf '' | '$PNIX_ROOT/bin/pnix-init.sh' --full"
	[ "$status" -eq 0 ]
	[ ! -e "$EDITOR_ARGS" ]
}

@test "edit: config file can hide the keymap" {
	make_conf "$PNIX_ROOT/profiles/void/myapp/myapp.conf"
	printf 'PNIX_EDIT_HELP=0\n' >"$PNIX_ROOT/.pnix.config"
	run bash -c "unset PNIX_NO_PROMPT; export PNIX_ASSUME_TTY=1; printf '' | '$PNIX_ROOT/bin/pnix-edit.sh' myapp"
	[ "$status" -eq 0 ]
	[[ "$output" != *"quick keys"* ]]
	[ -s "$EDITOR_ARGS" ]
}

@test "init: config file can disable the editor prompt" {
	printf 'PNIX_EDIT_AFTER_INIT=0\n' >"$PNIX_ROOT/.pnix.config"
	run bash -c "unset PNIX_NO_PROMPT; export PNIX_ASSUME_TTY=1; printf '' | '$PNIX_ROOT/bin/pnix-init.sh' --full"
	[ "$status" -eq 0 ]
	[ ! -e "$EDITOR_ARGS" ]
}

@test "edit: PNIX_EDITOR=@bundled uses the bundled micro binary" {
	make_conf "$PNIX_ROOT/profiles/void/myapp/myapp.conf"
	arch="$(uname -m)"
	bundle="$PNIX_ROOT/vendor/micro/$arch/micro"
	mkdir -p "$(dirname "$bundle")"
	cat >"$bundle" <<BUNDLE
#!/usr/bin/env bash
printf '%s\\n' "\$*" >>"$EDITOR_ARGS"
exit 0
BUNDLE
	chmod +x "$bundle"
	printf 'PNIX_EDITOR=@bundled\n' >"$PNIX_ROOT/.pnix.config"
	run env -u PNIX_EDITOR "$PNIX_ROOT/bin/pnix-edit.sh" -n myapp
	[ "$status" -eq 0 ]
	[ "$(cat "$EDITOR_ARGS")" = "$(readlink -f "$PNIX_ROOT/profiles/void/myapp/myapp.conf")" ]
}

@test "edit: @bundled fails clearly when no bundled binary exists" {
	make_conf "$PNIX_ROOT/profiles/void/myapp/myapp.conf"
	printf 'PNIX_EDITOR=@bundled\n' >"$PNIX_ROOT/.pnix.config"
	run env -u PNIX_EDITOR "$PNIX_ROOT/bin/pnix-edit.sh" -n myapp
	[ "$status" -ne 0 ]
	[[ "$output" == *"No editor found"* ]]
	[ ! -e "$EDITOR_ARGS" ]
}
