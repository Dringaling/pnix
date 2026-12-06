#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Vietnamese help translations under lang/vi/help/.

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

@test "vi-help: every en help (19 bin + 8 xbps) has a matching lang/vi/help counterpart" {
	local file rel count=0
	for file in "$PNIX_ROOT"/lang/en/help/pnix-*.help "$PNIX_ROOT"/lang/en/help/drivers/xbps/xbpsix-*.help; do
		rel="${file#"$PNIX_ROOT"/lang/en/help/}"
		[ -f "$PNIX_ROOT/lang/vi/help/${rel}" ]
		count=$((count + 1))
	done
	[ "$count" -eq 27 ]
}

@test "vi-help: all 19 bin/pnix-*.sh commands print Vietnamese help when PNIX_LANG=vi" {
	local cmd
	for cmd in "$PNIX_ROOT"/bin/pnix-*.sh; do
		PNIX_LANG=vi run "$cmd" -h
		[ "$status" -eq 0 ]
		[[ "$output" == *"Phạm vi:"* ]]
		[[ "$output" == *"## Cách dùng"* ]]
		[[ "$output" == *"## Tùy chọn"* ]]
		[[ "$output" == *"## Ví dụ"* ]]
	done
}

@test "vi-help: pnix-remove and pnix-install append Vietnamese xbps backend help" {
	PNIX_LANG=vi run "$PNIX_ROOT/bin/pnix-remove.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"## xbpsix-remove — Backend: xbps (Void Linux)"* ]]
	[[ "$output" == *"-f, --force"* ]]
	[[ "$output" == *"**Cờ bị chặn:**"* ]]
	[[ "$output" == *"### Gọi trực tiếp driver (dev/debug)"* ]]

	PNIX_LANG=vi run "$PNIX_ROOT/bin/pnix-install.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"## xbpsix-install — Backend: xbps (Void Linux)"* ]]
	[[ "$output" == *"Truyền cờ \`xbps-install\` (sau \`--\`)"* ]]
}

@test "vi-help: pnix-init -h in Vietnamese does not mention --list" {
	PNIX_LANG=vi run "$PNIX_ROOT/bin/pnix-init.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"Phạm vi:"* ]]
	[[ "$output" != *"--list"* ]]
}

@test "vi-help: PNIX_LANG=en continues to render English help" {
	PNIX_LANG=en run "$PNIX_ROOT/bin/pnix-remove.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"- **Scope:**"* ]]
	[[ "$output" == *"## Usage"* ]]
}

@test "vi-help: PNIX_LANG=vi in .pnix.local.config selects Vietnamese help automatically" {
	printf 'PNIX_LANG=vi\n' >"$PNIX_ROOT/.pnix.local.config"
	run env -u PNIX_LANG "$PNIX_ROOT/bin/pnix-list.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"Phạm vi:"* ]]
	[[ "$output" == *"## Thứ tự hiển thị & menu hành động"* ]]
}
