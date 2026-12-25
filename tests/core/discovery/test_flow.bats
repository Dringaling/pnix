#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix-flow: multi-search draft, profile-only cart and install.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	export PNIX_LANG=en
	export PNIX_UI=fzf
	export PNIX_ASSUME_TTY=1
	unset PNIX_NO_PROMPT
	STUB="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB"
	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
mapfile -t lines
if [ -n "${MOCK_FZF_QUEUE:-}" ] && [ -s "$MOCK_FZF_QUEUE" ]; then
  choice="$(head -n1 "$MOCK_FZF_QUEUE")"
  tail -n +2 "$MOCK_FZF_QUEUE" >"$MOCK_FZF_QUEUE.tmp"
  mv "$MOCK_FZF_QUEUE.tmp" "$MOCK_FZF_QUEUE"
  printf '%s\n' "$choice"
  exit 0
fi
[ ${#lines[@]} -gt 0 ] || exit 1
printf '%s\n' "${lines[0]}"
EOF
	chmod +x "$STUB/fzf"
	export PNIX_FZF_BIN="$STUB/fzf"
	export MOCK_FZF_QUEUE="$BATS_TEST_TMPDIR/fzf.queue"
	export MOCK_CREATE_LOG="$BATS_TEST_TMPDIR/create.log"
	export MOCK_UPDATE_LOG="$BATS_TEST_TMPDIR/update.log"
	export MOCK_INSTALL_LOG="$BATS_TEST_TMPDIR/install.log"
	export MOCK_EDIT_LOG="$BATS_TEST_TMPDIR/edit.log"
	export PNIX_CART_FILE="$BATS_TEST_TMPDIR/cart.list"

	mkdir -p "$PNIX_ROOT/profiles/void/onlyoffice" "$PNIX_ROOT/profiles/void/fcitx5-lotus"
	cat >"$PNIX_ROOT/profiles/void/onlyoffice/onlyoffice.conf" <<'EOF'
NAME="onlyoffice"
VERSION="1.0_1"
DESC="Office"
DEPS="onlyoffice-bin"
TAGS="office"
EOF
	cat >"$PNIX_ROOT/profiles/void/fcitx5-lotus/fcitx5-lotus.conf" <<'EOF'
NAME="fcitx5-lotus"
VERSION="1.0_1"
DESC="Input"
DEPS="fcitx5-lotus"
TAGS="input"
EOF
	cat >"$PNIX_ROOT/bin/pnix-search.sh" <<'EOF'
#!/usr/bin/env bash
case "${2:-}" in
  first) printf 'catalog\tpkg-a\tA\ttag\t-\tvoid\n' ;;
  second) printf 'catalog\tpkg-b\tB\ttag\t-\tvoid\n' ;;
  comm) printf 'community\tbitwarden\tB\ttag\t-\td77void\n' ;;
  profile) printf 'profile\tonlyoffice\tOffice\t-\t-\t-\n' ;;
esac
exit 0
EOF
	cat >"$PNIX_ROOT/bin/pnix-create-profile.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_CREATE_LOG:?}"
exit 0
EOF
	cat >"$PNIX_ROOT/bin/pnix-update-profile.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_UPDATE_LOG:?}"
exit 0
EOF
	cat >"$PNIX_ROOT/bin/pnix-edit.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_EDIT_LOG:?}"
exit 0
EOF
	cat >"$PNIX_ROOT/bin/pnix-recommend.sh" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "--select" ]; then
  printf 'profile\tfcitx5-lotus\t90\tinput\texplicit\tInput\n'
  printf 'package\tfcitx5-unikey\t80\tinput\texplicit\tInput package\n'
fi
exit 0
EOF
	cat >"$STUB/pnix-install" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_INSTALL_LOG:?}"
exit 0
EOF
	chmod +x "$PNIX_ROOT/bin/pnix-search.sh" "$PNIX_ROOT/bin/pnix-create-profile.sh" \
		"$PNIX_ROOT/bin/pnix-update-profile.sh" "$PNIX_ROOT/bin/pnix-edit.sh" \
		"$PNIX_ROOT/bin/pnix-recommend.sh" "$STUB/pnix-install"
	export PNIX_INSTALL_BIN="$STUB/pnix-install"
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "flow: help exits zero" {
	run "$PNIX_ROOT/bin/pnix-flow.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"--cart"* ]]
}

@test "flow: refuses non-interactive runs" {
	export PNIX_NO_PROMPT=1
	run "$PNIX_ROOT/bin/pnix-flow.sh"
	[ "$status" -eq 1 ]
	[[ "$output" == *"interactive UI"* ]]
}

@test "flow: searches twice, creates a profile and saves a profile-only cart" {
	printf '%s\n' \
		"$(pnix_msg msg.flow_menu_search)" \
		"$(pnix_msg msg.flow_search_more)" \
		"$(pnix_msg msg.flow_menu_search)" \
		"$(pnix_msg msg.flow_create_now 2)" \
		"$(pnix_msg msg.flow_menu_exit)" >"$MOCK_FZF_QUEUE"

	run bash -c 'printf "first\nsecond\nnewprofile\nMy profile\n\n" | "$1/bin/pnix-flow.sh" --no-recommend' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	grep -q -- '--packages pkg-a,pkg-b' "$MOCK_CREATE_LOG"
	grep -q -- '--no-install' "$MOCK_CREATE_LOG"
	grep -q -- '--no-enable' "$MOCK_CREATE_LOG"
	grep -qx 'profile:newprofile' "$PNIX_CART_FILE"
	! grep -q 'pkg-a' "$PNIX_CART_FILE"
	! grep -q 'pkg-b' "$PNIX_CART_FILE"
}

