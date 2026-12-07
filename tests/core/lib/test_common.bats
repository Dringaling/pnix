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
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "elevate: root runs command directly" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; id() { echo 0; }; elevate echo hello"
	[ "$status" -eq 0 ]
	[ "$output" = "hello" ]
}

@test "pnix_trap_errors: reports the failing command and aborts" {
	run bash -c "set -Eeuo pipefail; source '$PNIX_ROOT/utils/common.sh'; pnix_trap_errors; f() { false; }; f; echo NOT-REACHED"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Command failed"* ]]
	[[ "$output" == *"false"* ]]
	[[ "$output" != *"NOT-REACHED"* ]]
}

@test "pnix_trap_errors: handled failures stay silent" {
	run bash -c "set -Eeuo pipefail; source '$PNIX_ROOT/utils/common.sh'; pnix_trap_errors; f() { false; }; if f; then :; fi; f || true; ! false; g=\$(f || true); echo OK"
	[ "$status" -eq 0 ]
	[[ "$output" == *"OK"* ]]
	[[ "$output" != *"Command failed"* ]]
}

@test "pnix_trap_errors: a failing script aborts with a diagnostic" {
	cat >"$BATS_TEST_TMPDIR/boom.sh" <<EOF
#!/usr/bin/env bash
set -Eeuo pipefail
source "$PNIX_ROOT/utils/common.sh"
pnix_trap_errors
grep -q 'definitely-not-here' /etc/hostname
echo NOT-REACHED
EOF
	run bash "$BATS_TEST_TMPDIR/boom.sh"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Command failed"* ]]
	[[ "$output" == *"boom.sh:"* ]]
	[[ "$output" == *"grep -q"* ]]
	[[ "$output" != *"NOT-REACHED"* ]]
}

@test "elevate: non-root with sudo uses sudo" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; id() { echo 1000; }; elevate echo hello"
	[ "$status" -eq 0 ]
	[[ "$output" == *"hello"* ]]
}

@test "elevate: non-root with only doas uses doas" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; id() { echo 1000; }; command() { [ \"\$2\" = sudo ] && return 1; builtin command \"\$@\"; }; elevate echo hello"
	[ "$status" -eq 0 ]
	[[ "$output" == *"hello"* ]]
}

@test "elevate: no sudo/doas errors" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; id() { echo 1000; }; command() { return 1; }; elevate echo hello"
	[ "$status" -eq 1 ]
}

@test "elevate: preserves exit code of wrapped command" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; id() { echo 0; }; elevate false"
	[ "$status" -eq 1 ]
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; id() { echo 0; }; elevate true"
	[ "$status" -eq 0 ]
}

@test "show_help: PNIX_LANG selects language" {
	local dir="$BATS_TEST_TMPDIR/help"
	mkdir -p "$dir"
	echo "VI HELP" >"$dir/pnix-test.vi.help"
	echo "EN HELP" >"$dir/pnix-test.en.help"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; PNIX_LANG=vi show_help pnix-test '$dir'"
	[[ "$output" == *"VI HELP"* ]]
}

@test "show_help: .pnix.config selects language" {
	local dir="$BATS_TEST_TMPDIR/help"
	mkdir -p "$dir"
	echo "VI HELP" >"$dir/pnix-test.vi.help"
	echo "EN HELP" >"$dir/pnix-test.en.help"
	printf 'PNIX_LANG=vi\n' >"$PNIX_ROOT/.pnix.config"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; unset PNIX_LANG LANG; show_help pnix-test '$dir'"
	[[ "$output" == *"VI HELP"* ]]
}

@test "show_help: .pnix.config normalizes the language code" {
	local dir="$BATS_TEST_TMPDIR/help"
	mkdir -p "$dir"
	echo "VI HELP" >"$dir/pnix-test.vi.help"
	echo "EN HELP" >"$dir/pnix-test.en.help"
	printf 'PNIX_LANG="vi_VN.UTF-8"\n' >"$PNIX_ROOT/.pnix.config"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; unset PNIX_LANG LANG; show_help pnix-test '$dir'"
	[[ "$output" == *"VI HELP"* ]]
}

@test "show_help: PNIX_LANG env overrides .pnix.config" {
	local dir="$BATS_TEST_TMPDIR/help"
	mkdir -p "$dir"
	echo "VI HELP" >"$dir/pnix-test.vi.help"
	echo "EN HELP" >"$dir/pnix-test.en.help"
	printf 'PNIX_LANG=vi\n' >"$PNIX_ROOT/.pnix.config"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; PNIX_LANG=en show_help pnix-test '$dir'"
	[[ "$output" == *"EN HELP"* ]]
}

@test "show_help: .pnix.config without PNIX_LANG falls back to en" {
	local dir="$BATS_TEST_TMPDIR/help"
	mkdir -p "$dir"
	echo "VI HELP" >"$dir/pnix-test.vi.help"
	echo "EN HELP" >"$dir/pnix-test.en.help"
	printf '# PNIX_LANG=vi\nSOMETHING_ELSE=1\n' >"$PNIX_ROOT/.pnix.config"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; unset PNIX_LANG LANG; show_help pnix-test '$dir'"
	[[ "$output" == *"EN HELP"* ]]
}

