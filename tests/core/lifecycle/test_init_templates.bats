#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Full vs minimal templates and field-anchored localized comment injection.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export PNIX_NO_SELF_UPDATE_CHECK=1
	export PNIX_EDIT_AFTER_INIT=0
	mkdir -p "$PNIX_ROOT/templates/void" "$PNIX_ROOT/templates/lang/vi"

	cat >"$PNIX_ROOT/templates/void/pnix-profile.conf.template" <<'EOF'
# Profile identifier.
NAME="profile-example"
# Package version.
VERSION="1.0_1"
# Short summary.
DESC="Example profile"
# Packages to install.
DEPS="
"
# Classification tags.
TAGS="pnix metapackage"
# License SPDX ID.
LICENSE="CC0-1.0"
# Source packages (xbps-src).
# SRC_DEPS=""
EOF

	cat >"$PNIX_ROOT/templates/void/pnix-profile-hooks.sh.template" <<'EOF'
# Hooks for __NAME__.
# Run after fresh install.
# post_install() {
#   pnix_hook_info "done"
# }
# Run when OWNED_PATHS are removed on upgrade.
# prune() {
#   pnix_hook_info "pruned"
# }
EOF

	cat >"$PNIX_ROOT/templates/void/pnix-profile-min.conf.template" <<'EOF'
NAME="profile-example"
VERSION="1.0_1"
DESC="Example profile"
TAGS="pnix metapackage"
LICENSE="CC0-1.0"
DEPS="
"
EOF

	cat >"$PNIX_ROOT/templates/void/pnix-profile-min-hooks.sh.template" <<'EOF'
# post_install() {
# }
#
# post_remove() {
# }
EOF

	cat >"$PNIX_ROOT/templates/lang/vi/common.log" <<'EOF'
conf.NAME|Tên profile chung.
conf.VERSION|Phiên bản chung.
conf.DEPS|Danh sách gói cần cài.
hooks.post_install|Chạy sau khi cài mới thành công.
hooks.prune|Chạy khi gỡ bớt đường dẫn OWNED_PATHS lúc nâng cấp.
EOF

	cat >"$PNIX_ROOT/templates/lang/vi/void.log" <<'EOF'
conf.VERSION|Phiên bản theo chuẩn XBPS (<version>_<revision>).
conf.SRC_DEPS|Gói build nguồn qua xbps-src (chỉ Void).
EOF
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "init-templates: --min uses minimal conf and hooks with no localized comments even in vi" {
	PNIX_LANG=vi run "$PNIX_ROOT/bin/pnix-init.sh" --min -o tiny
	[ "$status" -eq 0 ]
	local conf="$PNIX_ROOT/local/cached_profiles/void/tiny/tiny.conf"
	local hooks="$PNIX_ROOT/local/cached_profiles/void/tiny/tiny-hooks.sh"
	[ -f "$conf" ]
	[ -f "$hooks" ]
	grep -q '^NAME="tiny"$' "$conf"
	! grep -q '^#' "$conf"
	grep -q '^# post_install()' "$hooks"
	! grep -q 'Chạy sau khi cài mới' "$hooks"
}

@test "init-templates: --full with PNIX_LANG=en keeps pure English comments" {
	PNIX_LANG=en run "$PNIX_ROOT/bin/pnix-init.sh" --full -o fullen
	[ "$status" -eq 0 ]
	local conf="$PNIX_ROOT/local/cached_profiles/void/fullen/fullen.conf"
	local hooks="$PNIX_ROOT/local/cached_profiles/void/fullen/fullen-hooks.sh"
	grep -q '^# Profile identifier\.$' "$conf"
	! grep -q 'Tên profile chung' "$conf"
	grep -q '^# Run after fresh install\.$' "$hooks"
	! grep -q 'Chạy sau khi cài mới' "$hooks"
}

@test "init-templates: --full with PNIX_LANG=vi injects common.log + void.log override below English comments" {
	PNIX_LANG=vi run "$PNIX_ROOT/bin/pnix-init.sh" --full -o fullvi
	[ "$status" -eq 0 ]
	local conf="$PNIX_ROOT/local/cached_profiles/void/fullvi/fullvi.conf"
	local hooks="$PNIX_ROOT/local/cached_profiles/void/fullvi/fullvi-hooks.sh"

	# Common translation injected below English comment.
	grep -q '^# Profile identifier\.$' "$conf"
	grep -q '^# Tên profile chung\.$' "$conf"
	# Distro override (void.log) wins over common.log for VERSION.
	grep -q '^# Phiên bản theo chuẩn XBPS (<version>_<revision>)\.$' "$conf"
	! grep -q '^# Phiên bản chung\.$' "$conf"
	# Distro-specific commented field gets localized comment.
	grep -q '^# Gói build nguồn qua xbps-src (chỉ Void)\.$' "$conf"
	# Hook functions receive localized comments too.
	grep -q '^# Chạy sau khi cài mới thành công\.$' "$hooks"
	grep -q '^# Chạy khi gỡ bớt đường dẫn OWNED_PATHS lúc nâng cấp\.$' "$hooks"
}

@test "init-templates: non-interactive pnix-init without flags defaults to full" {
	PNIX_LANG=en run "$PNIX_ROOT/bin/pnix-init.sh" -o defaultfull
	[ "$status" -eq 0 ]
	local conf="$PNIX_ROOT/local/cached_profiles/void/defaultfull/defaultfull.conf"
	grep -q '^# Source packages (xbps-src)\.$' "$conf"
}

@test "init-templates: interactive pnix-init can choose Minimal from menu" {
	run bash -c '
    unset PNIX_NO_PROMPT
    export PNIX_ASSUME_TTY=1 PNIX_UI=plain PNIX_LANG=en PNIX_EDIT_AFTER_INIT=0
    printf "2\nn\n" | "$1/bin/pnix-init.sh" -o pickedmin
  ' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	local conf="$PNIX_ROOT/local/cached_profiles/void/pickedmin/pickedmin.conf"
	[ -f "$conf" ]
	! grep -q '^#' "$conf"
}

@test "init-templates: pnix-create-profile supports --min and --full" {
	PNIX_LANG=vi run "$PNIX_ROOT/bin/pnix-create-profile.sh" --min --tags cli --no-enable --no-install cpmin ripgrep
	[ "$status" -eq 0 ]
	local conf_min="$PNIX_ROOT/local/cached_profiles/void/cpmin/cpmin.conf"
	! grep -q '^#' "$conf_min"
	grep -q 'ripgrep' "$conf_min"

	PNIX_LANG=vi run "$PNIX_ROOT/bin/pnix-create-profile.sh" --full --tags cli --no-enable --no-install cpfull ripgrep
	[ "$status" -eq 0 ]
	local conf_full="$PNIX_ROOT/local/cached_profiles/void/cpfull/cpfull.conf"
	grep -q '^# Tên profile chung\.$' "$conf_full"
	grep -q 'ripgrep' "$conf_full"
}
