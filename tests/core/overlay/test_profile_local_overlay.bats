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
	export PNIX_PROFILES_ROOT="$BATS_TEST_TMPDIR/profiles"
	export PNIX_LOCAL_PROFILES_ROOT="$PNIX_PROFILES_ROOT/local"
	mkdir -p \
		"$PNIX_PROFILES_ROOT/cached_profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/unused/void"
	git init -q "$PNIX_PROFILES_ROOT"
	git -C "$PNIX_PROFILES_ROOT" config user.name Test
	git -C "$PNIX_PROFILES_ROOT" config user.email test@example.com
}

teardown() {
	pnix_test_assert_clean_repo
}

make_profile() {
	local dir="$1" name="$2" desc="${3:-test profile}"
	mkdir -p "$dir"
	cat >"$dir/${name}.conf" <<EOF
NAME="${name}"
VERSION="1.0"
DESC="${desc}"
DEPS=""
TAGS="pnix"
EOF
}

make_editor() {
	local file="$BATS_TEST_TMPDIR/editor"
	cat >"$file" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >"$BATS_TEST_TMPDIR/editor-args"
exit 0
EOF
	chmod +x "$file"
	export PNIX_EDITOR="$file"
	export PNIX_EDIT_HOOKS=0
	export PNIX_EDIT_HELP=0
}

commit_upstream() {
	git -C "$PNIX_PROFILES_ROOT" add -A
	git -C "$PNIX_PROFILES_ROOT" commit -q -m "upstream"
}

@test "overlay: local profile shadows upstream" {
	make_profile "$PNIX_PROFILES_ROOT/cached_profiles/void/office" office "upstream"
	make_profile "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office" office "local"
	run "$PNIX_ROOT/bin/pnix-list.sh" --details office
	[ "$status" -eq 0 ]
	[[ "$output" == *"Source : local"* ]]
	[[ "$output" == *"local/cached_profiles/void/office"* ]]
}

@test "overlay: root profiles directory is ignored" {
	make_profile "$PNIX_PROFILES_ROOT/profiles/void/rootonly" rootonly
	run "$PNIX_ROOT/bin/pnix-list.sh" --names
	[ "$status" -eq 0 ]
	[[ "$output" != *"rootonly"* ]]
}

@test "overlay: init creates only local directories" {
	rm -rf "$PNIX_PROFILES_ROOT/local"
	run "$PNIX_ROOT/bin/pnix-init.sh"
	[ "$status" -eq 0 ]
	[ -d "$PNIX_PROFILES_ROOT/local/profiles/void" ]
	[ -d "$PNIX_PROFILES_ROOT/local/cached_profiles/void" ]
	[ -d "$PNIX_PROFILES_ROOT/local/unused/void" ]
	[ ! -e "$PNIX_PROFILES_ROOT/profiles" ]
}

@test "overlay: install upstream links to upstream cached" {
	make_profile "$PNIX_PROFILES_ROOT/cached_profiles/void/office" office
	commit_upstream
	run "$PNIX_ROOT/bin/pnix-install.sh" office
	[ "$status" -eq 0 ]
	[ -L "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/office" ]
	[ "$(readlink -f "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/office")" = \
		"$(readlink -f "$PNIX_PROFILES_ROOT/cached_profiles/void/office")" ]
}

@test "overlay: edit upstream forks into local and keeps enabled" {
	make_profile "$PNIX_PROFILES_ROOT/cached_profiles/void/office" office
	commit_upstream
	ln -s "../../../cached_profiles/void/office" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void/office"
	make_editor
	run "$PNIX_ROOT/bin/pnix-edit.sh" -n office
	[ "$status" -eq 0 ]
	[ -f "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/office.conf" ]
	[ -f "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/.pnix-origin" ]
	[ "$(readlink -f "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/office")" = \
		"$(readlink -f "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office")" ]
	[ "$(cat "$BATS_TEST_TMPDIR/editor-args")" = \
		"$(readlink -f "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/office.conf")" ]
}

