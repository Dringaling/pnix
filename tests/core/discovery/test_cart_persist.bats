#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix-cart and PNIX_CART_FILE resume behaviour.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/cart.sh
	source "$PNIX_ROOT/utils/cart.sh"
	export PNIX_LANG=en
	export PNIX_UI=fzf
	export PNIX_ASSUME_TTY=1
	unset PNIX_NO_PROMPT
	export PNIX_CART_FILE="$BATS_TEST_TMPDIR/cart.tsv"
	export PNIX_FLOW_CART_FILE="$BATS_TEST_TMPDIR/session-cart.tsv"
	export PNIX_FLOW_DRAFT_FILE="$BATS_TEST_TMPDIR/session-draft.tsv"
	export MOCK_FZF_QUEUE="$BATS_TEST_TMPDIR/fzf.queue"
	unset PNIX_CART_INSTALLED_CACHE PNIX_CART_INSTALLED_KNOWN PNIX_CART_INSTALLED_READY MOCK_MANUAL_PKGS
	export PNIX_BACKEND=xbps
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
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "cart resume: no file is a no-op" {
	run pnix_cart_resume
	[ "$status" -eq 0 ]
	[ -z "$output" ]
}

@test "cart resume: reuse loads profiles into the session and cleans the file" {
	printf 'onlyoffice\tsearch\t-\nfcitx5-lotus\trecommend\tinput\n' >"$PNIX_CART_FILE"
	printf '%s\n' "$(pnix_msg msg.cart_reuse)" >"$MOCK_FZF_QUEUE"
	run pnix_cart_resume
	[ "$status" -eq 0 ]
	[ "$(pnix_cart_count)" -eq 2 ]
	[ "$(pnix_cart_list | cut -f1 | paste -sd, -)" = "onlyoffice,fcitx5-lotus" ]
	[ "$(wc -l <"$PNIX_CART_FILE")" -eq 2 ]
}

@test "cart resume: reset clears the file after confirmation" {
	printf 'onlyoffice\tsearch\t-\n' >"$PNIX_CART_FILE"
	printf '%s\n' "$(pnix_msg msg.cart_reset)" >"$MOCK_FZF_QUEUE"
	run bash -c 'printf "y\n" | bash -c "source \"$1/utils/common.sh\"; source \"$1/utils/cart.sh\"; pnix_cart_resume"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ ! -s "$PNIX_CART_FILE" ]
}

@test "cart resume: exit returns 1" {
	printf 'onlyoffice\tsearch\t-\n' >"$PNIX_CART_FILE"
	printf '%s\n' "$(pnix_msg msg.cart_exit)" >"$MOCK_FZF_QUEUE"
	run pnix_cart_resume
	[ "$status" -eq 1 ]
	grep -q '^onlyoffice' "$PNIX_CART_FILE"
}

@test "cart resume: installed profiles are skipped" {
	printf 'onlyoffice\tsearch\t-\nfcitx5-lotus\trecommend\tinput\n' >"$PNIX_CART_FILE"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-onlyoffice"
	pnix_cart_installed_cache || true
	printf 'DEBUG pre known=%s cache=<%s> pkg=<%s> installed=%s xbps=<%s> driver=<%s>\n' "${PNIX_CART_INSTALLED_KNOWN:-}" "$(cat "${PNIX_CART_INSTALLED_CACHE:-/dev/null}" 2>/dev/null)" "$(pnix_pkg_name onlyoffice)" "$(
		pnix_cart_profile_installed onlyoffice
		echo $?
	)" "$(command -v xbps-query || true)" "$(ls -l "$PNIX_ROOT/drivers/xbps/xbpsix-query.sh" 2>&1)" >&2
	"$PNIX_ROOT/drivers/xbps/xbpsix-query.sh" --manual >&2
	printf 'DEBUG driver_rc=%s\n' "$?" >&2
	printf '%s\n' "$(pnix_msg msg.cart_reuse)" >"$MOCK_FZF_QUEUE"
	run pnix_cart_resume
	[ "$status" -eq 0 ]
	[ "$(pnix_cart_count)" -eq 1 ]
	[ "$(pnix_cart_list | cut -f1)" = "fcitx5-lotus" ]
	[[ "$output" == *"Skipped installed profile"* ]]
}