@test "show_help: system LANG no longer selects the language" {
	local dir="$BATS_TEST_TMPDIR/help"
	mkdir -p "$dir"
	echo "VI HELP" >"$dir/pnix-test.vi.help"
	echo "EN HELP" >"$dir/pnix-test.en.help"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; unset PNIX_LANG; LANG=vi_VN.UTF-8 show_help pnix-test '$dir'"
	[[ "$output" == *"EN HELP"* ]]
}

@test "pnix_config_get: parses KEY=VALUE lines, comments and quotes" {
	printf '# comment\nPNIX_LANG = "vi"\nACTION=install\n' >"$PNIX_ROOT/.pnix.config"
	[ "$(pnix_config_get PNIX_LANG)" = "vi" ]
	[ "$(pnix_config_get ACTION)" = "install" ]
	run pnix_config_get MISSING
	[ "$status" -eq 1 ]
	run pnix_config_get ""
	[ "$status" -eq 1 ]
	rm -f "$PNIX_ROOT/.pnix.config"
	run pnix_config_get PNIX_LANG
	[ "$status" -eq 1 ]
}

@test "pnix_config_get: last value wins and inline comments are ignored" {
	printf 'PNIX_LANG=vi\nPNIX_LANG=en # english please\n' >"$PNIX_ROOT/.pnix.config"
	[ "$(pnix_config_get PNIX_LANG)" = "en" ]
}

@test "show_help: strips the .sh suffix from the script name" {
	local dir="$BATS_TEST_TMPDIR/help"
	mkdir -p "$dir"
	echo "PNIX HELP" >"$dir/pnix-test.en.help"
	echo "BACKEND HELP" >"$dir/xbpsix-test.en.help"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; show_help pnix-test.sh '$dir' xbpsix-test.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"PNIX HELP"* ]]
	[[ "$output" == *"BACKEND HELP"* ]]
}

@test "show_help: running bin/<cmd>.sh directly prints frontend and backend help" {
	run "$PNIX_ROOT/bin/pnix-install.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"# pnix-install"* ]]
	[[ "$output" == *"# xbpsix-install"* ]]
}

@test "show_help: running a driver directly prints its own help" {
	run "$PNIX_ROOT/drivers/xbps/xbpsix-gc.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"# xbpsix-gc"* ]]
	[[ "$output" != *"No help file found"* ]]
}

@test "show_help: falls back to en when no lang set" {
	local dir="$BATS_TEST_TMPDIR/help"
	mkdir -p "$dir"
	echo "EN HELP" >"$dir/pnix-test.en.help"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; unset PNIX_LANG LANG; show_help pnix-test '$dir'"
	[[ "$output" == *"EN HELP"* ]]
}

@test "show_help: unknown language falls back to en" {
	local dir="$BATS_TEST_TMPDIR/help"
	mkdir -p "$dir"
	echo "EN HELP" >"$dir/pnix-test.en.help"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; PNIX_LANG=fr show_help pnix-test '$dir'"
	[[ "$output" == *"EN HELP"* ]]
}

@test "show_help: concatenates pnix and backend help" {
	local dir="$BATS_TEST_TMPDIR/help"
	mkdir -p "$dir"
	echo "PNIX HELP" >"$dir/pnix-test.en.help"
	echo "BACKEND HELP" >"$dir/xbpsix-test.en.help"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; show_help pnix-test '$dir' xbpsix-test"
	[[ "$output" == *"PNIX HELP"* ]]
	[[ "$output" == *"BACKEND HELP"* ]]
}

@test "show_help: missing help files errors" {
	local dir="$BATS_TEST_TMPDIR/help"
	mkdir -p "$dir"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; show_help pnix-missing '$dir'"
	[ "$status" -ne 0 ]
}

@test "show_help: backend-only help still prints" {
	local dir="$BATS_TEST_TMPDIR/help"
	mkdir -p "$dir"
	echo "BACKEND HELP" >"$dir/xbpsix-test.en.help"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; show_help pnix-missing '$dir' xbpsix-test"
	[[ "$output" == *"BACKEND HELP"* ]]
}

@test "elevate: passes multiple arguments" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; id() { echo 0; }; elevate echo a b c"
	[ "$status" -eq 0 ]
	[ "$output" = "a b c" ]
}

@test "pnix_pkg_name: prefixes with the ownership token" {
	[ "$(pnix_pkg_name xfce)" = "pnix-deadbeef00-xfce" ]
}

@test "pnix_pkg_name: is idempotent for the current token" {
	[ "$(pnix_pkg_name pnix-deadbeef00-xfce)" = "pnix-deadbeef00-xfce" ]
}

@test "pnix_pkg_name: rejects empty input" {
	run pnix_pkg_name ""
	[ "$status" -eq 1 ]
}

@test "pnix_pkg_name_matches: accepts the current token only" {
	pnix_pkg_name_matches pnix-deadbeef00-xfce
	! pnix_pkg_name_matches pnix-0123456789-xfce
	! pnix_pkg_name_matches xfce
}

