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
	export PNIX_SYS_SERVICE_DIR="$BATS_TEST_TMPDIR/sv"
	export PNIX_SYS_SERVICE_LINK_DIR="$BATS_TEST_TMPDIR/service"
	export PNIX_SYS_ZONEINFO_DIR="$BATS_TEST_TMPDIR/zoneinfo"
	export PNIX_SYS_LOCALTIME="$BATS_TEST_TMPDIR/localtime"
	export PNIX_SYS_BIN_DIR="$HOME/.local/bin"
	export PNIX_SYS_APPLICATIONS_DIR="$HOME/.local/share/applications"
	mkdir -p "$PNIX_SYS_SERVICE_DIR/chronyd" "$PNIX_SYS_SERVICE_DIR/zramen"
	mkdir -p "$PNIX_SYS_ZONEINFO_DIR/Asia"
	: >"$PNIX_SYS_ZONEINFO_DIR/Asia/Ho_Chi_Minh"

	export PNIX_UI=plain
	export PNIX_NO_PROMPT=1
	export MOCK_SUDO_LOG="$BATS_TEST_TMPDIR/sudo.log"
	export MOCK_CHRONYC_LOG="$BATS_TEST_TMPDIR/chronyc.log"
	export MOCK_SV_LOG="$BATS_TEST_TMPDIR/sv.log"
	STUB="$BATS_TEST_TMPDIR/bin"
	export STUB
	mkdir -p "$STUB"
	make_stubs
	export PATH="$STUB:$PATH"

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
	cat >"$STUB/sudo" <<'EOF'
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >>"${MOCK_SUDO_LOG:?}"
"$@"
EOF
	cat >"$STUB/chronyc" <<'EOF'
#!/usr/bin/env bash
printf 'chronyc %s\n' "$*" >>"${MOCK_CHRONYC_LOG:?}"
exit "${MOCK_CHRONYC_STATUS:-0}"
EOF
	cat >"$STUB/sv" <<'EOF'
#!/usr/bin/env bash
printf 'sv %s\n' "$*" >>"${MOCK_SV_LOG:?}"
exit 0
EOF
	chmod +x "$STUB"/*
}

@test "sys-utilities: metadata is present" {
	run pnix_conf_field "$PNIX_CONF_FILE" NAME
	[ "$status" -eq 0 ]
	[ "$output" = "sys-utilities" ]

	desc="$(pnix_conf_field "$PNIX_CONF_FILE" DESC)"
	[ -n "$desc" ]
	[ "${#desc}" -le 80 ]

	long_desc="$(pnix_conf_field "$PNIX_CONF_FILE" LONG_DESC)"
	[[ "$long_desc" == *fastfetch* ]]
	[[ "$long_desc" == *zramen* ]]
	[[ "$long_desc" == *xmirror* ]]
	[[ "$long_desc" == *xlocate* ]]
}

@test "sys-utilities: tags follow taxonomy (no pnix tag)" {
	local tags
	tags="$(pnix_conf_field "$PNIX_CONF_FILE" TAGS)"
	[ -n "$tags" ]
	[[ "$tags" != *pnix* ]]
}

@test "sys-utilities: OWNED_PATHS lists the helper files" {
	local paths
	paths="$(pnix_conf_field "$PNIX_CONF_FILE" OWNED_PATHS)"
	[[ "$paths" == *pnix-sysinfo* ]]
	[[ "$paths" == *pnix-zramen-config* ]]
	[[ "$paths" == *pnix-mirror-check* ]]
	[[ "$paths" == *pnix-sysinfo.desktop* ]]
	[[ "$paths" == *pnix-zramen-config.desktop* ]]
	[[ "$paths" == *pnix-mirror-check.desktop* ]]
}

@test "sys-utilities: NOTES mention the optional xlocate update" {
	local notes
	notes="$(pnix_conf_field "$PNIX_CONF_FILE" NOTES)"
	[[ "$notes" == *"xlocate -S"* ]]
}

@test "sys-utilities: SYS_TIMEZONE defaults to Asia/Ho_Chi_Minh" {
	run pnix_conf_field "$PNIX_CONF_FILE" SYS_TIMEZONE
	[ "$status" -eq 0 ]
	[ "$output" = "Asia/Ho_Chi_Minh" ]
}

@test "sys-utilities: hook file is valid bash" {
	run pnix_bash_syntax_ok "$PROFILE_DIR/sys-utilities-hooks.sh"
	[ "$status" -eq 0 ]
}

@test "sys-utilities: hook catalogues share keys and placeholders" {
	local en="$PROFILE_DIR/sys-utilities-hooks.en.log"
	local vi="$PROFILE_DIR/sys-utilities-hooks.vi.log"
	local keys_en keys_vi key text vi_text
	[ -f "$en" ]
	[ -f "$vi" ]
	keys_en="$(sed -n 's/^\(hook\.[^|]*\)|.*/\1/p' "$en" | sort)"
	keys_vi="$(sed -n 's/^\(hook\.[^|]*\)|.*/\1/p' "$vi" | sort)"
	[ "$keys_en" = "$keys_vi" ]
	while IFS='|' read -r key text; do
		[ -n "$key" ] || continue
		case "$key" in
		hook.*) ;;
		*) continue ;;
		esac
		vi_text="$(grep -F "${key}|" "$vi" | head -n 1 | cut -d'|' -f2-)"
		[ "$(grep -o '%s' <<<"$text" | wc -l)" -eq "$(grep -o '%s' <<<"$vi_text" | wc -l)" ]
	done <"$en"
}

