#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Config language persistence, lang/<lang>/help/ lookup, and localized outputs.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export PNIX_NO_SELF_UPDATE_CHECK=1
	unset PNIX_LANG
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "config-lang: pnix_config_set updates active key even when a comment precedes it" {
	cat >"$PNIX_ROOT/.pnix.local.config" <<'EOF'
# PNIX_LANG=en
PNIX_LANG=en
EOF
	run bash -c '
		source "$1/utils/common.sh"
		pnix_config_set PNIX_LANG vi
		printf "GET=%s\n" "$(pnix_config_get PNIX_LANG)"
		printf "COUNT=%s\n" "$(grep -Ec "^[[:space:]]*PNIX_LANG=" "$1/.pnix.local.config")"
	' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" == *"GET=vi"* ]]
	[[ "$output" == *"COUNT=1"* ]]
}

@test "config-lang: pnix_config_set deduplicates multiple active keys" {
	cat >"$PNIX_ROOT/.pnix.local.config" <<'EOF'
PNIX_LANG=en
PNIX_LANG=ja
EOF
	run bash -c '
		source "$1/utils/common.sh"
		pnix_config_set PNIX_LANG vi
		printf "GET=%s\n" "$(pnix_config_get PNIX_LANG)"
		printf "COUNT=%s\n" "$(grep -Ec "^[[:space:]]*PNIX_LANG=" "$1/.pnix.local.config")"
	' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" == *"GET=vi"* ]]
	[[ "$output" == *"COUNT=1"* ]]
}

@test "config-lang: pnix_config_set with empty value comments out active key" {
	cat >"$PNIX_ROOT/.pnix.local.config" <<'EOF'
PNIX_LANG=vi
EOF
	run bash -c '
		source "$1/utils/common.sh"
		pnix_config_set PNIX_LANG ""
		if pnix_config_get PNIX_LANG >/dev/null 2>&1; then
			exit 1
		fi
	' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
}

@test "config-lang: install-configure --lang vi makes CLI use Vietnamese without PNIX_LANG env" {
	cat >"$PNIX_ROOT/.pnix.local.config" <<'EOF'
# PNIX_LANG=en
PNIX_LANG=en
EOF
	run bash "$PNIX_ROOT/scripts/install-configure.sh" --lang vi
	[ "$status" -eq 0 ]

	run "$PNIX_ROOT/bin/pnix-list.sh" --action invalid-mode
	[ "$status" -eq 1 ]
	[[ "$output" == *"Hành động không hợp lệ"* ]]
}

@test "config-lang: _pnix_help_file resolves lang/<lang>/help/<name>.help with en fallback" {
	mkdir -p "$PNIX_ROOT/lang/en/help" "$PNIX_ROOT/lang/vi/help"
	printf '# EN SAMPLE\n' >"$PNIX_ROOT/lang/en/help/pnix-sample.help"
	printf '# VI SAMPLE\n' >"$PNIX_ROOT/lang/vi/help/pnix-sample.help"

	run bash -c 'source "$1/utils/common.sh"; PNIX_LANG=vi _pnix_help_file pnix-sample ""' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "$output" = "$PNIX_ROOT/lang/vi/help/pnix-sample.help" ]

	run bash -c 'source "$1/utils/common.sh"; PNIX_LANG=en _pnix_help_file pnix-sample ""' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "$output" = "$PNIX_ROOT/lang/en/help/pnix-sample.help" ]
}

@test "config-lang: pnix-why prints localized Vietnamese output when PNIX_LANG=vi" {
	mkdir -p "$PNIX_ROOT/local/profiles/void/demo"
	cat >"$PNIX_ROOT/local/profiles/void/demo/demo.conf" <<'EOF'
NAME="demo"
VERSION="1.0_1"
DESC="Demo app"
DEPS="ripgrep"
EOF
	export PNIX_PROFILES_ROOT="$PNIX_ROOT"
	export PNIX_LOCAL_PROFILES_ROOT="$PNIX_ROOT/local"

	PNIX_LANG=vi run "$PNIX_ROOT/bin/pnix-why.sh" ripgrep
	[ "$status" -eq 0 ]
	[[ "$output" == *"Đang truy vết gói 'ripgrep'"* ]]
	[[ "$output" == *"Trạng thái:"* ]]
	[[ "$output" == *"Đường dẫn:"* ]]

	PNIX_LANG=vi run "$PNIX_ROOT/bin/pnix-why.sh" nonexistent-pkg-xyz
	[ "$status" -eq 0 ]
	[[ "$output" == *"Không có profile nào khai báo gói 'nonexistent-pkg-xyz'"* ]]
}

@test "config-lang: pnix-list --details prints localized Vietnamese headings when PNIX_LANG=vi" {
	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/demo"
	cat >"$PNIX_ROOT/local/cached_profiles/void/demo/demo.conf" <<'EOF'
NAME="demo"
VERSION="1.0_1"
DESC="Demo app"
DEPS="ripgrep"
CONFIG_PATHS="~/.config/demo"
NOTES="Test note"
EOF
	export PNIX_PROFILES_ROOT="$PNIX_ROOT"
	export PNIX_LOCAL_PROFILES_ROOT="$PNIX_ROOT/local"

	PNIX_LANG=vi run "$PNIX_ROOT/bin/pnix-list.sh" --details demo
	[ "$status" -eq 0 ]
	[[ "$output" == *"Phụ thuộc:"* ]]
	[[ "$output" == *"Tệp cấu hình:"* ]]
	[[ "$output" == *"Ghi chú:"* ]]
	[[ "$output" != *"Configuration files:"* ]]
}

@test "config-lang: pnix_header_show keeps English brand header even when PNIX_LANG=vi" {
	run bash -c '
		source "$1/utils/common.sh"
		export PNIX_LANG=vi PNIX_HEADER=always PNIX_UI=plain
		unset PNIX_NO_PROMPT PNIX_HEADER_SHOWN
		pnix_header_show
	' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" == *"PNIX — A Poor Man's Nix"* ]]
	[[ "$output" == *"Your distro, weaponized with ready-to-use installers."* ]]
	[[ "$output" == *"Plain text. Transparent. Never a black box."* ]]
}

@test "config-lang: uninstall.sh SCRIPTS list matches install.sh" {
	install_scripts="$(grep -m1 '^SCRIPTS=' "$REAL_ROOT/install.sh")"
	uninstall_scripts="$(grep -m1 '^SCRIPTS=' "$REAL_ROOT/uninstall.sh")"
	[ "$install_scripts" = "$uninstall_scripts" ]
}
