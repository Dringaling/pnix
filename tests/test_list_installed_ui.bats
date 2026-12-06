#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Module 126/127: aligned columns and interactive fzf UI with .meta preview and
# action menu for pnix-list --installed / --all-tokens (unified pipeline).

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export HOME="$BATS_TEST_TMPDIR/home"
	mkdir -p "$HOME"
	export PNIX_LANG=en
	export PNIX_DISTRO=void
	export PNIX_BACKEND=xbps
	export PNIX_TOKEN=9f8e7d6c5b
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"

	STUB="$BATS_TEST_TMPDIR/stub-bin"
	mkdir -p "$STUB"
}

teardown() {
	pnix_test_assert_clean_repo
}

make_fzf_stub() {
	local pick_line="${1:-1}"
	cat >"$STUB/fzf" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" > "${BATS_TEST_TMPDIR}/fzf-args"
cat > "${BATS_TEST_TMPDIR}/fzf-input"
sed -n "${pick_line}p" "${BATS_TEST_TMPDIR}/fzf-input"
EOF
	chmod +x "$STUB/fzf"
	export PNIX_FZF_BIN="$STUB/fzf"
}

make_gum_stub() {
	local pick_idx="${1:-1}"
	cat >"$STUB/gum" <<EOF
#!/usr/bin/env bash
if [ "\$1" = "choose" ]; then
  shift
  opts=()
  while [ "\$#" -gt 0 ]; do
    case "\$1" in
      --header | --height | --cursor | --selected-prefix | --unselected-prefix | --cursor-prefix | --limit | --timeout)
        shift 2 ;;
      --*)
        shift ;;
      *)
        opts+=("\$1")
        shift ;;
    esac
  done
  printf '%s\n' "\${opts[$((pick_idx - 1))]}"
  exit 0
fi
exit 0
EOF
	chmod +x "$STUB/gum"
	export PNIX_GUM_BIN="$STUB/gum"
}

@test "list-installed-ui: --all-tokens --plain aligns every column for long package names" {
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-ed707f7481-copy-image-to-clipboard.meta" \
		"pnix-ed707f7481-copy-image-to-clipboard" "copy-image-to-clipboard" "ed707f7481" "1000" "void" "2026-01-01T00:00:00Z" "2026-01-02T00:00:00Z" "void"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-ed707f7481-tmux.meta" \
		"pnix-ed707f7481-tmux" "tmux" "ed707f7481" "1000" "void" "2026-01-01T00:00:00Z" "2026-01-02T00:00:00Z" "void"
	export MOCK_INSTALLED="pnix-ed707f7481-copy-image-to-clipboard pnix-ed707f7481-tmux"
	export MOCK_MANUAL_PKGS="pnix-ed707f7481-copy-image-to-clipboard-1.0_1 pnix-ed707f7481-tmux-1.0_1"

	run "$PNIX_ROOT/bin/pnix-list.sh" --all-tokens --plain
	[ "$status" -eq 0 ]

	# TOKEN and VERSION columns start at the same offset on header and rows.
	local hdr_tok long_tok short_tok hdr_ver long_ver short_ver
	hdr_tok="$(printf '%s\n' "$output" | awk 'NR==1 { print index($0, "TOKEN") }')"
	long_tok="$(printf '%s\n' "$output" | awk '/copy-image-to-clipboard/ { print index($0, "ed707f7481") }')"
	short_tok="$(printf '%s\n' "$output" | awk '/ tmux / { print index($0, "ed707f7481") }')"
	[ "$hdr_tok" -eq "$long_tok" ]
	[ "$hdr_tok" -eq "$short_tok" ]
	hdr_ver="$(printf '%s\n' "$output" | awk 'NR==1 { print index($0, "VERSION") }')"
	long_ver="$(printf '%s\n' "$output" | awk '/copy-image-to-clipboard/ { print index($0, "?") }')"
	short_ver="$(printf '%s\n' "$output" | awk '/ tmux / { print index($0, "?") }')"
	[ "$hdr_ver" -eq "$long_ver" ]
	[ "$hdr_ver" -eq "$short_ver" ]
}

@test "list-installed-ui: --plain skips fzf even on a TTY" {
	make_fzf_stub 1
	export MOCK_INSTALLED="pnix-9f8e7d6c5b-tools"
	export MOCK_MANUAL_PKGS="pnix-9f8e7d6c5b-tools-1.0_1"

	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 PNIX_UI=auto "$PNIX_ROOT/bin/pnix-list.sh" --installed --plain
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/fzf-args" ]
	[[ "$output" == *" tools "* ]]
}

@test "list-installed-ui: non-TTY pipe skips fzf and --pkg-names is script friendly" {
	make_fzf_stub 1
	export MOCK_INSTALLED="pnix-9f8e7d6c5b-tools"
	export MOCK_MANUAL_PKGS="pnix-9f8e7d6c5b-tools-1.0_1"

	run bash -c '"$1/bin/pnix-list.sh" --installed --pkg-names' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ "$output" = "pnix-9f8e7d6c5b-tools" ]
	[ ! -e "$BATS_TEST_TMPDIR/fzf-args" ]
}