@test "flow: preserves community:pkg:repo_id payload in draft" {
	printf '%s\n' \
		"$(pnix_msg msg.flow_menu_search)" \
		"$(pnix_msg msg.flow_search_more)" \
		"$(pnix_msg msg.flow_menu_review)" \
		"$(pnix_msg msg.flow_back)" \
		"$(pnix_msg msg.flow_menu_exit)" >"$MOCK_FZF_QUEUE"

	run bash -c 'printf "comm\ny\n" | "$1/bin/pnix-flow.sh" --no-recommend' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" == *"community:bitwarden:d77void"* ]]
}

@test "flow: installs profiles from the cart once" {
	printf '%s\n' \
		"$(pnix_msg msg.flow_menu_search)" \
		"$(pnix_msg msg.flow_menu_install)" \
		"$(pnix_msg msg.flow_menu_exit)" >"$MOCK_FZF_QUEUE"

	run bash -c 'printf "profile\ny\n" | "$1/bin/pnix-flow.sh"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	grep -q 'onlyoffice' "$MOCK_INSTALL_LOG"
	[ ! -s "$PNIX_CART_FILE" ] || ! grep -qx 'profile:onlyoffice' "$PNIX_CART_FILE"
}

@test "flow: draft warning blocks install until the user cancels" {
	printf '%s\n' \
		"$(pnix_msg msg.flow_menu_search)" \
		"$(pnix_msg msg.flow_menu_search)" \
		"$(pnix_msg msg.flow_search_more)" \
		"$(pnix_msg msg.flow_menu_install)" \
		"$(pnix_msg msg.flow_menu_exit)" >"$MOCK_FZF_QUEUE"

	run bash -c 'printf "profile\nfirst\nn\ny\n" | "$1/bin/pnix-flow.sh"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ ! -s "$MOCK_INSTALL_LOG" ]
	[[ "$output" == *"will not be installed"* ]]
}

@test "flow: draft packages update an existing profile without installing" {
	printf '%s\n' \
		"$(pnix_msg msg.flow_menu_search)" \
		"$(pnix_msg msg.flow_search_more)" \
		"$(pnix_msg msg.flow_menu_update)" \
		"onlyoffice" \
		"$(pnix_msg msg.flow_update_merge)" \
		"$(pnix_msg msg.flow_menu_exit)" >"$MOCK_FZF_QUEUE"

	run bash -c 'printf "first\n" | "$1/bin/pnix-flow.sh" --no-recommend' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	grep -q -- 'onlyoffice --packages pkg-a --no-install' "$MOCK_UPDATE_LOG"
	grep -qx 'profile:onlyoffice' "$PNIX_CART_FILE"
}

@test "flow: editing a profile adds it to the cart" {
	printf '%s\n' \
		"$(pnix_msg msg.flow_menu_edit)" \
		"onlyoffice" \
		"$(pnix_msg msg.flow_menu_exit)" >"$MOCK_FZF_QUEUE"

	run "$PNIX_ROOT/bin/pnix-flow.sh"
	[ "$status" -eq 0 ]
	grep -q 'onlyoffice' "$MOCK_EDIT_LOG"
	grep -qx 'profile:onlyoffice' "$PNIX_CART_FILE"
}

@test "flow: recommendations put profiles in the cart and packages in the draft" {
	printf '%s\n' \
		"$(pnix_msg msg.flow_menu_recommend)" \
		"onlyoffice" \
		"$(pnix_msg msg.flow_menu_exit)" >"$MOCK_FZF_QUEUE"

	run bash -c 'printf "y\n" | "$1/bin/pnix-flow.sh"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	grep -qx 'profile:fcitx5-lotus' "$PNIX_CART_FILE"
	! grep -q 'fcitx5-unikey' "$PNIX_CART_FILE"
}

@test "flow: reuses an existing cart after the resume prompt" {
	printf 'profile:onlyoffice\n' >"$PNIX_CART_FILE"
	printf '%s\n' \
		"$(pnix_msg msg.cart_reuse)" \
		"$(pnix_msg msg.flow_menu_exit)" >"$MOCK_FZF_QUEUE"

	run "$PNIX_ROOT/bin/pnix-flow.sh"
	[ "$status" -eq 0 ]
	grep -qx 'profile:onlyoffice' "$PNIX_CART_FILE"
}

@test "flow: exiting the resume prompt leaves the cart untouched" {
	printf 'profile:oldprofile\n' >"$PNIX_CART_FILE"
	printf '%s\n' "$(pnix_msg msg.cart_exit)" >"$MOCK_FZF_QUEUE"

	run "$PNIX_ROOT/bin/pnix-flow.sh"
	[ "$status" -eq 0 ]
	grep -qx 'profile:oldprofile' "$PNIX_CART_FILE"
}

@test "flow: pnix_flow_after_draft_action returns 0 when NO_RECOMMEND=1" {
	run bash -c '
		set -Eeuo pipefail
		source "$1/utils/common.sh"
		pnix_cart_add() { return 0; }
		pnix_draft_clear() { return 0; }
		pnix_ui_ok() { return 0; }
		pnix_flow_persist() { return 0; }
		pnix_flow_maybe_recommend_for() { return 99; }
		NO_RECOMMEND=1
		eval "$(sed -n "/^pnix_flow_after_draft_action()/,/^}/p" "$1/bin/pnix-flow.sh")"
		pnix_flow_after_draft_action onlyoffice create msg.flow_created
	' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
}
