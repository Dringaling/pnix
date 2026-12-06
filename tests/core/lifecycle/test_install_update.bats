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
	export PNIX_UI=plain
}

teardown() {
	pnix_test_assert_clean_repo
}

make_conf() {
	local path="$1" name="${2:-myapp}" extra="${3:-}"
	cat >"$path" <<EOF
NAME=$name
VERSION="1.0"
DESC="test profile"
DEPS="dep-a dep-b"
TAGS="pnix metapackage"
$extra
EOF
}

mark_installed() {
	export MOCK_PKG_INSTALLED=1
	export MOCK_PKG_VERSION="1.0.1700000000_1"
}

new_args() {
	tail -n +$(($1 + 1)) "$BATS_TEST_TMPDIR/backend-args"
}

@test "update: --update refreshes an unchanged profile without rebuilding" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	mark_installed
	local before after
	before="$(wc -l <"$BATS_TEST_TMPDIR/backend-args")"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf" --update
	[ "$status" -eq 0 ]
	after="$BATS_TEST_TMPDIR/after"
	new_args "$before" >"$after"
	! grep -q 'xbps-create' "$after"
	! grep -q 'xbps-rindex' "$after"
	grep -q 'xbps-install -Suy' "$after"
	! grep -Eq 'xbps-install .* pnix-deadbeef00-myapp$' "$after"
	[[ "$output" == *"Updating installed packages"* ]]
	[[ "$output" == *"Installed packages updated"* ]]
}

@test "update: -y enables the update without a prompt" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	mark_installed
	local before after
	before="$(wc -l <"$BATS_TEST_TMPDIR/backend-args")"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf" -y
	[ "$status" -eq 0 ]
	after="$BATS_TEST_TMPDIR/after"
	new_args "$before" >"$after"
	grep -q 'xbps-install -Suy' "$after"
	! grep -q 'xbps-create' "$after"
	[[ "$output" != *"Update installed packages?"* ]]
}

@test "update: backend -Suf refreshes an unchanged profile" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	mark_installed
	local before after
	before="$(wc -l <"$BATS_TEST_TMPDIR/backend-args")"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf" -- -Suf
	[ "$status" -eq 0 ]
	after="$BATS_TEST_TMPDIR/after"
	new_args "$before" >"$after"
	grep -q -- '-Suf' "$after"
	grep -q 'xbps-install -Suy' "$after"
	! grep -q 'xbps-create' "$after"
}

@test "update: unchanged profile without flags still skips non-interactively" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	mark_installed
	local before after
	before="$(wc -l <"$BATS_TEST_TMPDIR/backend-args")"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	after="$BATS_TEST_TMPDIR/after"
	new_args "$before" >"$after"
	[ ! -s "$after" ]
	[[ "$output" == *"up to date"* ]]
}

@test "update: interactive prompt defaults to yes" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	mark_installed
	printf '\n' >"$BATS_TEST_TMPDIR/input"
	local before after
	before="$(wc -l <"$BATS_TEST_TMPDIR/backend-args")"
	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 PNIX_UI=plain \
		"$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf" <"$BATS_TEST_TMPDIR/input"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Update installed packages? [Y/n]"* ]]
	after="$BATS_TEST_TMPDIR/after"
	new_args "$before" >"$after"
	grep -q 'xbps-install -Suy' "$after"
}

@test "update: interactive prompt accepts y" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	mark_installed
	printf 'y\n' >"$BATS_TEST_TMPDIR/input"
	local before after
	before="$(wc -l <"$BATS_TEST_TMPDIR/backend-args")"
	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 PNIX_UI=plain \
		"$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf" <"$BATS_TEST_TMPDIR/input"
	[ "$status" -eq 0 ]
	after="$BATS_TEST_TMPDIR/after"
	new_args "$before" >"$after"
	grep -q 'xbps-install -Suy' "$after"
}

