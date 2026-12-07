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
	PROFILE_SRC="$PROFILES_ROOT/local/cached_profiles/void/sys-utilities"
	PROFILE_DIR="$PNIX_ROOT/local/cached_profiles/void/sys-utilities"
	cp -a "$PROFILE_SRC" "$PROFILE_DIR"

	export HOME="$BATS_TEST_TMPDIR/home"
	mkdir -p "$HOME"
	export PNIX_SYS_BIN_DIR="$HOME/.local/bin"
	export PNIX_SYS_APPLICATIONS_DIR="$HOME/.local/share/applications"
	export PNIX_MIRROR_LIST="$BATS_TEST_TMPDIR/mirrors.lst"
	export PNIX_MIRROR_JOBS=2
	export PNIX_MIRROR_MAX_TIME=2
	export PNIX_MIRROR_CONNECT_TIMEOUT=1
	export PNIX_MIRROR_NO_PAUSE=1
	export PNIX_MIRROR_ARCH=x86_64
	export PNIX_UI=plain
	export PNIX_NO_PROMPT=1
	export MOCK_CURL_RESULTS="$BATS_TEST_TMPDIR/curl-results"
	export MOCK_CURL_LOG="$BATS_TEST_TMPDIR/curl.log"
	export MOCK_REF_TIME="2026-11-28 08:00:00 GMT"
	export MOCK_DESKTOP_LOG="$BATS_TEST_TMPDIR/desktop.log"
	export MOCK_DESKTOP_STATUS=0
	STUB="$BATS_TEST_TMPDIR/bin"
	export STUB
	mkdir -p "$STUB"
	make_stubs
	export PATH="$STUB:$PATH"
	export PNIX_SYS_DESKTOP_DB_BIN="$STUB/update-desktop-database"

	write_mirror_list
	write_results

	export PNIX_PROFILE_DIR="$PROFILE_DIR"
	export PNIX_CONF_FILE="$PROFILE_DIR/sys-utilities.conf"
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/hook.sh
	source "$PNIX_ROOT/utils/hook.sh"
	# shellcheck source=/dev/null
	source "$PROFILE_DIR/sys-utilities-hooks.sh"
}

teardown() {
	pnix_test_assert_clean_repo
}

make_stubs() {
	cat >"$STUB/curl" <<'EOF'
#!/usr/bin/env bash
header_file=""
url=""
head=0
while [ "$#" -gt 0 ]; do
	case "$1" in
		-D)
			header_file="$2"
			shift 2
			;;
		-I)
			head=1
			shift
			;;
		-o | -w | --connect-timeout | --max-time)
			shift 2
			;;
		-*)
			shift
			;;
		*)
			url="$1"
			shift
			;;
	esac
done
printf '%s\n' "$url" >>"${MOCK_CURL_LOG:?}"
if [ "$head" -eq 1 ]; then
	printf 'HTTP/1.1 200 OK\r\nLast-Modified: %s\r\n\r\n' "${MOCK_REF_TIME:?}"
	exit 0
fi
line="$(awk -F'|' -v u="$url" '$1 == u { print; exit }' "${MOCK_CURL_RESULTS:?}")"
if [ -z "$line" ]; then
	printf '000|0|0'
	exit 0
fi
code="$(printf '%s' "$line" | cut -d'|' -f2)"
speed="$(printf '%s' "$line" | cut -d'|' -f3)"
ttfb="$(printf '%s' "$line" | cut -d'|' -f4)"
last_mod="$(printf '%s' "$line" | cut -d'|' -f5-)"
if [ -n "$header_file" ] && [ -n "$last_mod" ]; then
	printf 'HTTP/1.1 %s OK\r\nLast-Modified: %s\r\n\r\n' "$code" "$last_mod" >"$header_file"
fi
printf '%s|%s|%s' "$code" "$speed" "$ttfb"
EOF
	cat >"$STUB/update-desktop-database" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_DESKTOP_LOG:?}"
