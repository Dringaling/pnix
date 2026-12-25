#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Shared action menu: install, create and modify.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/list.sh
	source "$PNIX_ROOT/utils/list.sh"
	# shellcheck source=../utils/profile.sh
	source "$PNIX_ROOT/utils/profile.sh"
	# shellcheck source=../utils/search.sh
	source "$PNIX_ROOT/utils/search.sh"
	# shellcheck source=../utils/actions.sh
	source "$PNIX_ROOT/utils/actions.sh"
	export PNIX_DISTRO=void
	export PNIX_UI=plain
	mkdir -p "$PNIX_ROOT/cached_profiles/void/office"
	cat >"$PNIX_ROOT/cached_profiles/void/office/office.conf" <<'EOF'
NAME="office"
VERSION="1.0_1"
DESC="Office profile"
DEPS="
  git
"
TAGS="pnix metapackage"
EOF
	STUB="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB"
	cat >"$STUB/pnix-install" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_INSTALL_LOG:?}"
exit 0
EOF
	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
skip=0
for arg in "$@"; do
	[ "$arg" = "--header-lines" ] && skip=1
done
mapfile -t lines
[ ${#lines[@]} -gt "$skip" ] || exit 1
printf '%s\n' "${lines[$skip]}"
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
	chmod +x "$STUB/pnix-install" "$STUB/fzf" "$PNIX_ROOT/bin/pnix-create-profile.sh" "$PNIX_ROOT/bin/pnix-update-profile.sh"
	export PNIX_INSTALL_BIN="$STUB/pnix-install"
	export PNIX_FZF_BIN="$STUB/fzf"
	export PNIX_UI=fzf
	export PNIX_ASSUME_TTY=1
	export MOCK_INSTALL_LOG="$BATS_TEST_TMPDIR/install.log"
	export MOCK_CREATE_LOG="$BATS_TEST_TMPDIR/create.log"
	export MOCK_UPDATE_LOG="$BATS_TEST_TMPDIR/update.log"
	unset PNIX_NO_PROMPT
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "actions: install selected profiles" {
	run pnix_actions_install 1 office
	[ "$status" -eq 0 ]
	grep -q -- '-y office' "$MOCK_INSTALL_LOG"
}

@test "actions: create a profile with name, description and tags" {
	export PNIX_ACTIONS_TAGS="office"
	run bash -c 'source "$1/utils/common.sh"; source "$1/utils/list.sh"; source "$1/utils/profile.sh"; source "$1/utils/search.sh"; source "$1/utils/actions.sh"; printf "newprofile\nMy tools\n\n" | pnix_actions_create 1 1 lib a' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	grep -q 'newprofile' "$MOCK_CREATE_LOG"
	grep -q -- '--packages lib,a' "$MOCK_CREATE_LOG"
	grep -q -- '--desc My tools' "$MOCK_CREATE_LOG"
	grep -q -- '--tags office' "$MOCK_CREATE_LOG"
	grep -q -- '--no-enable' "$MOCK_CREATE_LOG"
}

@test "actions: modify picks a profile and forwards packages" {
	run bash -c 'source "$1/utils/common.sh"; source "$1/utils/list.sh"; source "$1/utils/profile.sh"; source "$1/utils/search.sh"; source "$1/utils/actions.sh"; printf "1\n" | pnix_actions_modify merge 1 1 vim' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	grep -q 'office' "$MOCK_UPDATE_LOG"
	grep -q -- '--packages vim' "$MOCK_UPDATE_LOG"
}

@test "actions: replace uses --replace" {
	run bash -c 'source "$1/utils/common.sh"; source "$1/utils/list.sh"; source "$1/utils/profile.sh"; source "$1/utils/search.sh"; source "$1/utils/actions.sh"; printf "1\n" | pnix_actions_modify replace 1 1 vim' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	grep -q -- '--replace' "$MOCK_UPDATE_LOG"
}

@test "actions: pnix_actions_join_packages extracts 2nd field for 2-part and 3-part payloads" {
	run pnix_actions_join_packages "void:tmux" "community:bitwarden:d77void" "void:ImageMagick"
	[ "$status" -eq 0 ]
	[ "$output" = "tmux,bitwarden,ImageMagick" ]
}
