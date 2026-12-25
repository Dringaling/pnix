#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix-search --select-tsv: pick rows without running actions.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	mkdir -p "$PNIX_ROOT/catalog/void" "$PNIX_ROOT/profiles/void/office"
	cat >"$PNIX_ROOT/profiles/void/office/office.conf" <<'EOF'
NAME="office"
VERSION="1.0_1"
DESC="Office profile"
DEPS="
  git
"
TAGS="office"
EOF
	cat >"$PNIX_ROOT/catalog/void/void-official.tsv" <<'EOF'
name	repo_id	desc	note	tags	repo_url	long_desc
libreoffice	void	Bộ văn phòng		office,doc		
EOF
	STUB="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB"
	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
mapfile -t lines
[ ${#lines[@]} -gt 0 ] || exit 1
printf '%s\n' "${lines[@]}"
EOF
	cat >"$STUB/pnix-install" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_INSTALL_LOG:?}"
exit 0
EOF
	chmod +x "$STUB/fzf" "$STUB/pnix-install"
	export PNIX_FZF_BIN="$STUB/fzf"
	export PNIX_INSTALL_BIN="$STUB/pnix-install"
	export MOCK_INSTALL_LOG="$BATS_TEST_TMPDIR/install.log"
	export PNIX_UI=fzf
	export PNIX_ASSUME_TTY=1
	unset PNIX_NO_PROMPT
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "search select-tsv: prints raw selected rows" {
	run "$PNIX_ROOT/bin/pnix-search.sh" --select-tsv office
	[ "$status" -eq 0 ]
	[[ "$output" == *$'profile\toffice\t'* ]]
	[[ "$output" == *$'catalog\tlibreoffice\t'* ]]
	[[ "$output" != *"[profile]"* ]]
}

@test "search select-tsv: does not install or open actions" {
	run "$PNIX_ROOT/bin/pnix-search.sh" --select-tsv office
	[ "$status" -eq 0 ]
	[ ! -s "$MOCK_INSTALL_LOG" ]
	[[ "$output" != *"Install selected"* ]]
}

@test "search select-tsv: conflicts with --plain" {
	run "$PNIX_ROOT/bin/pnix-search.sh" --select-tsv --plain office
	[ "$status" -eq 1 ]
	[[ "$output" == *"cannot be combined"* ]]
}

@test "search select-tsv: needs an interactive UI" {
	export PNIX_NO_PROMPT=1
	run "$PNIX_ROOT/bin/pnix-search.sh" --select-tsv office
	[ "$status" -eq 1 ]
	[[ "$output" == *"interactive UI"* ]]
}
