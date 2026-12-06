#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Centralized lang/<lang>/{log,help} layout, backend-selective loading, and msg-tool validation.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export PNIX_NO_SELF_UPDATE_CHECK=1
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "centralized-lang: no stray *.help in bin/ or drivers/ and no flat *.log in lang/<lang>/" {
	local stray_help flat_log
	stray_help="$(find "$PNIX_ROOT/bin" "$PNIX_ROOT/drivers" -type f -name '*.help' | wc -l)"
	[ "$stray_help" -eq 0 ]

	flat_log="$(find "$PNIX_ROOT/lang/en" "$PNIX_ROOT/lang/vi" -maxdepth 1 -type f -name '*.log' | wc -l)"
	[ "$flat_log" -eq 0 ]
}

@test "centralized-lang: lang/en/help holds all 40 help files (20 bin + 8 xbps + 6 apt + 6 pacman)" {
	local bin_count xbps_count apt_count pacman_count total
	bin_count="$(find "$PNIX_ROOT/lang/en/help" -maxdepth 1 -type f \( -name 'pnix.help' -o -name 'pnix-*.help' \) | wc -l)"
	xbps_count="$(find "$PNIX_ROOT/lang/en/help/drivers/xbps" -maxdepth 1 -type f -name 'xbpsix-*.help' | wc -l)"
	apt_count="$(find "$PNIX_ROOT/lang/en/help/drivers/apt" -maxdepth 1 -type f -name 'aptix-*.help' | wc -l)"
	pacman_count="$(find "$PNIX_ROOT/lang/en/help/drivers/pacman" -maxdepth 1 -type f -name 'pacmanix-*.help' | wc -l)"
	total="$(find "$PNIX_ROOT/lang/en/help" -type f -name '*.help' | wc -l)"

	[ "$bin_count" -eq 20 ]
	[ "$xbps_count" -eq 8 ]
	[ "$apt_count" -eq 6 ]
	[ "$pacman_count" -eq 6 ]
	[ "$total" -eq 40 ]
}

@test "centralized-lang: shared driver_gc.log and driver_install.log are backend-neutral" {
	local lang file
	for lang in en vi; do
		for file in "$PNIX_ROOT/lang/${lang}/log/driver_gc.log" "$PNIX_ROOT/lang/${lang}/log/driver_install.log"; do
			[ -f "$file" ]
			! grep -E 'xbps-|apt-get|equivs|pacman|makepkg' "$file"
		done
		[ -f "$PNIX_ROOT/lang/${lang}/log/drivers/xbps/src.log" ]
		[ -f "$PNIX_ROOT/lang/${lang}/log/drivers/xbps/gc.log" ]
		[ -f "$PNIX_ROOT/lang/${lang}/log/drivers/xbps/install.log" ]
		[ -f "$PNIX_ROOT/lang/${lang}/log/drivers/apt/gc.log" ]
		[ -f "$PNIX_ROOT/lang/${lang}/log/drivers/apt/install.log" ]
		[ -f "$PNIX_ROOT/lang/${lang}/log/drivers/pacman/gc.log" ]
		[ -f "$PNIX_ROOT/lang/${lang}/log/drivers/pacman/install.log" ]
	done
}

@test "centralized-lang: utils/msg.sh loads backend-specific catalogs and reloads when PNIX_BACKEND switches" {
	run bash -c '
    set -e
    source "$1/utils/common.sh"
    export PNIX_LANG=en
    export PNIX_BACKEND=xbps
    pnix_msg_reload
    out_xbps="$(pnix_msg msg.installing_via_xbps_install demo)"
    if pnix_msg msg.installing_via_apt_get demo >/dev/null 2>&1; then
      echo "UNEXPECTED_APT_KEY_IN_XBPS"
      exit 1
    fi
    export PNIX_BACKEND=apt
    out_apt="$(pnix_msg msg.installing_via_apt_get demo)"
    if pnix_msg msg.installing_via_xbps_install demo >/dev/null 2>&1; then
      echo "UNEXPECTED_XBPS_KEY_IN_APT"
      exit 1
    fi
    printf "XBPS=%s\nAPT=%s\n" "$out_xbps" "$out_apt"
  ' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" == *"XBPS=Installing via xbps-install: demo"* ]]
	[[ "$output" == *"APT=Installing via apt-get: demo"* ]]
}

