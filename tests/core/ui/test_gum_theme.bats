#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# gum theme: SLS08 palette and environment overrides.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "gum theme: exports the SLS08 palette" {
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	[ "$PNIX_GUM_SLS08_0" = "#0d2b45" ]
	[ "$PNIX_GUM_SLS08_7" = "#ffecd6" ]
	[ "$GUM_INPUT_CURSOR_FOREGROUND" = "#ffd4a3" ]
	[ "$GUM_INPUT_PROMPT_FOREGROUND" = "#ffaa5e" ]
	[ "$GUM_CHOOSE_HEADER_FOREGROUND" = "#d08159" ]
	[ "$GUM_CONFIRM_SELECTED_BACKGROUND" = "#d08159" ]
	[ "$GUM_CONFIRM_SELECTED_FOREGROUND" = "#0d2b45" ]
	[ "$GUM_SPIN_SPINNER_FOREGROUND" = "#ffaa5e" ]
}

@test "gum theme: existing environment colors win" {
	export GUM_INPUT_CURSOR_FOREGROUND="#123456"
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	[ "$GUM_INPUT_CURSOR_FOREGROUND" = "#123456" ]
}

@test "gum theme: menu and confirm do not hard-code colors" {
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	run grep -n -- '--cursor.foreground\\|--selected.foreground\\|--prompt.foreground' "$PNIX_ROOT/utils/ui.sh"
	[ "$status" -eq 1 ]
}
