#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Module 135: Ownership guards (Cases A-F) for pnix-install, pnix-remove, and utils/ownership.sh.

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
	export PNIX_UI=plain
	export PNIX_NO_PROMPT=1
	export PNIX_NO_SELF_UPDATE_CHECK=1
	export PNIX_DISTRO=void
	export PNIX_FORCE_DISTRO=void
	export PNIX_BACKEND=xbps
	export PNIX_FORCE_BACKEND=xbps
	export PNIX_STATE_DIR="$BATS_TEST_TMPDIR/state"
	unset PNIX_STATE_FILE
	export PNIX_TOKEN=deadbeef00
	export PNIX_FAKE_UID=1000
	export PNIX_FAKE_USER=usera
	export PNIX_SKIP_GC=1

	STUB="$BATS_TEST_TMPDIR/stub-bin"
	mkdir -p "$STUB"

	# source utils
	# shellcheck source=../../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../../utils/ownership.sh
	source "$PNIX_ROOT/utils/ownership.sh"
	# shellcheck source=../../utils/snapshot.sh
	source "$PNIX_ROOT/utils/snapshot.sh"
}

teardown() {
	chmod -R u+w "$PNIX_STATE_DIR" 2>/dev/null || true
	pnix_test_assert_clean_repo
}

make_profile() {
	local name="$1" extra="${2:-}" hook="${3:-}" layer="${4:-local}"
	local dir
	if [ "$layer" = "upstream" ]; then
		dir="$PNIX_PROFILES_ROOT/cached_profiles/void/$name"
	else
		dir="$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/$name"
	fi
	mkdir -p "$dir"
	cat >"$dir/$name.conf" <<EOF
NAME="$name"
VERSION="1.0_1"
DESC="Test profile $name"
DEPS="curl"
$extra
EOF
	if [ -n "$hook" ]; then
		printf '%s\n' "$hook" >"$dir/$name-hooks.sh"
	fi
	mkdir -p "$PNIX_LOCAL_PROFILES_ROOT/profiles/void"
	ln -sfn "$dir" "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/$name"
	printf '%s\n' "$dir/$name.conf"
}

make_snap_for_token() {
	local conf="$1" name="$2" tok="$3"
	local pkg="pnix-${tok}-${name}"
	pnix_snapshot_write "$conf" "$pkg" "$tok" 0
	pnix_snapshot_commit "$name"
}

write_meta() {
	local pkg="$1" profile="$2" tok="$3" uid="$4" user="$5" stage="${6:-}" parent="${7:-}"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/${pkg}.meta" \
		"$pkg" "$profile" "$tok" "$uid" "$user" \
		"2026-01-01T00:00:00Z" "2026-01-01T00:00:00Z" "void" "$stage" "$parent"
}

@test "ownership helper: classifies A, F, B, E, C, D and falls back from -rN to parent .meta" {
	write_meta pnix-deadbeef00-a a deadbeef00 1000 usera
	write_meta pnix-1111111111-b b 1111111111 1000 usera
	write_meta pnix-2222222222-c c 2222222222 1001 userb
	write_meta pnix-deadbeef00-d d deadbeef00 1001 userb
	write_meta pnix-2222222222-st st 2222222222 1001 userb

	[ "$(pnix_pkg_classify_case pnix-deadbeef00-a)" = "A" ]
	[ "$(pnix_pkg_classify_case pnix-deadbeef00-f)" = "F" ]
	[ "$(pnix_pkg_classify_case pnix-1111111111-b)" = "B" ]
	[ "$(pnix_pkg_classify_case pnix-1111111111-e)" = "E" ]
	[ "$(pnix_pkg_classify_case pnix-2222222222-c)" = "C" ]
	[ "$(pnix_pkg_classify_case pnix-deadbeef00-d)" = "D" ]

	! pnix_pkg_is_other_user pnix-deadbeef00-a
	! pnix_pkg_is_other_user pnix-deadbeef00-f
	! pnix_pkg_is_other_user pnix-1111111111-b
	! pnix_pkg_is_other_user pnix-1111111111-e
	pnix_pkg_is_other_user pnix-2222222222-c
	pnix_pkg_is_other_user pnix-deadbeef00-d
	pnix_pkg_is_other_user pnix-2222222222-st-r1
	[ "$(pnix_pkg_meta_get_with_parent pnix-2222222222-st-r1 OWNER_UID)" = "1001" ]
	[ "$(pnix_pkg_owner_label pnix-deadbeef00-d)" = "other-user:userb(1001)" ]
}