@test "centralized-lang: _pnix_help_file resolves frontend and driver help with language fallback" {
	run bash -c '
    set -e
    source "$1/utils/common.sh"
    printf "EN_BIN=%s\n" "$(PNIX_LANG=en _pnix_help_file pnix-install.sh "")"
    printf "VI_BIN=%s\n" "$(PNIX_LANG=vi _pnix_help_file pnix-install.sh "")"
    printf "EN_XBPS=%s\n" "$(PNIX_LANG=en _pnix_help_file xbpsix-install.sh "")"
    printf "VI_XBPS=%s\n" "$(PNIX_LANG=vi _pnix_help_file xbpsix-install.sh "")"
    printf "VI_APT=%s\n" "$(PNIX_LANG=vi _pnix_help_file aptix-install.sh "")"
    printf "VI_PAC=%s\n" "$(PNIX_LANG=vi _pnix_help_file pacmanix-gc.sh "")"
  ' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" == *"EN_BIN=$PNIX_ROOT/lang/en/help/pnix-install.help"* ]]
	[[ "$output" == *"VI_BIN=$PNIX_ROOT/lang/vi/help/pnix-install.help"* ]]
	[[ "$output" == *"EN_XBPS=$PNIX_ROOT/lang/en/help/drivers/xbps/xbpsix-install.help"* ]]
	[[ "$output" == *"VI_XBPS=$PNIX_ROOT/lang/vi/help/drivers/xbps/xbpsix-install.help"* ]]
	[[ "$output" == *"VI_APT=$PNIX_ROOT/lang/en/help/drivers/apt/aptix-install.help"* ]]
	[[ "$output" == *"VI_PAC=$PNIX_ROOT/lang/en/help/drivers/pacman/pacmanix-gc.help"* ]]
}

@test "centralized-lang: msg-tool.sh check passes on sandbox and catches stray/orphan help files" {
	run bash "$PNIX_ROOT/scripts/msg-tool.sh" check
	[ "$status" -eq 0 ]

	# Orphan help file in lang/vi/help/ must fail check.
	printf '# Orphan\n' >"$PNIX_ROOT/lang/vi/help/pnix-orphan.help"
	run bash "$PNIX_ROOT/scripts/msg-tool.sh" check
	rm -f "$PNIX_ROOT/lang/vi/help/pnix-orphan.help"
	[ "$status" -ne 0 ]
	[[ "$output" == *"pnix-orphan.help"* ]]

	# Stray help file in bin/ must fail check.
	printf '# Stray\n' >"$PNIX_ROOT/bin/pnix-stray.en.help"
	run bash "$PNIX_ROOT/scripts/msg-tool.sh" check
	rm -f "$PNIX_ROOT/bin/pnix-stray.en.help"
	[ "$status" -ne 0 ]
	[[ "$output" == *"pnix-stray.en.help"* ]]
}

@test "centralized-lang: msg-tool.sh supports drivers/<backend>/<module> paths" {
	run bash "$PNIX_ROOT/scripts/msg-tool.sh" add drivers/xbps/install msg.test_driver_key "Sample xbps text" --lang en
	[ "$status" -eq 0 ]
	grep -q '^msg.test_driver_key|Sample xbps text$' "$PNIX_ROOT/lang/en/log/drivers/xbps/install.log"
	grep -q '^msg.test_driver_key|placeholder for msg.test_driver_key$' "$PNIX_ROOT/lang/vi/log/drivers/xbps/install.log"

	run bash "$PNIX_ROOT/scripts/msg-tool.sh" list drivers/xbps/install --lang en
	[ "$status" -eq 0 ]
	[[ "$output" == *"msg.test_driver_key|Sample xbps text"* ]]

	run bash "$PNIX_ROOT/scripts/msg-tool.sh" check
	[ "$status" -eq 0 ]
}