@test "pnix_pkg_name_matches: any mode accepts foreign tokens" {
	pnix_pkg_name_matches pnix-0123456789-xfce any
	! pnix_pkg_name_matches xfce any
}

@test "pnix_token: prefers PNIX_TOKEN" {
	[ "$(pnix_token)" = "deadbeef00" ]
}

@test "pnix_token: reads the state file" {
	unset PNIX_TOKEN
	printf 'PNIX_TOKEN=0123456789\n' >"$PNIX_ROOT/.pnix.state"
	[ "$(pnix_token)" = "0123456789" ]
}

@test "pnix_token_ensure: creates a 10-hex token once" {
	unset PNIX_TOKEN
	rm -f "$PNIX_ROOT/.pnix.state"
	local first second
	first="$(pnix_token_ensure)"
	second="$(pnix_token_ensure)"
	[[ "$first" =~ ^[0-9a-f]{10}$ ]]
	[ "$first" = "$second" ]
	grep -q "^PNIX_TOKEN=$first$" "$PNIX_ROOT/.pnix.state"
}

@test "pnix_build_version: appends the build epoch" {
	[ "$(pnix_build_version 1.0_1)" = "1.0.1700000000" ]
	[ "$(pnix_version_base 1.0_1)" = "1.0" ]
	[ "$(pnix_version_rev 1.0_3)" = "3" ]
	[ "$(pnix_version_rev 1.0)" = "1" ]
}

@test "pnix_name_is_reserved: rejects pnix command names" {
	pnix_name_is_reserved gc
	pnix_name_is_reserved pnix-list
	pnix_name_is_reserved install
}

@test "pnix_name_is_reserved: accepts ordinary names" {
	! pnix_name_is_reserved xfce
	! pnix_name_is_reserved my-gc
}

@test "conf_name_is_valid: accepts lowercase package names" {
	conf_name_is_valid xfce
	conf_name_is_valid fcitx5-lotus
	conf_name_is_valid my_app.dev
	# 45 chars is the limit: "pnix-" + token (10) + "-" + NAME + "-rN" <= 64.
	conf_name_is_valid "$(printf 'a%.0s' $(seq 1 45))"
	! conf_name_is_valid "$(printf 'a%.0s' $(seq 1 46))"
}

@test "conf_name_is_valid: rejects names that collide with stage helpers" {
	! conf_name_is_valid foo-r1
	! conf_name_is_valid foo-r12
}

@test "pnix_pre_deps_stages: splits stages, drops comments and blanks" {
	run pnix_pre_deps_stages "$(printf '\n  # group 1\n  repo-a repo-b\n  ---\n\n  unrar\n')"
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = "$(printf '1\trepo-a repo-b')" ]
	[ "${lines[1]}" = "$(printf '2\tunrar')" ]
	[ "${#lines[@]}" -eq 2 ]
}

@test "pnix_pre_deps_stages: renumbers past empty stages" {
	run pnix_pre_deps_stages "$(printf -- '---\n---\nonly\n')"
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = "$(printf '1\tonly')" ]
	[ "${#lines[@]}" -eq 1 ]
}

@test "pnix_pre_deps_stages: empty input prints nothing" {
	run pnix_pre_deps_stages ""
	[ "$status" -eq 0 ]
	[ -z "$output" ]
}

@test "pnix_stage_pkg_name: appends the stage suffix" {
	[ "$(pnix_stage_pkg_name pnix-deadbeef00-xfce 2)" = "pnix-deadbeef00-xfce-r2" ]
}

@test "pnix_stage_parent: strips the stage suffix" {
	[ "$(pnix_stage_parent pnix-deadbeef00-xfce-r12)" = "pnix-deadbeef00-xfce" ]
	! pnix_stage_parent pnix-deadbeef00-xfce
}

@test "pnix_entry_conf: resolves directory and flat entries" {
	local dir="$BATS_TEST_TMPDIR/layout"
	mkdir -p "$dir/myapp"
	printf 'NAME=myapp\n' >"$dir/myapp/myapp.conf"
	printf 'NAME=flat\n' >"$dir/flat.conf"
	ln -s "$BATS_TEST_TMPDIR/missing" "$dir/broken"
	[ "$(pnix_entry_conf "$dir/myapp")" = "$dir/myapp/myapp.conf" ]
	[ "$(pnix_entry_conf "$dir/flat.conf")" = "$dir/flat.conf" ]
	run pnix_entry_conf "$dir/broken"
	[ "$status" -eq 1 ]
	run pnix_entry_conf "$dir/missing"
	[ "$status" -eq 1 ]
}

@test "pnix_profile_confs: lists directory and flat profiles, skips broken links" {
	local dir="$BATS_TEST_TMPDIR/profiles"
	mkdir -p "$dir/myapp"
	printf 'NAME=myapp\n' >"$dir/myapp/myapp.conf"
	printf 'NAME=flat\n' >"$dir/flat.conf"
	ln -s "$BATS_TEST_TMPDIR/missing" "$dir/broken"
	run pnix_profile_confs "$dir"
	[ "$status" -eq 0 ]
	[[ "$output" == *"$dir/myapp/myapp.conf"* ]]
	[[ "$output" == *"$dir/flat.conf"* ]]
	[[ "$output" != *"broken"* ]]
}