@test "update: interactive prompt accepts n and skips" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	mark_installed
	printf 'n\n' >"$BATS_TEST_TMPDIR/input"
	local before after
	before="$(wc -l <"$BATS_TEST_TMPDIR/backend-args")"
	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 PNIX_UI=plain \
		"$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf" <"$BATS_TEST_TMPDIR/input"
	[ "$status" -eq 0 ]
	after="$BATS_TEST_TMPDIR/after"
	new_args "$before" >"$after"
	[ ! -s "$after" ]
	[[ "$output" == *"up to date"* ]]
}

@test "update: --assume-no wins over -y and --update" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	mark_installed
	local before after
	before="$(wc -l <"$BATS_TEST_TMPDIR/backend-args")"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf" -y --assume-no
	[ "$status" -eq 0 ]
	after="$BATS_TEST_TMPDIR/after"
	new_args "$before" >"$after"
	[ ! -s "$after" ]
	[[ "$output" == *"up to date"* ]]
	before="$(wc -l <"$BATS_TEST_TMPDIR/backend-args")"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf" --update --assume-no
	[ "$status" -eq 0 ]
	new_args "$before" >"$after"
	[ ! -s "$after" ]
}

@test "update: PNIX_UPDATE=0 wins over backend -Suf" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	mark_installed
	local before after
	before="$(wc -l <"$BATS_TEST_TMPDIR/backend-args")"
	run env PNIX_UPDATE=0 "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf" -- -Suf
	[ "$status" -eq 0 ]
	after="$BATS_TEST_TMPDIR/after"
	new_args "$before" >"$after"
	[ ! -s "$after" ]
	[[ "$output" == *"up to date"* ]]
}

@test "update: REPOS is passed to the update-only transaction" {
	make_conf "$WORK/myapp.conf" myapp 'REPOS="https://repo.example/x86_64"'
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	mark_installed
	local before after
	before="$(wc -l <"$BATS_TEST_TMPDIR/backend-args")"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf" --update
	[ "$status" -eq 0 ]
	after="$BATS_TEST_TMPDIR/after"
	new_args "$before" >"$after"
	grep -q -- '--repository=https://repo.example/x86_64' "$after"
	! grep -q -- '--repository=.*pnix-build' "$after"
}

@test "update: a failed update exits non-zero and keeps the record" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	mark_installed
	local before_rec
	before_rec="$(grep '^BUILD pnix-deadbeef00-myapp ' "$PNIX_ROOT/.pnix.state")"
	run env MOCK_FAIL_MATCH=-Suy \
		"$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf" --update
	[ "$status" -ne 0 ]
	[ "$(grep '^BUILD pnix-deadbeef00-myapp ' "$PNIX_ROOT/.pnix.state")" = "$before_rec" ]
}

@test "update: a changed profile rebuilds instead of update-only" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	mark_installed
	sed -i 's/^DEPS=.*/DEPS="dep-a"/' "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf"
	local before after
	before="$(wc -l <"$BATS_TEST_TMPDIR/backend-args")"
	run env PNIX_UPDATE=1 "$PNIX_ROOT/bin/pnix-install.sh" myapp
	[ "$status" -eq 0 ]
	after="$BATS_TEST_TMPDIR/after"
	new_args "$before" >"$after"
	grep -q 'xbps-create' "$after"
	grep -Eq 'xbps-install .* pnix-deadbeef00-myapp$' "$after"
}

@test "update: a fresh profile installs without an update prompt" {
	make_conf "$WORK/myapp.conf"
	run env PNIX_UPDATE=1 "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[[ "$output" != *"Update installed packages?"* ]]
	grep -q 'xbps-create' "$BATS_TEST_TMPDIR/backend-args"
}

@test "update: -a -y updates every unchanged profile" {
	make_conf "$PNIX_ROOT/profiles/void/a.conf" a
	make_conf "$PNIX_ROOT/profiles/void/b.conf" b
	run "$PNIX_ROOT/bin/pnix-install.sh" -a
	[ "$status" -eq 0 ]
	mark_installed
	local before after
	before="$(wc -l <"$BATS_TEST_TMPDIR/backend-args")"
	run "$PNIX_ROOT/bin/pnix-install.sh" -a -y
	[ "$status" -eq 0 ]
	after="$BATS_TEST_TMPDIR/after"
	new_args "$before" >"$after"
	[ "$(grep -c 'xbps-create' "$after" || true)" -eq 0 ]
	[ "$(grep -c 'xbps-install -Suy' "$after")" -eq 2 ]
	! grep -Eq 'xbps-install .* pnix-deadbeef00-(a|b)$' "$after"
}

