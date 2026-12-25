#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Hook facade: message helper, dispatch, non-interactive safety and UI wrappers.

load helper

bats_require_minimum_version 1.5.0

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/hook.sh
	source "$PNIX_ROOT/utils/hook.sh"
	unset PNIX_NO_PROMPT
	unset PNIX_ASSUME_TTY
	export PNIX_UI=plain
	STUB_DIR="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB_DIR"
	make_stubs
	export PNIX_GUM_BIN="$STUB_DIR/gum"
	export PNIX_FZF_BIN="$STUB_DIR/fzf"
	export MOCK_GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	export MOCK_FZF_LOG="$BATS_TEST_TMPDIR/fzf.log"
}

teardown() {
	pnix_test_assert_clean_repo
}

make_stubs() {
	cat >"$STUB_DIR/gum" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_GUM_LOG:-/dev/null}"
cmd="${1:-}"
shift || true
case "$cmd" in
	confirm) exit "${MOCK_GUM_CONFIRM_RC:-1}" ;;
	input) printf '%s\n' "${MOCK_GUM_INPUT:-}" ;;
	choose)
		while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do shift; done
		[ "$#" -gt 0 ] && shift
		[ "$#" -gt 0 ] || exit 1
		printf '%s\n' "$1"
		;;
	style)
		while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do shift; done
		[ "$#" -gt 0 ] && shift
		[ "$#" -gt 0 ] && printf '%s\n' "$*"
		;;
	spin)
		while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do shift; done
		[ "$#" -gt 0 ] && shift
		"$@"
		;;
esac
EOF
	cat >"$STUB_DIR/fzf" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_FZF_LOG:-/dev/null}"
mapfile -t lines
[ ${#lines[@]} -gt 0 ] || exit 1
printf '%s\n' "${lines[0]}"
EOF
	chmod +x "$STUB_DIR/gum" "$STUB_DIR/fzf"
}

@test "hook api: facade functions are defined" {
	local fn
	for fn in pnix_hook_run pnix_hook_banner pnix_hook_ok pnix_hook_err \
		pnix_hook_confirm pnix_hook_ask pnix_hook_menu pnix_hook_pick \
		pnix_hook_spin pnix_hook_info pnix_hook_warn pnix_hook_error \
		pnix_hook_msg pnix_hook_begin; do
		[ "$(type -t "$fn")" = "function" ]
	done
}

@test "hook api: msg formats defaults and placeholders" {
	[ "$(pnix_hook_msg hook.test 'Hello')" = "Hello" ]
	[ "$(pnix_hook_msg hook.test 'Saved to %s' /tmp/x)" = "Saved to /tmp/x" ]
	[ "$(pnix_hook_msg hook.test '%s/%s' a b)" = "a/b" ]
	[ "$(pnix_hook_msg hook.test '')" = "" ]
}

@test "hook api: confirm uses the safe non-interactive default" {
	PNIX_NO_PROMPT=1
	run pnix_hook_confirm 'Continue?'
	[ "$status" -eq 1 ]
	run pnix_hook_confirm --default yes 'Continue?'
	[ "$status" -eq 0 ]
}

@test "hook api: confirm reads plain stdin" {
	unset PNIX_NO_PROMPT
	export PNIX_ASSUME_TTY=1
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; source '$PNIX_ROOT/utils/hook.sh'; printf 'y\n' | pnix_hook_confirm 'Continue?'"
	[ "$status" -eq 0 ]
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; source '$PNIX_ROOT/utils/hook.sh'; printf '\n' | pnix_hook_confirm 'Continue?'"
	[ "$status" -eq 1 ]
}

@test "hook api: run skips a missing function" {
	run pnix_hook_run pre_install install fresh
	[ "$status" -eq 0 ]
	[ -z "$output" ]
}

@test "hook api: run exports the env contract" {
	post_install() {
		printf '%s|%s|%s|%s\n' "$PNIX_HOOK" "$PNIX_HOOK_PHASE" \
			"$PNIX_HOOK_REASON" "$PNIX_PROFILE_DIR" >"$BATS_TEST_TMPDIR/env"
	}
	PNIX_CONF_FILE="$WORK/app/app.conf"
	mkdir -p "$WORK/app"
	pnix_hook_run post_install install fresh
	[ "$(cat "$BATS_TEST_TMPDIR/env")" = "post_install|install|fresh|$WORK/app" ]
}

@test "hook api: run propagates the hook status" {
	post_install() { return 7; }
	run pnix_hook_run post_install install fresh
	[ "$status" -eq 7 ]
}

@test "hook api: run skips when hooks are disabled" {
	post_install() { touch "$BATS_TEST_TMPDIR/ran"; }
	export PNIX_NO_HOOKS=1
	run pnix_hook_run post_install install fresh
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "hook api: run skips when HOOKS=false" {
	post_install() { touch "$BATS_TEST_TMPDIR/ran"; }
	HOOKS=false
	run pnix_hook_run post_install install fresh
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/ran" ]
}

@test "hook api: run unsets the function and logs once" {
	post_install() { printf 'run\n' >>"$BATS_TEST_TMPDIR/runs"; }
	pnix_hook_run post_install install fresh >"$BATS_TEST_TMPDIR/log1"
	pnix_hook_run post_install install fresh >"$BATS_TEST_TMPDIR/log2"
	[ "$(wc -l <"$BATS_TEST_TMPDIR/runs")" -eq 1 ]
	grep -q "Running post_install hook" "$BATS_TEST_TMPDIR/log1"
	[ ! -s "$BATS_TEST_TMPDIR/log2" ]
}

@test "hook api: info, warn and error keep the standard prefixes" {
	run pnix_hook_info hi
	[[ "$output" == *"[INFO] hi"* ]]
	run pnix_hook_warn hi
	[[ "$output" == *"[WARN] hi"* ]]
	run pnix_hook_error hi
	[[ "$output" == *"[ERROR] hi"* ]]
}

@test "hook api: banner falls back to plain text" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; source '$PNIX_ROOT/utils/hook.sh'; PNIX_UI=plain pnix_hook_banner 'Title' 'Sub'"
	[ "$status" -eq 0 ]
	[ "$output" = "Title: Sub" ]
}

@test "hook api: banner is silent when prompts are disabled" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; source '$PNIX_ROOT/utils/hook.sh'; PNIX_NO_PROMPT=1 pnix_hook_banner 'Title'"
	[ "$status" -eq 0 ]
	[ -z "$output" ]
}

