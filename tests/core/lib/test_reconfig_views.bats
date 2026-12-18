#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Tests for scripts/reconfig-views.sh and `make reconfig-views`.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	cp "$REAL_ROOT/views.tsv" "$PNIX_ROOT/"
	cp "$REAL_ROOT/Makefile" "$PNIX_ROOT/"
	if [ -x "$REAL_ROOT/libexec/pnix-core" ]; then
		mkdir -p "$PNIX_ROOT/libexec"
		cp "$REAL_ROOT/libexec/pnix-core" "$PNIX_ROOT/libexec/pnix-core"
	fi
	export HOME="$BATS_TEST_TMPDIR/home"
	export XDG_CONFIG_HOME="$HOME/.config"
	mkdir -p "$HOME"
	export PNIX_LANG=en
	export PNIX_DISTRO=void
	unset PNIX_EDITOR VISUAL EDITOR
	RECONFIG="$PNIX_ROOT/scripts/reconfig-views.sh"
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "reconfig-views: creates local views.tsv from template when absent, opens editor, and validates" {
	local ed_log="$BATS_TEST_TMPDIR/ed.log"
	local mock_ed="$BATS_TEST_TMPDIR/mock-ed.sh"
	cat >"$mock_ed" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$1" >"$ed_log"
exit 0
EOF
	chmod +x "$mock_ed"

	[ ! -f "$XDG_CONFIG_HOME/pnix/views.tsv" ]
	run env PNIX_EDITOR="$mock_ed" bash "$RECONFIG"
	[ "$status" -eq 0 ]
	[ -f "$XDG_CONFIG_HOME/pnix/views.tsv" ]
	cmp -s "$PNIX_ROOT/views.tsv" "$XDG_CONFIG_HOME/pnix/views.tsv"
	[ "$(cat "$ed_log")" = "$XDG_CONFIG_HOME/pnix/views.tsv" ]
}

@test "reconfig-views: preserves existing local views.tsv without overwriting" {
	mkdir -p "$XDG_CONFIG_HOME/pnix"
	printf 'plain\tlist\tname state desc\n' >"$XDG_CONFIG_HOME/pnix/views.tsv"
	local mock_ed="$BATS_TEST_TMPDIR/mock-ed.sh"
	cat >"$mock_ed" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
	chmod +x "$mock_ed"

	run env PNIX_EDITOR="$mock_ed" bash "$RECONFIG"
	[ "$status" -eq 0 ]
	grep -qx 'plain	list	name state desc' "$XDG_CONFIG_HOME/pnix/views.tsv"
	[ "$(wc -l <"$XDG_CONFIG_HOME/pnix/views.tsv")" -eq 1 ]
}

@test "reconfig-views: fails fast when editor writes an unknown column field" {
	local mock_ed="$BATS_TEST_TMPDIR/mock-ed.sh"
	cat >"$mock_ed" <<'EOF'
#!/usr/bin/env bash
printf 'plain\tlist\tname bogus_col desc\n' >>"$1"
exit 0
EOF
	chmod +x "$mock_ed"

	run env PNIX_EDITOR="$mock_ed" bash "$RECONFIG"
	[ "$status" -ne 0 ]
	[[ "$output" == *"bogus_col"* ]]
}

@test "reconfig-views: fails fast when editor writes an invalid view mode" {
	local mock_ed="$BATS_TEST_TMPDIR/mock-ed.sh"
	cat >"$mock_ed" <<'EOF'
#!/usr/bin/env bash
printf 'bogus_mode\tlist\tname desc\n' >>"$1"
exit 0
EOF
	chmod +x "$mock_ed"

	run env PNIX_EDITOR="$mock_ed" bash "$RECONFIG"
	[ "$status" -ne 0 ]
	[[ "$output" == *"bogus_mode"* ]]
}

@test "Makefile: reconfig-views routes to scripts/reconfig-views.sh" {
	run make -C "$PNIX_ROOT" -n reconfig-views
	[ "$status" -eq 0 ]
	[[ "$output" == *"reconfig-views.sh"* ]]
}