@test "overlay: edit upstream without enabled link does not enable" {
	make_profile "$PNIX_PROFILES_ROOT/cached_profiles/void/office" office
	commit_upstream
	make_editor
	run "$PNIX_ROOT/bin/pnix-edit.sh" -n office
	[ "$status" -eq 0 ]
	[ -f "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/office.conf" ]
	[ ! -L "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/office" ]
}

@test "overlay: remove upstream only removes the local link" {
	make_profile "$PNIX_PROFILES_ROOT/cached_profiles/void/office" office
	commit_upstream
	ln -s "../../../cached_profiles/void/office" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void/office"
	run "$PNIX_ROOT/bin/pnix-remove.sh" office
	[ "$status" -eq 0 ]
	[ ! -L "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/office" ]
	[ -f "$PNIX_PROFILES_ROOT/cached_profiles/void/office/office.conf" ]
}

@test "overlay: remove -u archives only local definitions" {
	make_profile "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/localapp" localapp
	ln -s "../../cached_profiles/void/localapp" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void/localapp"
	run "$PNIX_ROOT/bin/pnix-remove.sh" -u localapp
	[ "$status" -eq 0 ]
	[ ! -d "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/localapp" ]
	[ -d "$PNIX_LOCAL_PROFILES_ROOT/unused/void/localapp" ]
}

@test "overlay: gc scans only local/profiles" {
	make_profile "$PNIX_PROFILES_ROOT/cached_profiles/void/office" office
	ln -s "$BATS_TEST_TMPDIR/missing" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void/broken"
	run "$PNIX_ROOT/bin/pnix-gc.sh"
	[ "$status" -eq 0 ]
	[ ! -L "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/broken" ]
	[ -f "$PNIX_PROFILES_ROOT/cached_profiles/void/office/office.conf" ]
}

@test "overlay: binary asset is rejected" {
	make_profile "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/bad" bad
	mkdir -p "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/bad/assets"
	printf '\x89PNG\r\n\x1a\n' >"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/bad/assets/icon.png"
	run "$PNIX_ROOT/bin/pnix-install.sh" bad
	[ "$status" -ne 0 ]
	[[ "$output" == *"binary"* || "$output" == *"layout"* ]]
	[ ! -L "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/bad" ]
}

@test "overlay: NAME must match directory and file" {
	mkdir -p "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/mismatch"
	cat >"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/mismatch/mismatch.conf" <<'EOF'
NAME="other"
VERSION="1.0"
DESC="test profile"
DEPS=""
TAGS="pnix"
EOF
	run "$PNIX_ROOT/bin/pnix-install.sh" mismatch
	[ "$status" -ne 0 ]
	[[ "$output" == *"NAME"* ]]
}

@test "overlay: update-profile forks upstream into local" {
	make_profile "$PNIX_PROFILES_ROOT/cached_profiles/void/office" office
	commit_upstream
	run "$PNIX_ROOT/bin/pnix-update-profile.sh" --yes --no-install office vim
	[ "$status" -eq 0 ]
	grep -q 'vim' "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/office.conf"
	! grep -q 'vim' "$PNIX_PROFILES_ROOT/cached_profiles/void/office/office.conf"
}

@test "overlay: check-profiles accepts a valid tree" {
	make_profile "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/localapp" localapp
	run "$PNIX_ROOT/scripts/check-profiles.sh" "$PNIX_PROFILES_ROOT"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Profiles OK"* ]]
}

@test "overlay: check-profiles rejects a binary asset" {
	make_profile "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/bad" bad
	mkdir -p "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/bad/assets"
	printf '\x89PNG\r\n\x1a\n' >"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/bad/assets/icon.png"
	run "$PNIX_ROOT/scripts/check-profiles.sh" "$PNIX_PROFILES_ROOT"
	[ "$status" -ne 0 ]
	[[ "$output" == *"Invalid profile"* ]]
}