@test "hook api: ok and err fall back to text" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; source '$PNIX_ROOT/utils/hook.sh'; PNIX_UI=plain pnix_hook_ok 'Done'"
	[ "$output" = "[OK] Done" ]
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; source '$PNIX_ROOT/utils/hook.sh'; PNIX_UI=plain pnix_hook_err 'Failed'"
	[[ "$output" == *"[ERROR] Failed"* ]]
}

@test "hook api: err returns zero" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; source '$PNIX_ROOT/utils/hook.sh'; PNIX_UI=plain pnix_hook_err 'Failed'; echo rc=\$?"
	[[ "$output" == *"rc=0"* ]]
}

@test "hook api: ok is visible with PNIX_NO_PROMPT" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; source '$PNIX_ROOT/utils/hook.sh'; PNIX_NO_PROMPT=1 pnix_hook_ok 'Done'"
	[ "$output" = "[OK] Done" ]
}

@test "hook api: menu uses fzf when enabled" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; source '$PNIX_ROOT/utils/hook.sh'; printf 'a\nb\n' | PNIX_UI=auto PNIX_ASSUME_TTY=1 pnix_hook_menu"
	[ "$status" -eq 0 ]
	[ "$output" = "a" ]
	[ -s "$MOCK_FZF_LOG" ]
}

@test "hook api: pick uses fzf by default" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; source '$PNIX_ROOT/utils/hook.sh'; printf 'a\nb\n' | PNIX_UI=auto PNIX_UI_PICKER=fzf PNIX_ASSUME_TTY=1 pnix_hook_pick"
	[ "$status" -eq 0 ]
	[ "$output" = "a" ]
	[ -s "$MOCK_FZF_LOG" ]
}

@test "hook api: pick ignores PNIX_UI_PICKER=gum and uses fzf" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; source '$PNIX_ROOT/utils/hook.sh'; printf 'a\nb\n' | PNIX_UI=gum PNIX_UI_PICKER=gum PNIX_ASSUME_TTY=1 pnix_hook_pick"
	[ "$status" -eq 0 ]
	[ "$output" = "a" ]
	[ -s "$MOCK_FZF_LOG" ]
	[ ! -s "$MOCK_GUM_LOG" ]
}

@test "hook api: pick and menu refuse non-interactive runs" {
	PNIX_NO_PROMPT=1
	run pnix_hook_pick
	[ "$status" -eq 1 ]
	run pnix_hook_menu
	[ "$status" -eq 1 ]
}

@test "hook api: spin runs a plain command and keeps the status" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; source '$PNIX_ROOT/utils/hook.sh'; PNIX_UI=plain pnix_hook_spin 'x' -- sh -c 'exit 7'"
	[ "$status" -eq 7 ]
}

@test "hook api: spin does not use gum for elevate" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; source '$PNIX_ROOT/utils/hook.sh'; elevate() { \"\$@\"; }; PNIX_UI=gum PNIX_ASSUME_TTY=1 pnix_hook_spin 'x' -- elevate true"
	[ "$status" -eq 0 ]
	[ ! -s "$MOCK_GUM_LOG" ]
}

@test "hook api: hooks inherit UI settings" {
	post_install() {
		printf '%s|%s\n' "$PNIX_UI" "$PNIX_UI_PICKER" >"$BATS_TEST_TMPDIR/ui"
	}
	PNIX_UI=plain
	PNIX_UI_PICKER=gum
	pnix_hook_run post_install install fresh
	[ "$(cat "$BATS_TEST_TMPDIR/ui")" = "plain|gum" ]
}

@test "hook api: hook template does not call gum or fzf" {
	run grep -REn '^[[:space:]]*(gum|fzf)[[:space:]]' "$PNIX_ROOT/templates"
	[ "$status" -ne 0 ]
}
