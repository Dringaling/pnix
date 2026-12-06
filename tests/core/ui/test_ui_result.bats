#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Success and error result boxes with plain fallbacks.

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
	# shellcheck source=../utils/ui.sh
	source "$PNIX_ROOT/utils/ui.sh"
	STUB="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB"
	cat >"$STUB/gum" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_GUM_LOG:?}"
cmd="${1:-}"
shift || true
case "$cmd" in
	style)
		sep=0
		for arg in "$@"; do
			if [ "$sep" -eq 1 ]; then
				printf '%s\n' "$arg"
			elif [ "$arg" = "--" ]; then
				sep=1
			fi
		done
		;;
	input) printf '%s\n' "${MOCK_GUM_INPUT:-value}" ;;
	choose)
		lines=()
		sep=0
		for arg in "$@"; do
			if [ "$sep" -eq 1 ]; then
				lines+=("$arg")
			elif [ "$arg" = "--" ]; then
				sep=1
			fi
		done
		[ ${#lines[@]} -gt 0 ] || exit 1
		printf '%s\n' "${lines[0]}"
		;;
	*) exit 1 ;;
esac
EOF
	chmod +x "$STUB/gum"
	export PNIX_GUM_BIN="$STUB/gum"
	export MOCK_GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	export PNIX_UI=gum
	export PNIX_LANG=en
	unset PNIX_NO_PROMPT
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "result: ok renders a styled box with the success color" {
	run pnix_ui_ok "Profile created: office"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Profile created: office"* ]]
	grep -q '^style' "$MOCK_GUM_LOG"
	grep -q -- '--foreground #ffecd6' "$MOCK_GUM_LOG"
	grep -q -- '--border-foreground #d08159' "$MOCK_GUM_LOG"
}

@test "result: err renders a styled box with the error color" {
	run pnix_ui_err "Command failed"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Command failed"* ]]
	grep -q -- '--foreground #ffaa5e' "$MOCK_GUM_LOG"
}

@test "result: plain mode prints [OK] and [ERROR]" {
	run bash -c 'source "$1/utils/common.sh"; source "$1/utils/ui.sh"; export PNIX_UI=plain; pnix_ui_ok "done"; pnix_ui_err "failed"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = "[OK] done" ]
	[ "${lines[1]}" = "[ERROR] failed" ]
	[ ! -s "$MOCK_GUM_LOG" ]
}

@test "result: PNIX_NO_PROMPT keeps the plain labels" {
	run bash -c 'source "$1/utils/common.sh"; source "$1/utils/ui.sh"; export PNIX_NO_PROMPT=1; pnix_ui_ok "done"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "$output" = "[OK] done" ]
	[ ! -s "$MOCK_GUM_LOG" ]
}

@test "result: missing gum falls back to text" {
	unset PNIX_GUM_BIN
	run bash -c 'source "$1/utils/common.sh"; source "$1/utils/ui.sh"; pnix_ui_ok "done"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "$output" = "[OK] done" ]
}

@test "result: empty text prints nothing" {
	run pnix_ui_ok ""
	[ "$status" -eq 0 ]
	[ -z "$output" ]
	[ ! -s "$MOCK_GUM_LOG" ]
}

@test "result: create prints a success box after writing the profile" {
	# shellcheck source=../utils/list.sh
	source "$PNIX_ROOT/utils/list.sh"
	# shellcheck source=../utils/profile.sh
	source "$PNIX_ROOT/utils/profile.sh"
	# shellcheck source=../utils/search.sh
	source "$PNIX_ROOT/utils/search.sh"
	# shellcheck source=../utils/actions.sh
	source "$PNIX_ROOT/utils/actions.sh"
	cat >"$PNIX_ROOT/bin/pnix-create-profile.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_CREATE_LOG:?}"
exit 0
EOF
	chmod +x "$PNIX_ROOT/bin/pnix-create-profile.sh"
	export MOCK_CREATE_LOG="$BATS_TEST_TMPDIR/create.log"
	export MOCK_GUM_INPUT="office"
	run pnix_actions_create 1 1 lib
	[ "$status" -eq 0 ]
	grep -q 'office' "$MOCK_CREATE_LOG"
	grep -q 'Profile created: office' "$MOCK_GUM_LOG"
}

@test "result: create failure prints an error box and keeps the status" {
	# shellcheck source=../utils/list.sh
	source "$PNIX_ROOT/utils/list.sh"
	# shellcheck source=../utils/profile.sh
	source "$PNIX_ROOT/utils/profile.sh"
	# shellcheck source=../utils/search.sh
	source "$PNIX_ROOT/utils/search.sh"
	# shellcheck source=../utils/actions.sh
	source "$PNIX_ROOT/utils/actions.sh"
	cat >"$PNIX_ROOT/bin/pnix-create-profile.sh" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
	chmod +x "$PNIX_ROOT/bin/pnix-create-profile.sh"
	export MOCK_GUM_INPUT="office"
	run pnix_actions_create 1 1 lib
	[ "$status" -eq 1 ]
	grep -q 'Could not finish the profile action for office' "$MOCK_GUM_LOG"
}