@test "sys-utilities: hook messages use the selected language" {
	PNIX_HOOK_LANG=vi
	pnix_hook_catalog_load "$PNIX_CONF_FILE"
	run pnix_hook_msg hook.service.enabled "Enabled the %s service." "chronyd"
	[ "$status" -eq 0 ]
	[ "$output" = "Đã bật service chronyd." ]
}

@test "sys-utilities: post_install enables services and sets the timezone" {
	run post_install
	[ "$status" -eq 0 ]
	[ -L "$PNIX_SYS_SERVICE_LINK_DIR/chronyd" ]
	[ "$(readlink "$PNIX_SYS_SERVICE_LINK_DIR/chronyd")" = "$PNIX_SYS_SERVICE_DIR/chronyd" ]
	[ -L "$PNIX_SYS_SERVICE_LINK_DIR/zramen" ]
	[ -L "$PNIX_SYS_LOCALTIME" ]
	[ "$(readlink "$PNIX_SYS_LOCALTIME")" = "$PNIX_SYS_ZONEINFO_DIR/Asia/Ho_Chi_Minh" ]
	grep -q 'chronyc makestep' "$MOCK_CHRONYC_LOG"
}

@test "sys-utilities: post_install is idempotent" {
	post_install >/dev/null
	run post_install
	[ "$status" -eq 0 ]
	[ -L "$PNIX_SYS_SERVICE_LINK_DIR/chronyd" ]
	[ -L "$PNIX_SYS_SERVICE_LINK_DIR/zramen" ]
}

@test "sys-utilities: missing timezone is warned and skipped" {
	export SYS_TIMEZONE="Missing/Zone"
	run post_install
	[ "$status" -eq 0 ]
	[ ! -e "$PNIX_SYS_LOCALTIME" ]
	[[ "$output" == *"Missing/Zone"* ]]
}

@test "sys-utilities: chronyc failure only warns" {
	export MOCK_CHRONYC_STATUS=1
	run post_install
	[ "$status" -eq 0 ]
	[[ "$output" == *"chronyc"* ]]
}

@test "sys-utilities: missing service directory only warns" {
	rm -rf "$PNIX_SYS_SERVICE_DIR/chronyd"
	run post_install
	[ "$status" -eq 0 ]
	[ ! -e "$PNIX_SYS_SERVICE_LINK_DIR/chronyd" ]
	[[ "$output" == *"chronyd"* ]]
}

@test "sys-utilities: post_upgrade re-applies setup" {
	rm -f "$PNIX_SYS_SERVICE_LINK_DIR/chronyd"
	run post_upgrade
	[ "$status" -eq 0 ]
	[ -L "$PNIX_SYS_SERVICE_LINK_DIR/chronyd" ]
}

@test "sys-utilities: post_remove stops services and removes links" {
	post_install >/dev/null
	run post_remove
	[ "$status" -eq 0 ]
	[ ! -e "$PNIX_SYS_SERVICE_LINK_DIR/chronyd" ]
	[ ! -e "$PNIX_SYS_SERVICE_LINK_DIR/zramen" ]
	grep -q 'sv stop chronyd' "$MOCK_SV_LOG"
	grep -q 'sv stop zramen' "$MOCK_SV_LOG"
}

@test "sys-utilities: post_remove without links is safe" {
	run post_remove
	[ "$status" -eq 0 ]
}

@test "sys-utilities: post_remove leaves the xlocate cache alone" {
	mkdir -p "$HOME/.cache/xlocate.git"
	printf 'cache\n' >"$HOME/.cache/xlocate.git/HEAD"
	run post_remove
	[ "$status" -eq 0 ]
	[ -f "$HOME/.cache/xlocate.git/HEAD" ]
}

@test "sys-utilities: pnix-install runs the hook" {
	run "$PNIX_ROOT/bin/pnix-install.sh" sys-utilities
	[ "$status" -eq 0 ]
	[ -L "$PNIX_SYS_SERVICE_LINK_DIR/chronyd" ]
}