@test "pnix_conf_hooks/pnix_conf_stem: derive hooks path and name" {
	local conf="$BATS_TEST_TMPDIR/prof/xfce/xfce.conf"
	[ "$(pnix_conf_hooks "$conf")" = "$BATS_TEST_TMPDIR/prof/xfce/xfce-hooks.sh" ]
	[ "$(pnix_conf_stem "$conf")" = "xfce" ]
}

@test "pnix_update_requested: PNIX_UPDATE wins without prompting" {
	run env PNIX_UPDATE=1 bash -c "source '$PNIX_ROOT/utils/common.sh'; pnix_update_requested app"
	[ "$status" -eq 0 ]
	run env PNIX_UPDATE=0 bash -c "source '$PNIX_ROOT/utils/common.sh'; pnix_update_requested app"
	[ "$status" -eq 1 ]
}

@test "pnix_update_requested: non-interactive defaults to no" {
	run env -u PNIX_UPDATE PNIX_NO_PROMPT=1 \
		bash -c "source '$PNIX_ROOT/utils/common.sh'; pnix_update_requested app"
	[ "$status" -eq 1 ]
}

@test "pnix_update_requested: interactive prompt defaults to yes" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; unset PNIX_NO_PROMPT; export PNIX_UI=plain PNIX_ASSUME_TTY=1; printf '\n' | pnix_update_requested app"
	[ "$status" -eq 0 ]
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; unset PNIX_NO_PROMPT; export PNIX_UI=plain PNIX_ASSUME_TTY=1; printf 'y\n' | pnix_update_requested app"
	[ "$status" -eq 0 ]
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; unset PNIX_NO_PROMPT; export PNIX_UI=plain PNIX_ASSUME_TTY=1; printf 'n\n' | pnix_update_requested app"
	[ "$status" -eq 1 ]
}

@test "pnix_load_conf_hooks: sources the sibling hooks file" {
	local dir="$BATS_TEST_TMPDIR/prof/xfce" conf
	mkdir -p "$dir"
	conf="$dir/xfce.conf"
	printf 'NAME=xfce\n' >"$conf"
	run pnix_load_conf_hooks "$conf"
	[ "$status" -eq 1 ]
	printf 'post_install() { :; }\n' >"$dir/xfce-hooks.sh"
	run pnix_load_conf_hooks "$conf"
	[ "$status" -eq 0 ]
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; source '$conf'; pnix_load_conf_hooks '$conf'; declare -f post_install"
	[ "$status" -eq 0 ]
	[[ "$output" == *"post_install"* ]]
}

@test "pnix_bash_syntax_ok: accepts valid bash and rejects broken syntax" {
	local good="$BATS_TEST_TMPDIR/good.sh" bad="$BATS_TEST_TMPDIR/bad.sh"
	printf 'post_install() { echo ok; }\n' >"$good"
	printf 'post_install() { echo broken\n' >"$bad"
	run pnix_bash_syntax_ok "$good"
	[ "$status" -eq 0 ]
	run pnix_bash_syntax_ok "$bad"
	[ "$status" -ne 0 ]
	run pnix_bash_syntax_ok "$BATS_TEST_TMPDIR/missing.sh"
	[ "$status" -eq 1 ]
}

@test "conf_name_is_valid: rejects bad names" {
	! conf_name_is_valid "My App"
	! conf_name_is_valid ""
	! conf_name_is_valid "-leading"
	! conf_name_is_valid gc
}

@test "pnix_license_is_valid: accepts SPDX identifiers" {
	pnix_license_is_valid CC0-1.0
	pnix_license_is_valid MPL-2.0
	pnix_license_is_valid GPL-3.0-or-later
	pnix_license_is_valid MIT
}

@test "pnix_license_is_valid: rejects expressions and blanks" {
	! pnix_license_is_valid ""
	! pnix_license_is_valid "GPL-3.0-or-later OR MIT"
	! pnix_license_is_valid "GPL/3"
	! pnix_license_is_valid " GPL-3.0-or-later"
}

@test "pnix_conf_digest: stable for same content, changes with content" {
	local f="$BATS_TEST_TMPDIR/p.conf" a b
	printf 'NAME=x\n' >"$f"
	a="$(pnix_conf_digest "$f")"
	b="$(pnix_conf_digest "$f")"
	[ -n "$a" ]
	[ "$a" = "$b" ]
	printf 'NAME=y\n' >"$f"
	[ "$(pnix_conf_digest "$f")" != "$a" ]
}