@test "install guard: refuses Case D before hooks/registration and shows token + root hints" {
	local conf
	mkdir -p "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/shared"
	cat >"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/shared/shared.conf" <<EOF
NAME="shared"
VERSION="1.0_1"
DESC="Shared"
DEPS="curl"
EOF
	printf 'pre_install() { touch "%s/pre_install_ran"; }\n' "$BATS_TEST_TMPDIR" \
		>"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/shared/shared-hooks.sh"
	conf="$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/shared/shared.conf"

	export MOCK_INSTALLED="pnix-deadbeef00-shared"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-shared-1.0_1"
	write_meta pnix-deadbeef00-shared shared deadbeef00 1001 userb

	run "$PNIX_ROOT/bin/pnix-install.sh" "$conf"
	[ "$status" -ne 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/pre_install_ran" ]
	[ ! -e "$BATS_TEST_TMPDIR/backend-args" ]
	[ ! -e "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/shared" ]
	[[ "$output" == *"other-user:userb(1001)"* ]]
	[[ "$output" == *"PNIX_TOKEN"* ]]
	[[ "$output" == *"xbps-remove -y pnix-deadbeef00-shared"* ]]
}

@test "install guard: blocks Case D on -r1 stage helper in driver" {
	local conf
	conf="$(make_profile staged 'PRE_DEPS="jq"' 'pre_install() { touch "'"$BATS_TEST_TMPDIR"'/hook_ran"; }')"
	export MOCK_INSTALLED="pnix-deadbeef00-staged-r1"
	write_meta pnix-deadbeef00-staged-r1 staged deadbeef00 1001 userb 1 pnix-deadbeef00-staged

	run "$PNIX_ROOT/drivers/xbps/xbpsix-install.sh" "$conf"
	[ "$status" -ne 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/hook_ran" ]
	[[ "$output" == *"other-user:userb(1001)"* ]]
	[[ "$output" == *"xbps-remove -y pnix-deadbeef00-staged-r1"* ]]
}

@test "remove guard: pnix-remove blocks Case D without running hooks, driver, or unlinking" {
	local conf
	conf="$(make_profile myapp 'OWNED_PATHS="~/owned_file"' 'post_remove() { touch "'"$BATS_TEST_TMPDIR"'/hook_ran"; }')"
	printf 'keep\n' >"$HOME/owned_file"
	make_snap_for_token "$conf" myapp deadbeef00

	export MOCK_INSTALLED="pnix-deadbeef00-myapp"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-myapp-1.0_1"
	write_meta pnix-deadbeef00-myapp myapp deadbeef00 1001 userb

	run "$PNIX_ROOT/bin/pnix-remove.sh" -y myapp
	[ "$status" -ne 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/hook_ran" ]
	[ ! -e "$BATS_TEST_TMPDIR/backend-args" ]
	[ -L "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/myapp" ]
	[ -d "$(pnix_snapshot_installed_dir myapp)" ]
	[ -f "$HOME/owned_file" ]
	[[ "$output" == *"other-user:userb(1001)"* ]]
	[[ "$output" == *"xbps-remove -y pnix-deadbeef00-myapp"* ]]
}

@test "remove guard: pnix-remove --token blocks Case C even with --no-cleanup -y" {
	make_profile myapp >/dev/null
	export MOCK_INSTALLED="pnix-2222222222-myapp"
	export MOCK_MANUAL_PKGS="pnix-2222222222-myapp-1.0_1"
	write_meta pnix-2222222222-myapp myapp 2222222222 1001 userb

	run "$PNIX_ROOT/bin/pnix-remove.sh" --token 2222222222 --no-cleanup -y myapp
	[ "$status" -ne 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/backend-args" ]
	[ -L "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/myapp" ]
	[[ "$output" == *"other-user:userb(1001)"* ]]
	[[ "$output" == *"xbps-remove -y pnix-2222222222-myapp"* ]]
}

@test "remove guard: direct xbpsix-remove blocks -r1 stage helper belonging to another user" {
	local conf
	conf="$(make_profile stageonly '' 'pre_remove() { touch "'"$BATS_TEST_TMPDIR"'/hook_ran"; }')"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-stageonly-r1-1.0_1"
	write_meta pnix-deadbeef00-stageonly-r1 stageonly deadbeef00 1001 userb 1 pnix-deadbeef00-stageonly

	run "$PNIX_ROOT/drivers/xbps/xbpsix-remove.sh" "$conf"
	[ "$status" -ne 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/hook_ran" ]
	! grep -q 'xbps-remove' "$BATS_TEST_TMPDIR/backend-args" 2>/dev/null
	[[ "$output" == *"other-user:userb(1001)"* ]]
}

@test "remove B/E: auto-detects single B package with snapshot and removes pkg + -r1 + snapshot" {
	local conf
	conf="$(make_profile oldapp '' 'post_remove() { touch "'"$BATS_TEST_TMPDIR"'/be_hook"; }')"
	make_snap_for_token "$conf" oldapp 1111111111

	export MOCK_INSTALLED="pnix-1111111111-oldapp pnix-1111111111-oldapp-r1"
	export MOCK_MANUAL_PKGS="pnix-1111111111-oldapp-1.0_1 pnix-1111111111-oldapp-r1-1.0_1"
	write_meta pnix-1111111111-oldapp oldapp 1111111111 1000 usera

	run "$PNIX_ROOT/bin/pnix-remove.sh" -y oldapp
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/be_hook" ]
	[ ! -e "$(pnix_snapshot_installed_dir oldapp)" ]
	grep -q 'xbps-remove -y pnix-1111111111-oldapp$' "$BATS_TEST_TMPDIR/backend-args"
	grep -q 'xbps-remove -y pnix-1111111111-oldapp-r1$' "$BATS_TEST_TMPDIR/backend-args"
}

@test "remove B/E: refuses plain CLI when multiple B/E tokens exist for same profile" {
	make_profile dup >/dev/null
	export MOCK_INSTALLED="pnix-1111111111-dup pnix-2222222222-dup"
	export MOCK_MANUAL_PKGS="pnix-1111111111-dup-1.0_1 pnix-2222222222-dup-1.0_1"
	write_meta pnix-1111111111-dup dup 1111111111 1000 usera

	run "$PNIX_ROOT/bin/pnix-remove.sh" -y dup
	[ "$status" -ne 0 ]
	[[ "$output" == *"--token"* ]]
	[[ "$output" == *"1111111111"* ]]
	[[ "$output" == *"2222222222"* ]]
	[ ! -e "$BATS_TEST_TMPDIR/backend-args" ]
}

@test "remove B/E: blocks un-snapshotted B/E on plain CLI without hooks, owned cleanup, or unlinking" {
	local conf
	conf="$(make_profile nosnap 'OWNED_PATHS="~/keep_be"' 'post_remove() { touch "'"$BATS_TEST_TMPDIR"'/hook_ran"; }')"
	printf 'keep\n' >"$HOME/keep_be"
	export MOCK_INSTALLED="pnix-1111111111-nosnap"
	export MOCK_MANUAL_PKGS="pnix-1111111111-nosnap-1.0_1"
	write_meta pnix-1111111111-nosnap nosnap 1111111111 1000 usera

	run "$PNIX_ROOT/bin/pnix-remove.sh" -y nosnap
	[ "$status" -ne 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/hook_ran" ]
	[ ! -e "$BATS_TEST_TMPDIR/backend-args" ]
	[ -f "$HOME/keep_be" ]
	[ -L "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/nosnap" ]
	[[ "$output" == *"pnix-recover --token 1111111111 nosnap"* ]]
	[[ "$output" == *"pnix-remove --token 1111111111 nosnap"* ]]
}

@test "remove B/E: --no-cleanup removes single B/E package + -r1 under resolved token" {
	make_profile bepkg >/dev/null
	export MOCK_INSTALLED="pnix-1111111111-bepkg pnix-1111111111-bepkg-r1"
	export MOCK_MANUAL_PKGS="pnix-1111111111-bepkg-1.0_1 pnix-1111111111-bepkg-r1-1.0_1"
	write_meta pnix-1111111111-bepkg bepkg 1111111111 1000 usera

	run "$PNIX_ROOT/bin/pnix-remove.sh" --no-cleanup -y bepkg
	[ "$status" -eq 0 ]
	grep -q 'xbps-remove -y pnix-1111111111-bepkg$' "$BATS_TEST_TMPDIR/backend-args"
	grep -q 'xbps-remove -y pnix-1111111111-bepkg-r1$' "$BATS_TEST_TMPDIR/backend-args"
}

@test "remove A/F vs B/E overlap: plain CLI prioritizes A/F; --token B removes only B and keeps A state" {
	local conf
	conf="$(make_profile tmux '' 'post_remove() { touch "'"$BATS_TEST_TMPDIR"'/af_hook"; }')"
	make_snap_for_token "$conf" tmux deadbeef00

	export MOCK_INSTALLED="pnix-deadbeef00-tmux pnix-1111111111-tmux pnix-1111111111-tmux-r1"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-tmux-1.0_1 pnix-1111111111-tmux-1.0_1 pnix-1111111111-tmux-r1-1.0_1"
	write_meta pnix-deadbeef00-tmux tmux deadbeef00 1000 usera
	write_meta pnix-1111111111-tmux tmux 1111111111 1000 usera

	# First remove B via --token: package-only because snapshot belongs to A; keeps A symlink, snapshot, and local dir (even with -u).
	run "$PNIX_ROOT/bin/pnix-remove.sh" --token 1111111111 -u -y tmux
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/af_hook" ]
	grep -q 'xbps-remove -y pnix-1111111111-tmux$' "$BATS_TEST_TMPDIR/backend-args"
	grep -q 'xbps-remove -y pnix-1111111111-tmux-r1$' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-deadbeef00-tmux' "$BATS_TEST_TMPDIR/backend-args"
	[ -d "$(pnix_snapshot_installed_dir tmux)" ]
	[ -L "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/tmux" ]
	[ -d "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/tmux" ]
	[ -z "$(ls -A "$PNIX_LOCAL_PROFILES_ROOT/unused/void" 2>/dev/null || true)" ]

	# Simulate B removed from system; plain remove now prioritizes and cleans A.
	export MOCK_INSTALLED="pnix-deadbeef00-tmux"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-tmux-1.0_1"
	run "$PNIX_ROOT/bin/pnix-remove.sh" -y tmux
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/af_hook" ]
	[ ! -e "$(pnix_snapshot_installed_dir tmux)" ]
	[ ! -L "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/tmux" ]
}

@test "picker remove: shows A/F/B/E with missing-snapshot sorted last and enforces 3-option handling" {
	local conf_ok conf_missing conf_orphan
	conf_ok="$(make_profile alpha)"
	make_snap_for_token "$conf_ok" alpha deadbeef00

	conf_missing="$(make_profile beta 'OWNED_PATHS="~/beta_owned"' 'post_remove() { touch "'"$BATS_TEST_TMPDIR"'/beta_hook"; }')"
	printf 'beta\n' >"$HOME/beta_owned"

	conf_orphan="$(make_profile gamma)"
	rm -f "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/gamma"

	export MOCK_INSTALLED="pnix-deadbeef00-alpha pnix-1111111111-beta pnix-1111111111-beta-r1 pnix-deadbeef00-nofile pnix-9999999999-gamma"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-alpha-1.0_1 pnix-1111111111-beta-1.0_1 pnix-1111111111-beta-r1-1.0_1 pnix-deadbeef00-nofile-1.0_1 pnix-9999999999-gamma-1.0_1"
	write_meta pnix-deadbeef00-alpha alpha deadbeef00 1000 usera
	write_meta pnix-1111111111-beta beta 1111111111 1000 usera

	# Capture picker input and pick alpha (valid snap) + beta (no snap) + nofile (orphan no snap)
	cat >"$STUB/fzf" <<EOF
#!/usr/bin/env bash
cat >"${BATS_TEST_TMPDIR}/fzf-input"
awk -F'\t' '\$1 == "alpha" || \$1 == "beta" || \$1 == "nofile"' "${BATS_TEST_TMPDIR}/fzf-input"
EOF
	chmod +x "$STUB/fzf"
	export PNIX_FZF_BIN="$STUB/fzf"
	export PNIX_GUM_BIN="$STUB/no-such-gum"
	export PNIX_UI=auto
	export PNIX_ASSUME_TTY=1
	unset PNIX_NO_PROMPT

	# 1) Choice (a) Skip (Enter): alpha removed; beta & nofile skipped
	run bash -c 'printf "\n" | "$1/bin/pnix-remove.sh"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	# Assert missing-snapshot rows were sorted after valid-snapshot row alpha
	local line_alpha line_beta line_nofile
	line_alpha=$(grep -n '^alpha	' "$BATS_TEST_TMPDIR/fzf-input" | cut -d: -f1)
	line_beta=$(grep -n '^beta	' "$BATS_TEST_TMPDIR/fzf-input" | cut -d: -f1)
	line_nofile=$(grep -n '^nofile	' "$BATS_TEST_TMPDIR/fzf-input" | cut -d: -f1)
	[ "$line_alpha" -lt "$line_beta" ]
	[ "$line_alpha" -lt "$line_nofile" ]
	grep -q '	1111111111	\[old-token, no-snapshot\]$' "$BATS_TEST_TMPDIR/fzf-input"
	grep -q '	deadbeef00	\[installed, no-snapshot, orphan\]$' "$BATS_TEST_TMPDIR/fzf-input"
	grep -q 'xbps-remove -y pnix-deadbeef00-alpha$' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-1111111111-beta' "$BATS_TEST_TMPDIR/backend-args"
	! grep -q 'pnix-deadbeef00-nofile' "$BATS_TEST_TMPDIR/backend-args"

	# 2) Choice (b) Recover & remove: beta recovers & runs hook; nofile fails recover, confirm "y" runs pkg-only
	: >"$BATS_TEST_TMPDIR/backend-args"
	export MOCK_INSTALLED="pnix-1111111111-beta pnix-1111111111-beta-r1 pnix-deadbeef00-nofile"
	export MOCK_MANUAL_PKGS="pnix-1111111111-beta-1.0_1 pnix-1111111111-beta-r1-1.0_1 pnix-deadbeef00-nofile-1.0_1"
	run bash -c 'printf "2\ny\n" | "$1/bin/pnix-remove.sh" -y' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/beta_hook" ]
	[ ! -e "$HOME/beta_owned" ]
	[ ! -e "$(pnix_snapshot_installed_dir beta)" ]
	grep -q 'xbps-remove -y pnix-1111111111-beta$' "$BATS_TEST_TMPDIR/backend-args"
	grep -q 'xbps-remove -y pnix-1111111111-beta-r1$' "$BATS_TEST_TMPDIR/backend-args"
	grep -q 'xbps-remove -y pnix-deadbeef00-nofile$' "$BATS_TEST_TMPDIR/backend-args"
}

@test "picker remove: choice (c) removes package + -r1 without running hooks or deleting OWNED_PATHS" {
	make_profile beta 'OWNED_PATHS="~/beta_keep"' 'post_remove() { touch "'"$BATS_TEST_TMPDIR"'/beta_c_hook"; }' >/dev/null
	printf 'keep\n' >"$HOME/beta_keep"

	export MOCK_INSTALLED="pnix-1111111111-beta pnix-1111111111-beta-r1"
	export MOCK_MANUAL_PKGS="pnix-1111111111-beta-1.0_1 pnix-1111111111-beta-r1-1.0_1"
	write_meta pnix-1111111111-beta beta 1111111111 1000 usera

	cat >"$STUB/fzf" <<EOF
#!/usr/bin/env bash
cat >"${BATS_TEST_TMPDIR}/fzf-input"
awk -F'\t' '\$1 == "beta"' "${BATS_TEST_TMPDIR}/fzf-input"
EOF
	chmod +x "$STUB/fzf"
	export PNIX_FZF_BIN="$STUB/fzf"
	export PNIX_GUM_BIN="$STUB/no-such-gum"
	export PNIX_UI=auto
	export PNIX_ASSUME_TTY=1
	unset PNIX_NO_PROMPT

	run bash -c 'printf "3\n" | "$1/bin/pnix-remove.sh"' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ ! -e "$BATS_TEST_TMPDIR/beta_c_hook" ]
	[ -f "$HOME/beta_keep" ]
	grep -q 'xbps-remove -y pnix-1111111111-beta$' "$BATS_TEST_TMPDIR/backend-args"
	grep -q 'xbps-remove -y pnix-1111111111-beta-r1$' "$BATS_TEST_TMPDIR/backend-args"
}