exit "${MOCK_DESKTOP_STATUS:-0}"
EOF
	chmod +x "$STUB"/*
}

write_mirror_list() {
	cat >"$PNIX_MIRROR_LIST" <<'EOF'
EU	https://fast.example/	Fast	1
EU	https://slow.example/	Slow	2
EU	https://forbidden.example/	Forbidden	2
EU	https://missing.example/	Missing	2
EU	https://dead.example/	Dead	2
EU	https://nodate.example/	No date	2
EOF
}

write_results() {
	cat >"$MOCK_CURL_RESULTS" <<'EOF'
https://fast.example/current/x86_64-repodata|200|4000000|0.2|2026-11-28 08:00:00 GMT
https://slow.example/current/x86_64-repodata|200|1000000|0.5|2026-11-27 20:00:00 GMT
https://forbidden.example/current/x86_64-repodata|403|0|0.4|
https://missing.example/current/x86_64-repodata|404|0|0.4|
https://dead.example/current/x86_64-repodata|000|0|0|
https://nodate.example/current/x86_64-repodata|200|500000|0.3|
EOF
}

run_mirror() {
	bash "$PNIX_SYS_BIN_DIR/pnix-mirror-check" "$@"
}

@test "mirror: installs the checker and desktop entry" {
	run sys_helper_mirror_install
	[ "$status" -eq 0 ]
	[ -x "$PNIX_SYS_BIN_DIR/pnix-mirror-check" ]
	[ "$(stat -c %a "$PNIX_SYS_BIN_DIR/pnix-mirror-check")" = "755" ]
	[ -f "$PNIX_SYS_APPLICATIONS_DIR/pnix-mirror-check.desktop" ]
	grep -q '^Name=Mirror Check - Void Linux$' "$PNIX_SYS_APPLICATIONS_DIR/pnix-mirror-check.desktop"
	grep -q '^Terminal=true$' "$PNIX_SYS_APPLICATIONS_DIR/pnix-mirror-check.desktop"
	grep -q "^Exec=\"$PNIX_SYS_BIN_DIR/pnix-mirror-check\"$" "$PNIX_SYS_APPLICATIONS_DIR/pnix-mirror-check.desktop"
}

@test "mirror: missing asset aborts install" {
	rm -f "$PROFILE_DIR/assets/pnix-mirror-check"
	run sys_helper_mirror_install
	[ "$status" -ne 0 ]
	[ ! -e "$PNIX_SYS_BIN_DIR/pnix-mirror-check" ]
}

@test "mirror: lists every mirror from the xmirror file" {
	sys_helper_mirror_install >/dev/null
	run run_mirror
	[ "$status" -eq 0 ]
	[[ "$output" == *"https://fast.example"* ]]
	[[ "$output" == *"https://slow.example"* ]]
	[[ "$output" == *"https://forbidden.example"* ]]
	[[ "$output" == *"https://missing.example"* ]]
	[[ "$output" == *"https://dead.example"* ]]
	[[ "$output" == *"https://nodate.example"* ]]
}

@test "mirror: faster mirrors are listed first" {
	sys_helper_mirror_install >/dev/null
	run run_mirror
	[ "$status" -eq 0 ]
	local fast slow
	fast="$(printf '%s\n' "$output" | grep -n 'https://fast.example' | cut -d: -f1)"
	slow="$(printf '%s\n' "$output" | grep -n 'https://slow.example' | cut -d: -f1)"
	[ "$fast" -lt "$slow" ]
}

@test "mirror: 403 and 404 are reported without waiting" {
	sys_helper_mirror_install >/dev/null
	run run_mirror
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep 'https://forbidden.example' | grep -q '403'
	printf '%s\n' "$output" | grep 'https://forbidden.example' | grep -q 'Lỗi / Timeout'
	printf '%s\n' "$output" | grep 'https://missing.example' | grep -q '404'
	printf '%s\n' "$output" | grep 'https://missing.example' | grep -q 'Lỗi / Timeout'
}

@test "mirror: a failed connection is reported as an error" {
	sys_helper_mirror_install >/dev/null
	run run_mirror
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep 'https://dead.example' | grep -q '000'
	printf '%s\n' "$output" | grep 'https://dead.example' | grep -q 'Lỗi / Timeout'
}

@test "mirror: fresh and stale dates are labelled" {
	sys_helper_mirror_install >/dev/null
	run run_mirror
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep 'https://fast.example' | grep -q 'Mới nhất'
	printf '%s\n' "$output" | grep 'https://slow.example' | grep -q 'Trễ ~12h'
}

@test "mirror: a missing Last-Modified header is reported" {
	sys_helper_mirror_install >/dev/null
	run run_mirror
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep 'https://nodate.example' | grep -q 'OK (Không có header ngày)'
}

@test "mirror: --list uses another file" {
	sys_helper_mirror_install >/dev/null
	cat >"$BATS_TEST_TMPDIR/other.lst" <<'EOF'
EU	https://other.example/	Other	2
EOF
	cat >"$MOCK_CURL_RESULTS" <<'EOF'
https://other.example/current/x86_64-repodata|200|2000000|0.1|2026-11-28 08:00:00 GMT
EOF
	run run_mirror --list "$BATS_TEST_TMPDIR/other.lst"
	[ "$status" -eq 0 ]
	[[ "$output" == *"https://other.example"* ]]
	[[ "$output" != *"https://fast.example"* ]]
}

@test "mirror: PNIX_MIRROR_LIST is honoured" {
	sys_helper_mirror_install >/dev/null
	cat >"$BATS_TEST_TMPDIR/env.lst" <<'EOF'
EU	https://env.example/	Env	2
EOF
	cat >"$MOCK_CURL_RESULTS" <<'EOF'
https://env.example/current/x86_64-repodata|200|2000000|0.1|2026-11-28 08:00:00 GMT
EOF
	export PNIX_MIRROR_LIST="$BATS_TEST_TMPDIR/env.lst"
	run run_mirror
	[ "$status" -eq 0 ]
	[[ "$output" == *"https://env.example"* ]]
}

@test "mirror: a missing list falls back with a warning" {
	sys_helper_mirror_install >/dev/null
	export PNIX_MIRROR_LIST="$BATS_TEST_TMPDIR/does-not-exist.lst"
	run run_mirror
	[ "$status" -eq 0 ]
	[[ "$output" == *"fallback"* ]]
	[[ "$output" == *"https://repo-default.voidlinux.org"* ]]
}

@test "mirror: malformed TSV lines are skipped" {
	sys_helper_mirror_install >/dev/null
	{
		printf 'EU\thttps://fast.example/\tFast\t1\n'
		printf 'broken-line\n'
		printf 'EU\thttps://slow.example/\tSlow\t2\n'
	} >"$PNIX_MIRROR_LIST"
	run run_mirror
	[ "$status" -eq 0 ]
	[[ "$output" == *"https://fast.example"* ]]
	[[ "$output" == *"https://slow.example"* ]]
}

@test "mirror: --jobs 1 still checks every mirror" {
	sys_helper_mirror_install >/dev/null
	run run_mirror --jobs 1
	[ "$status" -eq 0 ]
	[[ "$output" == *"https://fast.example"* ]]
	[[ "$output" == *"https://slow.example"* ]]
}

@test "mirror: --help prints usage" {
	sys_helper_mirror_install >/dev/null
	run run_mirror --help
	[ "$status" -eq 0 ]
	[[ "$output" == *"Usage: pnix-mirror-check"* ]]
}

@test "mirror: remove deletes the checker and desktop entry" {
	sys_helper_mirror_install >/dev/null
	run sys_helper_mirror_remove
	[ "$status" -eq 0 ]
	[ ! -e "$PNIX_SYS_BIN_DIR/pnix-mirror-check" ]
	[ ! -e "$PNIX_SYS_APPLICATIONS_DIR/pnix-mirror-check.desktop" ]
}

@test "mirror: remove leaves files for pnix-remove" {
	sys_helper_mirror_install >/dev/null
	export PNIX_OWNED_CLEANUP=1
	run sys_helper_mirror_remove
	[ "$status" -eq 0 ]
	[ -x "$PNIX_SYS_BIN_DIR/pnix-mirror-check" ]
	[ -f "$PNIX_SYS_APPLICATIONS_DIR/pnix-mirror-check.desktop" ]
}

@test "mirror: sys_install_helpers deploys the checker" {
	run sys_install_helpers
	[ "$status" -eq 0 ]
	[ -x "$PNIX_SYS_BIN_DIR/pnix-mirror-check" ]
}

@test "mirror: sys_remove_helpers removes the checker" {
	sys_install_helpers >/dev/null
	run sys_remove_helpers
	[ "$status" -eq 0 ]
	[ ! -e "$PNIX_SYS_BIN_DIR/pnix-mirror-check" ]
}