@test "pnix_record_set/get: round-trip, preserve token, replace own record" {
	printf 'PNIX_TOKEN=deadbeef00\n' >"$PNIX_ROOT/.pnix.state"
	pnix_record_set pkg-a abc 1.0
	pnix_record_set pkg-b def 2.0
	[ "$(pnix_record_get pkg-a)" = "abc 1.0" ]
	[ "$(pnix_record_get pkg-b)" = "def 2.0" ]
	run pnix_record_get missing
	[ "$status" -eq 1 ]
	grep -q '^PNIX_TOKEN=deadbeef00$' "$PNIX_ROOT/.pnix.state"
	pnix_record_set pkg-a xyz 1.1
	[ "$(pnix_record_get pkg-a)" = "xyz 1.1" ]
	[ "$(grep -c 'BUILD pkg-a ' "$PNIX_ROOT/.pnix.state")" -eq 1 ]
}

@test "pnix_record_del: drops only the given record and keeps the token" {
	printf 'PNIX_TOKEN=deadbeef00\n' >"$PNIX_ROOT/.pnix.state"
	pnix_record_set pkg-a abc 1.0
	pnix_record_set pkg-b def 2.0
	run pnix_record_del pkg-a
	[ "$status" -eq 0 ]
	run pnix_record_get pkg-a
	[ "$status" -eq 1 ]
	[ "$(pnix_record_get pkg-b)" = "def 2.0" ]
	grep -q '^PNIX_TOKEN=deadbeef00$' "$PNIX_ROOT/.pnix.state"
	! grep -q 'BUILD pkg-a ' "$PNIX_ROOT/.pnix.state"
}

@test "pnix_record_del: keeps stage records of another package" {
	printf 'PNIX_TOKEN=deadbeef00\n' >"$PNIX_ROOT/.pnix.state"
	pnix_record_set pkg-a abc 1.0
	pnix_record_set pkg-a-r1 def 1.0
	pnix_record_del pkg-a
	[ "$(pnix_record_get pkg-a-r1)" = "def 1.0" ]
}

@test "pnix_record_del: unknown package or missing state is a no-op" {
	local before
	printf 'PNIX_TOKEN=deadbeef00\n' >"$PNIX_ROOT/.pnix.state"
	pnix_record_set pkg-b def 2.0
	before="$(cat "$PNIX_ROOT/.pnix.state")"
	run pnix_record_del pkg-missing
	[ "$status" -eq 0 ]
	[ "$(cat "$PNIX_ROOT/.pnix.state")" = "$before" ]
	rm -f "$PNIX_ROOT/.pnix.state"
	run pnix_record_del pkg-b
	[ "$status" -eq 0 ]
	[ ! -e "$PNIX_ROOT/.pnix.state" ]
}

@test "pnix_record_del: rejects an empty package name" {
	run pnix_record_del ""
	[ "$status" -eq 1 ]
}

@test "pnix_require_nonroot: rejects root unless PNIX_ALLOW_ROOT=1" {
	run env PNIX_FAKE_UID=0 bash -c "source '$PNIX_ROOT/utils/common.sh'; pnix_require_nonroot"
	[ "$status" -ne 0 ]
	run env PNIX_FAKE_UID=0 PNIX_ALLOW_ROOT=1 bash -c "source '$PNIX_ROOT/utils/common.sh'; pnix_require_nonroot"
	[ "$status" -eq 0 ]
	run env PNIX_FAKE_UID=1000 bash -c "source '$PNIX_ROOT/utils/common.sh'; pnix_require_nonroot"
	[ "$status" -eq 0 ]
}

@test "pnix_conf_has_inline_hooks: detects only real function definitions" {
	local conf="$BATS_TEST_TMPDIR/inline.conf"
	printf 'NAME=x\n# post_install() { echo commented; }\n' >"$conf"
	run pnix_conf_has_inline_hooks "$conf"
	[ "$status" -eq 1 ]
	printf 'post_install() { echo ok; }\n' >>"$conf"
	run pnix_conf_has_inline_hooks "$conf"
	[ "$status" -eq 0 ]
	printf 'post_remove () { :; }\n' >>"$conf"
	run pnix_conf_has_inline_hooks "$conf"
	[ "$status" -eq 0 ]
	run pnix_conf_has_inline_hooks "$BATS_TEST_TMPDIR/missing.conf"
	[ "$status" -eq 1 ]
}

@test "pnix_profile_digest: stable per content and changes with hooks" {
	local dir="$BATS_TEST_TMPDIR/prof/xfce" conf
	mkdir -p "$dir"
	conf="$dir/xfce.conf"
	printf 'NAME=xfce\n' >"$conf"
	a="$(pnix_profile_digest "$conf")"
	b="$(pnix_profile_digest "$conf")"
	[ -n "$a" ]
	[ "$a" = "$b" ]
	printf 'post_install() { :; }\n' >"$dir/xfce-hooks.sh"
	c="$(pnix_profile_digest "$conf")"
	[ "$c" != "$a" ]
	printf '# hook note\npost_install() { :; }\n' >"$dir/xfce-hooks.sh"
	[ "$(pnix_profile_digest "$conf")" != "$c" ]
}

