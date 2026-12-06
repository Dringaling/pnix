#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Backend query drivers: installed versions and manually installed packages.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	STUB="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB"
	export PATH="$STUB:$PATH"
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "query xbps: --installed splits multi-hyphen names and versions" {
	cat >"$STUB/xbps-query" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  -l)
    printf 'ii foo-1.0_1 Foo package\n'
    printf 'ii fcitx5-lotus-0.9.4_1 Input method\n'
    printf 'ii broken\n'
    ;;
  *) exit 1 ;;
esac
EOF
	chmod +x "$STUB/xbps-query"
	run "$PNIX_ROOT/drivers/xbps/xbpsix-query.sh" --installed
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = $'foo\t1.0_1' ]
	[ "${lines[1]}" = $'fcitx5-lotus\t0.9.4_1' ]
	[ "${lines[2]}" = $'broken\t-' ]
}

@test "query xbps: --manual lists manual packages" {
	cat >"$STUB/xbps-query" <<'EOF'
#!/usr/bin/env bash
[ "$1" = "-m" ] || exit 1
printf 'foo\nbar\n'
EOF
	chmod +x "$STUB/xbps-query"
	run "$PNIX_ROOT/drivers/xbps/xbpsix-query.sh" --manual
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = "foo" ]
	[ "${lines[1]}" = "bar" ]
}

@test "query apt: --installed keeps only installed packages" {
	cat >"$STUB/dpkg-query" <<'EOF'
#!/usr/bin/env bash
printf 'foo\t1.0-1\tii \n'
printf 'removed\t2.0-1\trc \n'
EOF
	chmod +x "$STUB/dpkg-query"
	run "$PNIX_ROOT/drivers/apt/aptix-query.sh" --installed
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = $'foo\t1.0-1' ]
	[ "${#lines[@]}" -eq 1 ]
}

@test "query apt: --manual uses apt-mark" {
	cat >"$STUB/apt-mark" <<'EOF'
#!/usr/bin/env bash
[ "$1" = "showmanual" ] || exit 1
printf 'foo\nbar\n'
EOF
	chmod +x "$STUB/apt-mark"
	run "$PNIX_ROOT/drivers/apt/aptix-query.sh" --manual
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = "foo" ]
	[ "${lines[1]}" = "bar" ]
}

@test "query pacman: --installed prints name and version" {
	cat >"$STUB/pacman" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  -Q) printf 'foo 1.0-1\nbar 2.0-1\n' ;;
  *) exit 1 ;;
esac
EOF
	chmod +x "$STUB/pacman"
	run "$PNIX_ROOT/drivers/pacman/pacmanix-query.sh" --installed
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = $'foo\t1.0-1' ]
	[ "${lines[1]}" = $'bar\t2.0-1' ]
}

@test "query pacman: --manual uses pacman -Qeq" {
	cat >"$STUB/pacman" <<'EOF'
#!/usr/bin/env bash
[ "$1" = "-Qeq" ] || exit 1
printf 'foo\n'
EOF
	chmod +x "$STUB/pacman"
	run "$PNIX_ROOT/drivers/pacman/pacmanix-query.sh" --manual
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = "foo" ]
}

@test "query driver: unknown mode exits non-zero" {
	run "$PNIX_ROOT/drivers/xbps/xbpsix-query.sh" --bad
	[ "$status" -ne 0 ]
}
