#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Frontend neutrality: no backend tools in shared code; query drivers are used.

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
	export PNIX_LANG=en
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "neutral guard: repo frontend has no backend tools" {
	run "$PNIX_ROOT/scripts/check-frontend-neutral.sh"
	[ "$status" -eq 0 ]
}

@test "neutral guard: catches a backend tool in frontend code" {
	local root="$BATS_TEST_TMPDIR/guard-root"
	mkdir -p "$root/bin" "$root/utils"
	printf '#!/usr/bin/env bash\nxbps-query -l\n' >"$root/bin/bad.sh"
	run env PNIX_NEUTRAL_SCAN_ROOT="$root" "$PNIX_ROOT/scripts/check-frontend-neutral.sh"
	[ "$status" -ne 0 ]
	[[ "$output" == *"bad.sh"* ]]
}

@test "search preview on apt uses the query driver" {
	cat >"$STUB/dpkg-query" <<'EOF'
#!/usr/bin/env bash
printf 'foo\t1.0-1\tii \n'
EOF
	chmod +x "$STUB/dpkg-query"
	export PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt
	# shellcheck source=../utils/detect.sh
	source "$PNIX_ROOT/utils/detect.sh"
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/search.sh
	source "$PNIX_ROOT/utils/search.sh"
	pnix_detect_env
	PNIX_SEARCH_CACHE="$BATS_TEST_TMPDIR/installed"
	export PNIX_SEARCH_CACHE
	pnix_search_installed_cache "$PNIX_SEARCH_CACHE"
	run pnix_search_installed_version "foo"
	[ "$status" -eq 0 ]
	[ "$output" = "1.0-1" ]
}

@test "search preview on pacman uses the query driver" {
	cat >"$STUB/pacman" <<'EOF'
#!/usr/bin/env bash
[ "$1" = "-Q" ] || exit 1
printf 'foo 2.0-1\n'
EOF
	chmod +x "$STUB/pacman"
	export PNIX_FORCE_DISTRO=arch PNIX_FORCE_BACKEND=pacman
	# shellcheck source=../utils/detect.sh
	source "$PNIX_ROOT/utils/detect.sh"
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/search.sh
	source "$PNIX_ROOT/utils/search.sh"
	pnix_detect_env
	PNIX_SEARCH_CACHE="$BATS_TEST_TMPDIR/installed"
	export PNIX_SEARCH_CACHE
	pnix_search_installed_cache "$PNIX_SEARCH_CACHE"
	run pnix_search_installed_version "foo"
	[ "$status" -eq 0 ]
	[ "$output" = "2.0-1" ]
}

@test "search preview reports unknown when no query driver can answer" {
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/search.sh
	source "$PNIX_ROOT/utils/search.sh"
	export PNIX_SEARCH_INSTALLED_KNOWN=0
	PNIX_SEARCH_CACHE="$BATS_TEST_TMPDIR/installed"
	export PNIX_SEARCH_CACHE
	run pnix_search_installed_version "foo"
	[ "$status" -eq 2 ]
}

@test "select --state installed on apt uses apt-mark, not xbps" {
	cat >"$STUB/dpkg-query" <<'EOF'
#!/usr/bin/env bash
printf 'installed-pkg\t1.0-1\tii \n'
EOF
	cat >"$PNIX_ROOT/drivers/apt/aptix-list.sh" <<'EOF'
#!/usr/bin/env bash
printf 'pnix-deadbeef00-demo\tdemo\tdeadbeef00\t1000\tusera\tinstalled\n'
EOF
	cat >"$STUB/xbps-query" <<'EOF'
#!/usr/bin/env bash
printf 'called\n' >>"${MOCK_XBPS_LOG:?}"
exit 1
EOF
	chmod +x "$STUB"/* "$PNIX_ROOT/drivers/apt/aptix-list.sh"
	export MOCK_XBPS_LOG="$BATS_TEST_TMPDIR/xbps.log"
	export PNIX_TOKEN=deadbeef00
	export PNIX_TEST_UID=1000
	run env PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt \
		"$PNIX_ROOT/bin/pnix-select.sh" --plain --scope profile --state installed
	[ "$status" -eq 0 ]
	[[ "$output" == *"demo"* ]]
	[ ! -e "$MOCK_XBPS_LOG" ]
}

@test "select --state installed on pacman uses pacmanix-list driver" {
	cat >"$PNIX_ROOT/drivers/pacman/pacmanix-list.sh" <<'EOF'
#!/usr/bin/env bash
printf 'pnix-deadbeef00-archdemo\tarchdemo\tdeadbeef00\t1000\tusera\tinstalled\n'
EOF
	chmod +x "$PNIX_ROOT/drivers/pacman/pacmanix-list.sh"
	export PNIX_TOKEN=deadbeef00
	export PNIX_TEST_UID=1000
	run env PNIX_FORCE_DISTRO=arch PNIX_FORCE_BACKEND=pacman \
		"$PNIX_ROOT/bin/pnix-select.sh" --plain --scope profile --state installed
	[ "$status" -eq 0 ]
	[[ "$output" == *"archdemo"* ]]
}