@test "pnix_profile_digest: changes when an asset changes" {
	local dir="$BATS_TEST_TMPDIR/prof/xfce" conf a b
	mkdir -p "$dir/assets"
	conf="$dir/xfce.conf"
	printf 'NAME=xfce\n' >"$conf"
	printf 'one\n' >"$dir/assets/tool.sh"
	a="$(pnix_profile_digest "$conf")"
	b="$(pnix_profile_digest "$conf")"
	[ -n "$a" ]
	[ "$a" = "$b" ]
	printf 'two\n' >"$dir/assets/tool.sh"
	[ "$(pnix_profile_digest "$conf")" != "$a" ]
	printf 'three\n' >"$dir/assets/extra.sh"
	[ "$(pnix_profile_digest "$conf")" != "$b" ]
}

@test "pnix_profile_digest: ignores assets for a flat profile" {
	local dir="$BATS_TEST_TMPDIR/prof" conf a
	mkdir -p "$dir/assets"
	conf="$dir/xfce.conf"
	printf 'NAME=xfce\n' >"$conf"
	printf 'one\n' >"$dir/assets/tool.sh"
	a="$(pnix_profile_digest "$conf")"
	printf 'two\n' >"$dir/assets/tool.sh"
	[ "$(pnix_profile_digest "$conf")" = "$a" ]
}

@test "pnix_assets_digest: ignores symlinks" {
	local dir="$BATS_TEST_TMPDIR/prof/xfce/assets" a
	mkdir -p "$dir"
	printf 'one\n' >"$dir/tool.sh"
	printf 'outside\n' >"$BATS_TEST_TMPDIR/outside.txt"
	ln -s "$BATS_TEST_TMPDIR/outside.txt" "$dir/link"
	a="$(pnix_assets_digest "$dir")"
	[ -n "$a" ]
	printf 'changed\n' >"$BATS_TEST_TMPDIR/outside.txt"
	[ "$(pnix_assets_digest "$dir")" = "$a" ]
}

@test "pnix_src_deps_list: strips comments, dedupes and validates names" {
	run pnix_src_deps_list "$(printf 'brave-bin google-chrome\n# note\nbrave-bin\n')"
	[ "$status" -eq 0 ]
	[ "$(printf '%s\n' "$output" | wc -l)" -eq 2 ]
	[[ "$output" == *"brave-bin"* ]]
	[[ "$output" == *"google-chrome"* ]]
	run pnix_src_deps_list "brave-bin>=1"
	[ "$status" -eq 1 ]
	run pnix_src_deps_list "Bad Name"
	[ "$status" -eq 1 ]
}

@test "pnix_src_record_set/get/del: independent from BUILD records" {
	printf 'PNIX_TOKEN=deadbeef00\n' >"$PNIX_ROOT/.pnix.state"
	pnix_record_set pnix-tok-xfce aaa 1.0
	pnix_src_record_set brave-bin 1.2.3 /repo/nonfree
	[ "$(pnix_src_record_get brave-bin)" = "1.2.3 /repo/nonfree" ]
	[ "$(pnix_record_get pnix-tok-xfce)" = "aaa 1.0" ]
	run pnix_src_record_get pnix-tok-xfce
	[ "$status" -eq 1 ]
	pnix_src_record_del brave-bin
	run pnix_src_record_get brave-bin
	[ "$status" -eq 1 ]
	[ "$(pnix_record_get pnix-tok-xfce)" = "aaa 1.0" ]
	grep -q '^PNIX_TOKEN=deadbeef00$' "$PNIX_ROOT/.pnix.state"
}

@test "pnix_reject_recursive_flags: rejects dangerous backend flags" {
	run pnix_reject_recursive_flags xbps -R
	[ "$status" -eq 1 ]
	run pnix_reject_recursive_flags xbps -Rns
	[ "$status" -eq 1 ]
	run pnix_reject_recursive_flags xbps --recursive
	[ "$status" -eq 1 ]
	run pnix_reject_recursive_flags xbps -y -v
	[ "$status" -eq 0 ]
	run pnix_reject_recursive_flags pacman -Rs
	[ "$status" -eq 1 ]
	run pnix_reject_recursive_flags pacman -Rns
	[ "$status" -eq 1 ]
	run pnix_reject_recursive_flags pacman -Rn --noconfirm
	[ "$status" -eq 0 ]
	run pnix_reject_recursive_flags apt --autoremove
	[ "$status" -eq 1 ]
	run pnix_reject_recursive_flags apt --yes
	[ "$status" -eq 0 ]
}

@test "pnix_setting: env > .pnix.config > default" {
	printf 'PNIX_TEST_KEY=from-config\n' >"$PNIX_ROOT/.pnix.config"
	[ "$(pnix_setting PNIX_TEST_KEY fallback)" = "from-config" ]
	[ "$(PNIX_TEST_KEY=from-env pnix_setting PNIX_TEST_KEY fallback)" = "from-env" ]
	[ "$(pnix_setting PNIX_MISSING_KEY fallback)" = "fallback" ]
}

