#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Help documentation quality, consistency, and CLI flag parity checks.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export PNIX_LANG=en
	export PNIX_NO_SELF_UPDATE_CHECK=1
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "help-docs: every bin/pnix-*.sh supports -h with exit 0 and non-empty output" {
	local cmd
	for cmd in "$PNIX_ROOT"/bin/pnix-*.sh; do
		run "$cmd" -h
		[ "$status" -eq 0 ]
		[ -n "$output" ]
	done
}

@test "help-docs: every bin/pnix-*.en.help has title, Scope, Usage, Options, and Examples" {
	local file stem
	for file in "$PNIX_ROOT"/bin/pnix-*.en.help; do
		stem="$(basename "$file" .en.help)"
		grep -q "^# ${stem}\$" "$file"
		grep -q '^- \*\*Scope:\*\*' "$file"
		grep -q '^## Usage$' "$file"
		grep -q '^## Options$' "$file"
		grep -q '^## Examples$' "$file"
	done
}

@test "help-docs: commands with xbps backend appendix have one Usage section and clear Backend heading" {
	local cmd usage_count
	for cmd in install remove gc init why; do
		run "$PNIX_ROOT/bin/pnix-${cmd}.sh" -h
		[ "$status" -eq 0 ]
		usage_count="$(printf '%s\n' "$output" | grep -c '^## Usage$')"
		[ "$usage_count" -eq 1 ]
		[[ "$output" == *"## xbpsix-${cmd} — Backend: xbps (Void Linux)"* ]]
	done
}

@test "help-docs: pnix-remove -h documents -f/--force, multi-profile, -- forwarding, and blocks -R" {
	run "$PNIX_ROOT/bin/pnix-remove.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"-f, --force"* ]]
	[[ "$output" == *"<name|path.conf>..."* ]]
	[[ "$output" == *"Passing xbps-remove flags (after \`--\`)"* ]]
	[[ "$output" == *"**Blocked flags:**"* ]]
	# -R must NOT appear inside the allowed options table of xbpsix-remove.en.help
	! grep -E '^\| `?-R\b' "$PNIX_ROOT/drivers/xbps/xbpsix-remove.en.help"
}

@test "help-docs: pnix-install -h documents multi-profile, -a, and backend flags after --" {
	run "$PNIX_ROOT/bin/pnix-install.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"<name|path.conf>..."* ]]
	[[ "$output" == *"-a, --all"* ]]
	[[ "$output" == *"Passing xbps-install flags (after \`--\`)"* ]]
}

@test "help-docs: pnix-list -h documents source ordering, 4-action menu, --action, and --plain" {
	run "$PNIX_ROOT/bin/pnix-list.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"\`local\` -> \`cached\` -> \`enabled\`"* ]]
	[[ "$output" == *"Remove & archive local to unused"* ]]
	[[ "$output" == *"--action"* ]]
	[[ "$output" == *"--plain"* ]]
}

@test "help-docs: all Module 107 short flag aliases are documented in matching .en.help files" {
	grep -q -- '-f, --force' "$PNIX_ROOT/bin/pnix-remove.en.help"
	grep -q -- '-y, --yes' "$PNIX_ROOT/bin/pnix-cart.en.help"
	grep -q -- '-y, --yes' "$PNIX_ROOT/bin/pnix-create-profile.en.help"
	grep -q -- '-n, --dry-run' "$PNIX_ROOT/bin/pnix-create-profile.en.help"
	grep -q -- '-q, --quiet' "$PNIX_ROOT/bin/pnix-create-profile.en.help"
	grep -q -- '-y, --yes' "$PNIX_ROOT/bin/pnix-update-profile.en.help"
	grep -q -- '-n, --dry-run' "$PNIX_ROOT/bin/pnix-update-profile.en.help"
	grep -q -- '-y, --yes' "$PNIX_ROOT/bin/pnix-add-profile.en.help"
	grep -q -- '-n, --dry-run' "$PNIX_ROOT/bin/pnix-add-profile.en.help"
	grep -q -- '-y, --yes' "$PNIX_ROOT/bin/pnix-search.en.help"
	grep -q -- '-a, --all' "$PNIX_ROOT/bin/pnix-search.en.help"
	grep -q -- '-y, --yes' "$PNIX_ROOT/bin/pnix-select.en.help"
	grep -q -- '-a, --all' "$PNIX_ROOT/bin/pnix-contribute.en.help"
	grep -q -- '-a, --all' "$PNIX_ROOT/bin/pnix-profile-sync.en.help"
}

@test "help-docs: all 8 xbpsix-*.en.help files separate Direct driver invocation for dev/debug" {
	local file count=0
	for file in "$PNIX_ROOT"/drivers/xbps/xbpsix-*.en.help; do
		count=$((count + 1))
		grep -q '^### Direct driver invocation (dev/debug)$' "$file"
		! grep -q '^## Usage$' "$file"
	done
	[ "$count" -eq 8 ]
}