@test "cart resume: legacy package rows are skipped and profile rows kept" {
	printf 'profile\tonlyoffice\t-\tsearch\t-\npackage\tfcitx5-unikey\tonlyoffice\trecommend\tinput\n' >"$PNIX_CART_FILE"
	printf '%s\n' "$(pnix_msg msg.cart_reuse)" >"$MOCK_FZF_QUEUE"
	run pnix_cart_resume
	[ "$status" -eq 0 ]
	[ "$(pnix_cart_count)" -eq 1 ]
	[ "$(pnix_cart_list | cut -f1)" = "onlyoffice" ]
	[[ "$output" == *"Legacy cart row for package"* ]]
	! grep -q 'fcitx5-unikey' "$PNIX_CART_FILE"
}

@test "cart resume: corrupt file is backed up" {
	printf 'broken\n' >"$PNIX_CART_FILE"
	run pnix_cart_resume
	[ "$status" -eq 0 ]
	[ ! -f "$PNIX_CART_FILE" ]
	compgen -G "$PNIX_CART_FILE.bak.*" >/dev/null
	[[ "$output" == *"moved to"* ]]
}

@test "cart CLI: list, tsv and path" {
	printf 'onlyoffice\tsearch\t-\n' >"$PNIX_CART_FILE"
	run "$PNIX_ROOT/bin/pnix-cart.sh" list
	[ "$status" -eq 0 ]
	[ "$output" = "onlyoffice" ]

	run "$PNIX_ROOT/bin/pnix-cart.sh" list --tsv
	[ "$status" -eq 0 ]
	[ "$output" = $'onlyoffice\tsearch\t-' ]

	run "$PNIX_ROOT/bin/pnix-cart.sh" path
	[ "$status" -eq 0 ]
	[ "$output" = "$PNIX_CART_FILE" ]
}

@test "cart CLI: remove and prune" {
	printf 'onlyoffice\tsearch\t-\nfcitx5-lotus\trecommend\t-\n' >"$PNIX_CART_FILE"
	run "$PNIX_ROOT/bin/pnix-cart.sh" remove onlyoffice
	[ "$status" -eq 0 ]
	[ "$(wc -l <"$PNIX_CART_FILE")" -eq 1 ]

	export MOCK_MANUAL_PKGS="pnix-deadbeef00-fcitx5-lotus"
	run "$PNIX_ROOT/bin/pnix-cart.sh" prune
	[ "$status" -eq 0 ]
	[ ! -s "$PNIX_CART_FILE" ]
}

@test "cart CLI: clear needs --yes when non-interactive" {
	printf 'onlyoffice\tsearch\t-\n' >"$PNIX_CART_FILE"
	export PNIX_NO_PROMPT=1
	run "$PNIX_ROOT/bin/pnix-cart.sh" clear
	[ "$status" -eq 1 ]
	[[ "$output" == *"--yes"* ]]

	run "$PNIX_ROOT/bin/pnix-cart.sh" clear --yes
	[ "$status" -eq 0 ]
	[ ! -s "$PNIX_CART_FILE" ]
}

@test "cart CLI: no file is empty and path errors" {
	unset PNIX_CART_FILE PNIX_FLOW_CART_FILE
	run "$PNIX_ROOT/bin/pnix-cart.sh" list
	[ "$status" -eq 0 ]
	[ -z "$output" ]

	run "$PNIX_ROOT/bin/pnix-cart.sh" path
	[ "$status" -eq 1 ]
	[[ "$output" == *"No cart file"* ]]
}