@test "pnix_config_set: updates a key and preserves comments and other keys" {
	cat >"$PNIX_ROOT/.pnix.local.config" <<'CFG'
# keep me
PNIX_LANG=en
PNIX_EDITOR=vim
CFG
	pnix_config_set PNIX_EDITOR nano
	[ "$(pnix_config_get PNIX_EDITOR)" = "nano" ]
	[ "$(pnix_config_get PNIX_LANG)" = "en" ]
	grep -q '^# keep me$' "$PNIX_ROOT/.pnix.local.config"
	[ "$(grep -c '^PNIX_EDITOR=' "$PNIX_ROOT/.pnix.local.config")" -eq 1 ]
}

@test "pnix_config_set: uncomments a key" {
	printf '# PNIX_LANG=en\n# note\n' >"$PNIX_ROOT/.pnix.local.config"
	pnix_config_set PNIX_LANG vi
	[ "$(pnix_config_get PNIX_LANG)" = "vi" ]
	grep -q '^# note$' "$PNIX_ROOT/.pnix.local.config"
}

@test "pnix_config_set: appends a missing key" {
	printf 'PNIX_LANG=en\n' >"$PNIX_ROOT/.pnix.local.config"
	pnix_config_set PNIX_EDITOR vim
	tail -n 1 "$PNIX_ROOT/.pnix.local.config" | grep -qx 'PNIX_EDITOR=vim'
}

@test "pnix_config_set: an empty value comments the key out" {
	printf 'PNIX_EDITOR=vim\nPNIX_LANG=en\n' >"$PNIX_ROOT/.pnix.local.config"
	pnix_config_set PNIX_EDITOR ""
	run pnix_config_get PNIX_EDITOR
	[ "$status" -eq 1 ]
	grep -q '^# PNIX_EDITOR=$' "$PNIX_ROOT/.pnix.local.config"
	[ "$(pnix_config_get PNIX_LANG)" = "en" ]
}

@test "pnix_config_set: rejects unsafe key names" {
	run pnix_config_set 'BAD KEY' value
	[ "$status" -eq 1 ]
	run pnix_config_set '1KEY' value
	[ "$status" -eq 1 ]
}

@test "pnix_config_set: keeps the file mode" {
	printf 'PNIX_LANG=en\n' >"$PNIX_ROOT/.pnix.local.config"
	chmod 600 "$PNIX_ROOT/.pnix.local.config"
	pnix_config_set PNIX_LANG vi
	[ "$(stat -c %a "$PNIX_ROOT/.pnix.local.config")" = "600" ]
}

@test "pnix_detect_editors: filters by PATH and keeps list order" {
	list="$BATS_TEST_TMPDIR/editors.list"
	fake="$BATS_TEST_TMPDIR/fakebin"
	mkdir -p "$fake"
	printf '#!/bin/sh\nexit 0\n' >"$fake/vim"
	printf '#!/bin/sh\nexit 0\n' >"$fake/nano"
	chmod +x "$fake/vim" "$fake/nano"
	cat >"$list" <<'LIST'
# comment
nano|GNU nano|simple
vim|Vim|modal
nvim|Neovim|modal
LIST
	run env PATH="$fake" "$BASH" -c "source '$PNIX_ROOT/utils/common.sh'; pnix_detect_editors '$list'"
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = "nano|GNU nano|simple" ]
	[ "${lines[1]}" = "vim|Vim|modal" ]
	[ "${#lines[@]}" -eq 2 ]
}

@test "pnix_bundled_micro: finds the architecture slot, then the flat slot" {
	arch="$(uname -m)"
	mkdir -p "$PNIX_ROOT/vendor/micro/$arch"
	printf '#!/bin/sh\nexit 0\n' >"$PNIX_ROOT/vendor/micro/$arch/micro"
	chmod +x "$PNIX_ROOT/vendor/micro/$arch/micro"
	[ "$(pnix_bundled_micro)" = "$PNIX_ROOT/vendor/micro/$arch/micro" ]
	rm -f "$PNIX_ROOT/vendor/micro/$arch/micro"
	run pnix_bundled_micro
	[ "$status" -eq 1 ]
	mkdir -p "$PNIX_ROOT/vendor/micro"
	printf '#!/bin/sh\nexit 0\n' >"$PNIX_ROOT/vendor/micro/micro"
	chmod +x "$PNIX_ROOT/vendor/micro/micro"
	[ "$(pnix_bundled_micro)" = "$PNIX_ROOT/vendor/micro/micro" ]
}

@test "pnix_cleanup_tmpdir: ignores empty, missing and unrelated paths" {
	run pnix_cleanup_tmpdir ""
	[ "$status" -eq 0 ]
	run pnix_cleanup_tmpdir "/tmp/does-not-exist-pnix"
	[ "$status" -eq 0 ]
	mkdir -p "$BATS_TEST_TMPDIR/keep-me"
	pnix_cleanup_tmpdir "$BATS_TEST_TMPDIR/keep-me"
	[ -d "$BATS_TEST_TMPDIR/keep-me" ]
	pnix_cleanup_tmpdir "."
	[ -d "$WORK" ]
	pnix_cleanup_tmpdir "/"
	[ -d "/" ]
}

@test "pnix_cleanup_tmpdir: removes only mktemp pnix-build directories" {
	dir="$BATS_TEST_TMPDIR/pnix-build-test"
	mkdir -p "$dir/sub"
	touch "$dir/sub/file"
	pnix_cleanup_tmpdir "$dir"
	[ ! -e "$dir" ]
}