@test "list-installed-ui: --all-tokens on TTY opens fzf with --preview-row and --no-install prints selection" {
	make_fzf_stub 1
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-a1b2c3d4e5-chrome.meta" \
		"pnix-a1b2c3d4e5-chrome" "chrome" "a1b2c3d4e5" "1000" "usera" "2026-01-01T00:00:00Z" "2026-01-02T00:00:00Z" "void"
	export MOCK_INSTALLED="pnix-a1b2c3d4e5-chrome"
	export MOCK_MANUAL_PKGS="pnix-a1b2c3d4e5-chrome-1.0_1"

	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 PNIX_UI=fzf "$PNIX_ROOT/bin/pnix-list.sh" --all-tokens --no-install
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/fzf-args" ]
	grep -q -- '--preview-row' "$BATS_TEST_TMPDIR/fzf-args"
	[[ "$output" == *"pnix-a1b2c3d4e5-chrome"* ]]
}

@test "list-installed-ui: --preview-row renders .meta fields and profile details" {
	mkdir -p "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/tools"
	cat >"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/tools/tools.conf" <<'EOF'
NAME="tools"
VERSION="1.0_1"
DESC="Everyday CLI tools"
DEPS="ripgrep fd"
EOF
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-9f8e7d6c5b-tools.meta" \
		"pnix-9f8e7d6c5b-tools" "tools" "9f8e7d6c5b" "1001" "userb" "2026-01-01T00:00:00Z" "2026-01-02T00:00:00Z" "void"
	local rows="$BATS_TEST_TMPDIR/rows.txt"
	printf 'cached\tinstalled\tno-snap\ttools\t9f8e7d6c5b\t1.0_1\t2\tEveryday CLI tools\t%s\tpnix-9f8e7d6c5b-tools\t1001\tuserb\n' \
		"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/tools/tools.conf" >"$rows"

	run env PNIX_LIST_ROWS_FILE="$rows" "$PNIX_ROOT/bin/pnix-list.sh" --preview-row 1
	[ "$status" -eq 0 ]
	[[ "$output" == *"Package      : pnix-9f8e7d6c5b-tools"* ]]
	[[ "$output" == *"Profile      : tools"* ]]
	[[ "$output" == *"Token        : 9f8e7d6c5b (current token)"* ]]
	[[ "$output" == *"Owner        : userb (uid=1001)"* ]]
	[[ "$output" == *"Token Created: 2026-01-01T00:00:00Z"* ]]
	[[ "$output" == *"Everyday CLI tools"* ]]
}

@test "list-installed-ui: --preview-row handles missing .meta cleanly" {
	local rows="$BATS_TEST_TMPDIR/rows.txt"
	printf 'orphan\tother-user:?\t-\tlegacy\ta1b2c3d4e5\t?\t-\t-\t-\tpnix-a1b2c3d4e5-legacy\t-\t-\n' >"$rows"

	run env PNIX_LIST_ROWS_FILE="$rows" "$PNIX_ROOT/bin/pnix-list.sh" --preview-row 1
	[ "$status" -eq 0 ]
	[[ "$output" == *"no .meta file"* ]]
	[[ "$output" == *"other token"* ]]
}

@test "list-installed-ui: TTY action Remove calls pnix-remove for own-token selection" {
	make_fzf_stub 1
	export MOCK_INSTALLED="pnix-9f8e7d6c5b-tools"
	export MOCK_MANUAL_PKGS="pnix-9f8e7d6c5b-tools-1.0_1"
	cat >"$STUB/pnix-remove" <<EOF
#!/usr/bin/env bash
printf 'REMOVE:%s\n' "\$*" > "${BATS_TEST_TMPDIR}/action-call"
EOF
	chmod +x "$STUB/pnix-remove"

	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 PNIX_UI=auto PNIX_REMOVE_BIN="$STUB/pnix-remove" \
		"$PNIX_ROOT/bin/pnix-list.sh" --installed --action remove -y
	[ "$status" -eq 0 ]
	grep -qx 'REMOVE:-y tools' "$BATS_TEST_TMPDIR/action-call"
}

@test "list-installed-ui: TTY action Clean old/legacy token calls pnix-gc --token <HEX>" {
	make_fzf_stub 1
	make_gum_stub 2
	export MOCK_INSTALLED="pnix-a1b2c3d4e5-chrome"
	export MOCK_MANUAL_PKGS="pnix-a1b2c3d4e5-chrome-1.0_1"
	cat >"$STUB/pnix-gc" <<EOF
#!/usr/bin/env bash
printf 'GC:%s\n' "\$*" > "${BATS_TEST_TMPDIR}/action-call"
EOF
	chmod +x "$STUB/pnix-gc"

	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 PNIX_UI=auto PNIX_GC_BIN="$STUB/pnix-gc" \
		"$PNIX_ROOT/bin/pnix-list.sh" --all-tokens
	[ "$status" -eq 0 ]
	grep -qx 'GC:--token a1b2c3d4e5' "$BATS_TEST_TMPDIR/action-call"
}

@test "list-installed-ui: empty installed list on TTY prints notice and exits 0" {
	make_fzf_stub 1
	export MOCK_INSTALLED=""
	export MOCK_MANUAL_PKGS=""

	run env -u PNIX_NO_PROMPT PNIX_ASSUME_TTY=1 PNIX_UI=fzf "$PNIX_ROOT/bin/pnix-list.sh" --installed
	[ "$status" -eq 0 ]
	[[ "$output" == *"No installed pnix metapackages found"* ]]
	[ ! -e "$BATS_TEST_TMPDIR/fzf-args" ]
}
