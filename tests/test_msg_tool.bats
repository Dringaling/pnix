#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# scripts/msg-tool.sh: add/update/validate localized messages.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	TOOL="$PNIX_ROOT/scripts/msg-tool.sh"
	EN="$PNIX_ROOT/lang/en/log"
	VI="$PNIX_ROOT/lang/vi/log"
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "msg-tool: add without text writes placeholders in every language" {
	run "$TOOL" add common msg.test_placeholder
	[ "$status" -eq 0 ]
	grep -qx 'msg.test_placeholder|placeholder for msg.test_placeholder' "$EN/common.log"
	grep -qx 'msg.test_placeholder|placeholder for msg.test_placeholder' "$VI/common.log"
}

@test "msg-tool: add with text fills the active language only" {
	run env PNIX_LANG=en "$TOOL" add common msg.test_text "Hello"
	[ "$status" -eq 0 ]
	grep -qx 'msg.test_text|Hello' "$EN/common.log"
	grep -qx 'msg.test_text|placeholder for msg.test_text' "$VI/common.log"
}

@test "msg-tool: add --lang fills the requested language" {
	run env PNIX_LANG=en "$TOOL" add common msg.test_vi "Xin chào" --lang vi
	[ "$status" -eq 0 ]
	grep -qx 'msg.test_vi|Xin chào' "$VI/common.log"
	grep -qx 'msg.test_vi|placeholder for msg.test_vi' "$EN/common.log"
}

@test "msg-tool: add rejects an existing key" {
	run "$TOOL" add common msg.cancelled "Nope"
	[ "$status" -ne 0 ]
}

@test "msg-tool: update changes only the active language" {
	run "$TOOL" add common msg.test_update
	[ "$status" -eq 0 ]
	run env PNIX_LANG=vi "$TOOL" update msg.test_update "Nội dung mới"
	[ "$status" -eq 0 ]
	grep -qx 'msg.test_update|Nội dung mới' "$VI/common.log"
	grep -qx 'msg.test_update|placeholder for msg.test_update' "$EN/common.log"
}

@test "msg-tool: update --lang targets English" {
	run "$TOOL" add common msg.test_update_en
	run env PNIX_LANG=vi "$TOOL" update msg.test_update_en "New text" --lang en
	[ "$status" -eq 0 ]
	grep -qx 'msg.test_update_en|New text' "$EN/common.log"
}

@test "msg-tool: update a missing key fails" {
	run "$TOOL" update msg.definitely_missing "x"
	[ "$status" -ne 0 ]
}

@test "msg-tool: invalid module, key and language are rejected" {
	run "$TOOL" add 'Bad Module' msg.test_bad "x"
	[ "$status" -ne 0 ]
	run "$TOOL" add common 'Bad Key' "x"
	[ "$status" -ne 0 ]
	run "$TOOL" add common msg.test_bad "x" --lang zz
	[ "$status" -ne 0 ]
}

@test "msg-tool: rejects emoji, real newlines and unsupported escapes" {
	run "$TOOL" add common msg.test_emoji "😀"
	[ "$status" -ne 0 ]
	run "$TOOL" add common msg.test_newline $'line1\nline2'
	[ "$status" -ne 0 ]
	run "$TOOL" add common msg.test_percent "100%d"
	[ "$status" -ne 0 ]
	run "$TOOL" add common msg.test_backslash 'a\tb'
	[ "$status" -ne 0 ]
}

@test "msg-tool: accepts literal \\n, %s and %%" {
	run "$TOOL" add common msg.test_escapes 'line1\nline2 %s %%'
	[ "$status" -eq 0 ]
	grep -Fqx 'msg.test_escapes|line1\nline2 %s %%' "$EN/common.log"
}

@test "msg-tool: get falls back to English when the translation is absent" {
	run "$TOOL" add common msg.test_fallback "Fallback text" --lang en
	[ "$status" -eq 0 ]
	sed -i '/^msg\.test_fallback|/d' "$VI/common.log"
	run env PNIX_LANG=vi "$TOOL" get msg.test_fallback
	[ "$status" -eq 0 ]
	[ "$output" = "Fallback text" ]
}

@test "msg-tool: get a missing key fails" {
	run "$TOOL" get msg.definitely_missing
	[ "$status" -ne 0 ]
	[[ "$output" == *"??msg.definitely_missing??"* ]]
}

@test "msg-tool: list prints the module entries" {
	run "$TOOL" add common msg.test_list "Listed"
	run env PNIX_LANG=en "$TOOL" list common
	[ "$status" -eq 0 ]
	[[ "$output" == *"msg.test_list|Listed"* ]]
}

@test "msg-tool: check detects a missing translation" {
	run "$TOOL" check
	[ "$status" -eq 0 ]
	run "$TOOL" add common msg.test_check
	[ "$status" -eq 0 ]
	sed -i '/^msg\.test_check|/d' "$VI/common.log"
	run "$TOOL" check
	[ "$status" -ne 0 ]
}

@test "msg-tool: add preserves comments and the file mode" {
	chmod 640 "$EN/common.log"
	run "$TOOL" add common msg.test_mode
	[ "$status" -eq 0 ]
	[ "$(stat -c %a "$EN/common.log")" = "640" ]
	head -n 2 "$EN/common.log" | grep -q 'SPDX-FileCopyrightText'
}

@test "msg-tool: pnix_msg_reload drops the in-process cache" {
	printf 'msg.test_reload|one\n' >>"$EN/common.log"
	printf 'msg.test_reload|mot\n' >>"$VI/common.log"
	run bash -c "
		source '$PNIX_ROOT/utils/common.sh'
		export PNIX_LANG=en
		[ \"\$(pnix_msg msg.test_reload)\" = one ]
		sed -i 's/^msg.test_reload|one\$/msg.test_reload|two/' '$EN/common.log'
		[ \"\$(pnix_msg msg.test_reload)\" = one ]
		pnix_msg_reload
		[ \"\$(pnix_msg msg.test_reload)\" = two ]
	"
	[ "$status" -eq 0 ]
}