@test "update: update-only does not run upgrade hooks" {
	make_conf "$WORK/myapp.conf"
	cat >"$WORK/myapp-hooks.sh" <<EOF
pre_upgrade() { touch "$BATS_TEST_TMPDIR/pre_upgrade_ran"; }
post_upgrade() { touch "$BATS_TEST_TMPDIR/post_upgrade_ran"; }
EOF
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	rm -f "$BATS_TEST_TMPDIR/pre_upgrade_ran" "$BATS_TEST_TMPDIR/post_upgrade_ran"
	mark_installed
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf" --update
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/pre_upgrade_ran" ]
	[ ! -e "$BATS_TEST_TMPDIR/post_upgrade_ran" ]
}

@test "update: -- -S and -- -f alone do not enable update" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	mark_installed
	local before after
	before="$(wc -l <"$BATS_TEST_TMPDIR/backend-args")"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf" -- -S
	[ "$status" -eq 0 ]
	after="$BATS_TEST_TMPDIR/after"
	new_args "$before" >"$after"
	[ ! -s "$after" ]
	before="$(wc -l <"$BATS_TEST_TMPDIR/backend-args")"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf" -- -f
	[ "$status" -eq 0 ]
	new_args "$before" >"$after"
	[ ! -s "$after" ]
}

@test "update: -- --update enables update" {
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	mark_installed
	local before after
	before="$(wc -l <"$BATS_TEST_TMPDIR/backend-args")"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf" -- --update
	[ "$status" -eq 0 ]
	after="$BATS_TEST_TMPDIR/after"
	new_args "$before" >"$after"
	grep -q 'xbps-install -Suy' "$after"
}

@test "update: apt uses apt-get update and upgrade" {
	make_conf "$WORK/app.conf" app
	run env PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt \
		"$PNIX_ROOT/drivers/apt/aptix-install.sh" "$WORK/app.conf"
	[ "$status" -eq 0 ]
	export MOCK_PKG_INSTALLED=1 MOCK_PKG_VERSION="1.0.1700000000"
	local before after
	before="$(wc -l <"$BATS_TEST_TMPDIR/backend-args")"
	run env PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt PNIX_UPDATE=1 \
		"$PNIX_ROOT/drivers/apt/aptix-install.sh" "$WORK/app.conf"
	[ "$status" -eq 0 ]
	after="$BATS_TEST_TMPDIR/after"
	new_args "$before" >"$after"
	! grep -q 'equivs-build' "$after"
	grep -q 'apt-get update -y' "$after"
	grep -q 'apt-get upgrade -y' "$after"
}

@test "update: pacman uses pacman -Syu" {
	make_conf "$WORK/app.conf" app
	run env PNIX_FORCE_DISTRO=arch PNIX_FORCE_BACKEND=pacman \
		"$PNIX_ROOT/drivers/pacman/pacmanix-install.sh" "$WORK/app.conf"
	[ "$status" -eq 0 ]
	export MOCK_PKG_INSTALLED=1 MOCK_PKG_VERSION="1.0.1700000000"
	local before after
	before="$(wc -l <"$BATS_TEST_TMPDIR/backend-args")"
	run env PNIX_FORCE_DISTRO=arch PNIX_FORCE_BACKEND=pacman PNIX_UPDATE=1 \
		"$PNIX_ROOT/drivers/pacman/pacmanix-install.sh" "$WORK/app.conf"
	[ "$status" -eq 0 ]
	after="$BATS_TEST_TMPDIR/after"
	new_args "$before" >"$after"
	! grep -q 'makepkg' "$after"
	grep -q 'pacman -Syu --noconfirm' "$after"
}