@test "pnix_conf_field: reads a field without leaking variables" {
	conf="$BATS_TEST_TMPDIR/sample.conf"
	cat >"$conf" <<'CONF'
NAME="sample"
WARNING="first line
second line"
HOOKS=false
CONF
	[ "$(pnix_conf_field "$conf" HOOKS)" = "false" ]
	[[ "$(pnix_conf_field "$conf" WARNING)" == *"second line"* ]]
	[ "$(pnix_conf_field "$conf" MISSING)" = "" ]
	[ -z "${HOOKS:-}" ]
	[ -z "${NAME:-}" ]
}

@test "pnix_hooks_setting_valid: accepts true/false spellings only" {
	for v in '' true TRUE 1 yes on false FALSE 0 no off; do
		pnix_hooks_setting_valid "$v"
	done
	run pnix_hooks_setting_valid maybe
	[ "$status" -eq 1 ]
}

@test "pnix_hooks_enabled: defaults on, false variants off, env wins" {
	unset PNIX_NO_HOOKS
	pnix_hooks_enabled ""
	pnix_hooks_enabled true
	pnix_hooks_enabled maybe
	for v in false FALSE 0 no NO off OFF; do
		run pnix_hooks_enabled "$v"
		[ "$status" -eq 1 ]
	done
	run env PNIX_NO_HOOKS=1 bash -c "source '$PNIX_ROOT/utils/common.sh'; pnix_hooks_enabled true"
	[ "$status" -eq 1 ]
}

@test "pnix_conf_has_hooks: detects inline and hooks-file functions" {
	conf="$BATS_TEST_TMPDIR/sample.conf"
	printf 'NAME=sample\n' >"$conf"
	run pnix_conf_has_hooks "$conf"
	[ "$status" -eq 1 ]
	printf 'post_install() { :; }\n' >>"$conf"
	pnix_conf_has_hooks "$conf"
	printf 'NAME=sample\n' >"$conf"
	printf 'post_remove() { :; }\n' >"$BATS_TEST_TMPDIR/sample-hooks.sh"
	pnix_conf_has_hooks "$conf"
	printf 'echo nothing\n' >"$BATS_TEST_TMPDIR/sample-hooks.sh"
	run pnix_conf_has_hooks "$conf"
	[ "$status" -eq 1 ]
}

@test "pnix_print_warning: prefixes every non-empty line" {
	run pnix_print_warning "first
second"
	[ "$status" -eq 0 ]
	[[ "$output" == *"[WARN] first"* ]]
	[[ "$output" == *"[WARN] second"* ]]
	run pnix_print_warning ""
	[ -z "$output" ]
}

@test "pnix_config_set: creates the local file from the template and leaves it untouched" {
	printf '# template\nPNIX_LANG=en\n' >"$PNIX_ROOT/.pnix.config"
	pnix_config_set PNIX_LANG vi
	[ "$(pnix_config_get PNIX_LANG)" = "vi" ]
	grep -q '^# template$' "$PNIX_ROOT/.pnix.local.config"
	grep -qx 'PNIX_LANG=en' "$PNIX_ROOT/.pnix.config"
}

@test "pnix_config_get: local is authoritative when present" {
	printf 'PNIX_LANG=en\nPNIX_EDITOR=nano\n' >"$PNIX_ROOT/.pnix.config"
	printf 'PNIX_LANG=vi\n' >"$PNIX_ROOT/.pnix.local.config"
	[ "$(pnix_config_get PNIX_LANG)" = "vi" ]
	run pnix_config_get PNIX_EDITOR
	[ "$status" -eq 1 ]
}

@test "pnix_config_get: falls back to the template when local is missing" {
	printf 'PNIX_LANG=en\n' >"$PNIX_ROOT/.pnix.config"
	rm -f "$PNIX_ROOT/.pnix.local.config"
	[ "$(pnix_config_get PNIX_LANG)" = "en" ]
}

@test "pnix_config_ensure: creates the local file once" {
	printf '# template\nPNIX_LANG=en\n' >"$PNIX_ROOT/.pnix.config"
	pnix_config_ensure
	grep -q '^# template$' "$PNIX_ROOT/.pnix.local.config"
	printf 'PNIX_LANG=vi\n' >"$PNIX_ROOT/.pnix.local.config"
	pnix_config_ensure
	[ "$(pnix_config_get PNIX_LANG)" = "vi" ]
}

@test "bootstrap: external symlink outside PNIX_ROOT resolves PNIX_ROOT accurately" {
	mkdir -p "$BATS_TEST_TMPDIR/ext-bin"
	ln -s "$PNIX_ROOT/bin/pnix-list.sh" "$BATS_TEST_TMPDIR/ext-bin/pnix-list"
	run env -u PNIX_ROOT "$BATS_TEST_TMPDIR/ext-bin/pnix-list" --help
	[ "$status" -eq 0 ]
	[[ "$output" == *"Usage:"* || "$output" == *"pnix-list"* ]]
}
