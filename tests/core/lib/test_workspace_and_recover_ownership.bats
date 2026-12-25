#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Module 132: shared workspace/token bootstrap (utils/workspace.sh), install.sh
# per-distro init, pnix-list --installed without token, direct pnix-recover
# across A/F/B/E with clear logs/hints, and snapshot TOKEN removal in pnix-remove.

load helper

bats_require_minimum_version 1.5.0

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
	export PNIX_DISTRO=void
	export PNIX_FORCE_DISTRO=void
	export PNIX_FORCE_BACKEND=xbps
	export PNIX_FAKE_UID=1000
	export PNIX_FAKE_USER=usera
	export PNIX_NO_SELF_UPDATE_CHECK=1
	unset PNIX_TOKEN PNIX_STATE_FILE PNIX_STATE_DIR PNIX_CONFIG_FILE PNIX_LOCAL_PROFILES_ROOT
	unset XDG_DATA_HOME XDG_CONFIG_HOME XDG_STATE_HOME XDG_CACHE_HOME
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/snapshot.sh
	source "$PNIX_ROOT/utils/snapshot.sh"
}

teardown() {
	chmod -R u+w "$BATS_TEST_TMPDIR" 2>/dev/null || true
	pnix_test_assert_clean_repo
}

make_local_profile() {
	local name="$1" root="${2:-$(pnix_local_cached_dir)}"
	mkdir -p "${root}/${name}"
	cat >"${root}/${name}/${name}.conf" <<EOF
NAME="${name}"
VERSION="1.0_1"
DESC="Profile ${name}"
DEPS="pkg-${name}"
TAGS="test"
EOF
	printf '%s\n' "${root}/${name}/${name}.conf"
}

write_meta() {
	local pkg="$1" prof="$2" tok="$3" uid="$4" user="$5"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/${pkg}.meta" \
		"$pkg" "$prof" "$tok" "$uid" "$user" \
		"2026-01-01T00:00:00Z" "2026-01-02T00:00:00Z" "void"
}

@test "workspace: pnix_workspace_ensure creates distro subdirs and token idempotently, respects readonly" {
	run pnix_workspace_ensure
	[ "$status" -eq 0 ]
	for d in profiles cached_profiles unused backup; do
		[ -d "$HOME/.config/pnix/local/${d}/void" ]
	done
	local state="$HOME/.local/state/pnix/void/state"
	[ -f "$state" ]
	local tok1 tok2
	tok1="$(pnix_token)"
	[[ "$tok1" =~ ^[0-9a-f]{10}$ ]]

	# Second run never overwrites the existing token.
	pnix_workspace_ensure
	tok2="$(pnix_token)"
	[ "$tok1" = "$tok2" ]

	# PNIX_WORKSPACE_READONLY=1 skips creating anything when directories are removed.
	rm -rf "$HOME/.local/state/pnix" "$HOME/.config/pnix/local"
	PNIX_WORKSPACE_READONLY=1 pnix_workspace_ensure
	[ ! -e "$HOME/.local/state/pnix" ]
	[ ! -e "$HOME/.config/pnix/local" ]
}

@test "workspace: install.sh initializes distro subdirs and ownership token without overwriting" {
	cp "$REAL_ROOT/install.sh" "$REAL_ROOT/uninstall.sh" "$PNIX_ROOT/"
	cp "$REAL_ROOT/.pnix.config" "$PNIX_ROOT/" 2>/dev/null || true

	run bash "$PNIX_ROOT/install.sh" --copy --no-rc --no-configure --no-fonts --no-prompt
	[ "$status" -eq 0 ]
	[ -d "$HOME/.config/pnix/local/cached_profiles/void" ]
	[ -d "$HOME/.config/pnix/local/profiles/void" ]
	[ -f "$HOME/.local/state/pnix/void/state" ]
	local tok1 tok2
	tok1="$(pnix_token)"
	[[ "$output" == *"Token:"*"$tok1"* ]]

	# Re-running install.sh preserves the existing token.
	run bash "$PNIX_ROOT/install.sh" --copy --no-rc --no-configure --no-fonts --no-prompt
	[ "$status" -eq 0 ]
	tok2="$(pnix_token)"
	[ "$tok1" = "$tok2" ]
}

@test "workspace: CLI -h never creates state while running a frontend initializes workspace; uninstall keeps state removed" {
	cp "$REAL_ROOT/install.sh" "$REAL_ROOT/uninstall.sh" "$PNIX_ROOT/"
	run "$PNIX_ROOT/bin/pnix-search.sh" -h
	[ "$status" -eq 0 ]
	[ ! -e "$HOME/.local/state/pnix" ]

	# Regular command ensures local distro dirs + token automatically.
	run "$PNIX_ROOT/bin/pnix-list.sh" --plain
	[ "$status" -eq 0 ]
	[ -d "$HOME/.config/pnix/local/cached_profiles/void" ]
	[ -f "$HOME/.local/state/pnix/void/state" ]

	# uninstall.sh --purge-data -y must keep state deleted (never re-created via pnix-list).
	bash "$PNIX_ROOT/install.sh" --copy --no-rc --no-configure --no-fonts --no-prompt >/dev/null
	run bash "$PNIX_ROOT/uninstall.sh" --purge-data -y --no-rc
	[ "$status" -eq 0 ]
	[ ! -e "$HOME/.local/state/pnix" ]
}

@test "workspace: pnix-list --installed works without state token (shows B/E, hides C/D, --pkg-names returns A/F only)" {
	make_local_profile "caseb" >/dev/null
	write_meta "pnix-1111111111-caseb" "caseb" "1111111111" "1000" "usera"
	write_meta "pnix-3333333333-casec" "casec" "3333333333" "1001" "userb"
	export MOCK_INSTALLED="pnix-1111111111-caseb pnix-2222222222-casee pnix-3333333333-casec"
	export MOCK_MANUAL_PKGS="pnix-1111111111-caseb-1.0_1 pnix-2222222222-casee-1.0_1 pnix-3333333333-casec-1.0_1"

	# Even when HOME/.local/state is read-only/unwritable, --installed must not crash on missing token.
	mkdir -p "$HOME/.local"
	chmod 0555 "$HOME/.local"
	run --separate-stderr "$PNIX_ROOT/bin/pnix-list.sh" --installed --plain
	chmod 0755 "$HOME/.local"
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -Eq '^caseb +local +old-token +1111111111 +missing '
	printf '%s\n' "$output" | grep -Eq '^casee +orphan +legacy-token +2222222222 +missing '
	[[ "$output" != *"casec"* ]]
	[[ "$stderr" == *"1 additional pnix package(s) belonging to other user(s)"* ]]

	run "$PNIX_ROOT/bin/pnix-list.sh" --installed --pkg-names
	[ "$status" -eq 0 ]
	[ -z "$output" ]
}

@test "workspace: stray flat profile directly under local/cached_profiles/ triggers stderr hint without breaking stdout" {
	mkdir -p "$HOME/.config/pnix/local/cached_profiles/libreoffice-test"
	cat >"$HOME/.config/pnix/local/cached_profiles/libreoffice-test/libreoffice-test.conf" <<'EOF'
NAME="libreoffice-test"
VERSION="1.0_1"
DESC="Flat misplaced"
DEPS=""
TAGS="pkg"
EOF
	export MOCK_INSTALLED="pnix-0e418d6736-libreoffice-test"
	export MOCK_MANUAL_PKGS="pnix-0e418d6736-libreoffice-test-1.0_1"

	run --separate-stderr "$PNIX_ROOT/bin/pnix-list.sh" --installed --plain
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -Eq '^libreoffice-test +orphan +legacy-token +0e418d6736 +missing '
	[[ "$stderr" == *"libreoffice-test"* ]]
	[[ "$stderr" == *"/void/libreoffice-test"* ]]

	# --pkg-names stays quiet on stderr for flat warning.
	run --separate-stderr "$PNIX_ROOT/bin/pnix-list.sh" --installed --pkg-names
	[ "$status" -eq 0 ]
	[[ "$stderr" != *"libreoffice-test"* ]]
}

@test "drivers: aptix-list and pacmanix-list --tsv support --all-tokens with .meta parity" {
	write_meta "pnix-1111111111-appb" "appb" "1111111111" "1000" "usera"
	write_meta "pnix-3333333333-appc" "appc" "3333333333" "1001" "userb"
	export MOCK_INSTALLED="pnix-1111111111-appb pnix-3333333333-appc"
	export MOCK_MANUAL_PKGS="$MOCK_INSTALLED"
	export MOCK_EXPLICIT_PKGS="$MOCK_INSTALLED"

	run env PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt "$PNIX_ROOT/drivers/apt/aptix-list.sh" --tsv
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -qx $'pnix-1111111111-appb\tappb\t1111111111\t1000\tusera\tinstalled'
	printf '%s\n' "$output" | grep -qx $'pnix-3333333333-appc\tappc\t3333333333\t1001\tuserb\tinstalled'

	run env PNIX_FORCE_DISTRO=arch PNIX_FORCE_BACKEND=pacman "$PNIX_ROOT/drivers/pacman/pacmanix-list.sh" --tsv
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -qx $'pnix-1111111111-appb\tappb\t1111111111\t1000\tusera\tinstalled'
	printf '%s\n' "$output" | grep -qx $'pnix-3333333333-appc\tappc\t3333333333\t1001\tuserb\tinstalled'
}

@test "recover: direct pnix-recover -a -y discovers and rebuilds B/E packages cleanly, ignores C/D, logs conf path" {
	local conf_b conf_e
	conf_b="$(make_local_profile "caseb")"
	conf_e="$(make_local_profile "casee")"
	make_local_profile "casec" >/dev/null

	write_meta "pnix-1111111111-caseb" "caseb" "1111111111" "1000" "usera"
	write_meta "pnix-3333333333-casec" "casec" "3333333333" "1001" "userb"
	export MOCK_INSTALLED="pnix-1111111111-caseb pnix-0e418d6736-casee pnix-3333333333-casec"
	export MOCK_MANUAL_PKGS="pnix-1111111111-caseb-1.0_1 pnix-0e418d6736-casee-1.0_1 pnix-3333333333-casec-1.0_1"

	# Even without pre-existing state token, direct CLI pnix-recover -a -y recovers B and E and skips C.
	run "$PNIX_ROOT/bin/pnix-recover.sh" -a -y
	[ "$status" -eq 0 ]
	[ -f "$HOME/.local/state/pnix/void/state" ]

	local snap_b snap_e snap_c
	snap_b="$(pnix_snapshot_installed_dir caseb)"
	snap_e="$(pnix_snapshot_installed_dir casee)"
	snap_c="$(pnix_snapshot_installed_dir casec)"
	[ -f "${snap_b}/meta" ]
	[ "$(pnix_snapshot_meta "$snap_b" TOKEN)" = "1111111111" ]
	[ "$(pnix_snapshot_meta "$snap_b" PKG_NAME)" = "pnix-1111111111-caseb" ]
	[ -f "${snap_e}/meta" ]
	[ "$(pnix_snapshot_meta "$snap_e" TOKEN)" = "0e418d6736" ]
	[ "$(pnix_snapshot_meta "$snap_e" PKG_NAME)" = "pnix-0e418d6736-casee" ]
	[ ! -e "$snap_c" ]

	[[ "$output" == *"pnix-1111111111-caseb"*"$conf_b"* ]]
	[[ "$output" == *"pnix-0e418d6736-casee"*"$conf_e"* ]]
}

@test "recover: prioritizes current token A/F over old token B/E, warns on multi-old-token unless --token given" {
	pnix_workspace_ensure
	local cur_tok
	cur_tok="$(pnix_token)"
	local conf_both conf_multi
	conf_both="$(make_local_profile "both")"
	conf_multi="$(make_local_profile "multi")"
	export MOCK_INSTALLED="pnix-${cur_tok}-both pnix-1111111111-both pnix-1111111111-multi pnix-2222222222-multi"
	export MOCK_MANUAL_PKGS="pnix-${cur_tok}-both-1.0_1 pnix-1111111111-both-1.0_1 pnix-1111111111-multi-1.0_1 pnix-2222222222-multi-1.0_1"

	run "$PNIX_ROOT/bin/pnix-recover.sh" both -y
	[ "$status" -eq 0 ]
	[ "$(pnix_snapshot_meta "$(pnix_snapshot_installed_dir both)" TOKEN)" = "$cur_tok" ]
	[[ "$output" == *"$conf_both"* ]]

	run "$PNIX_ROOT/bin/pnix-recover.sh" multi -y
	[ "$status" -ne 0 ]
	[[ "$output" == *"Multiple tokens"* ]]
	[[ "$output" == *"--token <HEX>"* ]]

	run "$PNIX_ROOT/bin/pnix-recover.sh" --token 2222222222 multi -y
	[ "$status" -eq 0 ]
	[ "$(pnix_snapshot_meta "$(pnix_snapshot_installed_dir multi)" TOKEN)" = "2222222222" ]
	[[ "$output" == *"$conf_multi"* ]]
}

@test "recover: --dry-run writes nothing and prints pkg, token and conf path" {
	local conf
	conf="$(make_local_profile "dryapp")"
	export MOCK_INSTALLED="pnix-0e418d6736-dryapp"
	export MOCK_MANUAL_PKGS="pnix-0e418d6736-dryapp-1.0_1"

	run "$PNIX_ROOT/bin/pnix-recover.sh" dryapp --dry-run
	[ "$status" -eq 0 ]
	[[ "$output" == *"pnix-0e418d6736-dryapp"*"0e418d6736"*"$conf"* ]]
	[ ! -e "$HOME/.local/state/pnix/void/state" ]
	[ ! -e "$(pnix_snapshot_installed_dir dryapp)" ]
}

@test "recover: missing definition prints every searched path and flat/unused hints" {
	mkdir -p "$HOME/.config/pnix/local/cached_profiles/libreoffice-test"
	cat >"$HOME/.config/pnix/local/cached_profiles/libreoffice-test/libreoffice-test.conf" <<'EOF'
NAME="libreoffice-test"
VERSION="1.0_1"
DESC="Misplaced"
DEPS=""
TAGS="pkg"
EOF
	mkdir -p "$HOME/.config/pnix/local/unused/void/archivedapp"
	cat >"$HOME/.config/pnix/local/unused/void/archivedapp/archivedapp.conf" <<'EOF'
NAME="archivedapp"
VERSION="1.0_1"
DESC="Archived"
DEPS=""
TAGS="pkg"
EOF
	export MOCK_INSTALLED="pnix-0e418d6736-libreoffice-test pnix-0e418d6736-archivedapp"
	export MOCK_MANUAL_PKGS="pnix-0e418d6736-libreoffice-test-1.0_1 pnix-0e418d6736-archivedapp-1.0_1"

	run "$PNIX_ROOT/bin/pnix-recover.sh" libreoffice-test -y
	[ "$status" -ne 0 ]
	[[ "$output" == *"Searched locations for 'libreoffice-test':"* ]]
	[[ "$output" == *"$HOME/.config/pnix/local/profiles/void/libreoffice-test/libreoffice-test.conf"* ]]
	[[ "$output" == *"$HOME/.config/pnix/local/cached_profiles/void/libreoffice-test/libreoffice-test.conf"* ]]
	[[ "$output" == *"missing a distro subdirectory"* ]]
	[[ "$output" == *"/void/libreoffice-test"* ]]

	run "$PNIX_ROOT/bin/pnix-recover.sh" archivedapp -y
	[ "$status" -ne 0 ]
	[[ "$output" == *"found archived profile in unused/"* ]]
	[[ "$output" == *"archivedapp.conf"* ]]
}

@test "recover: interactive picker lists both broken snapshots and installed missing snapshots" {
	local conf_bad conf_miss
	conf_bad="$(make_local_profile "badapp")"
	conf_miss="$(make_local_profile "missapp")"
	pnix_workspace_ensure
	local cur_tok
	cur_tok="$(pnix_token)"
	export MOCK_INSTALLED="pnix-${cur_tok}-badapp pnix-0e418d6736-missapp"
	export MOCK_MANUAL_PKGS="pnix-${cur_tok}-badapp-1.0_1 pnix-0e418d6736-missapp-1.0_1"

	pnix_snapshot_write "$conf_bad" "pnix-${cur_tok}-badapp" "$cur_tok" 0
	pnix_snapshot_commit badapp
	chmod u+w "$(pnix_snapshot_installed_dir badapp)/badapp.conf"
	printf '\n# corrupt\n' >>"$(pnix_snapshot_installed_dir badapp)/badapp.conf"

	local stub="$BATS_TEST_TMPDIR/stub-bin"
	mkdir -p "$stub"
	cat >"$stub/fzf" <<'EOF'
#!/usr/bin/env bash
cat | tee "${BATS_TEST_TMPDIR}/recover-cands"
EOF
	chmod +x "$stub/fzf"

	PNIX_FZF_BIN="$stub/fzf" PNIX_UI=auto PNIX_ASSUME_TTY=1 PNIX_NO_PROMPT=0 \
		run "$PNIX_ROOT/bin/pnix-recover.sh" -y
	[ "$status" -eq 0 ]
	grep -q 'badapp' "$BATS_TEST_TMPDIR/recover-cands"
	grep -q 'missapp' "$BATS_TEST_TMPDIR/recover-cands"
	[ -f "$(pnix_snapshot_installed_dir missapp)/meta" ]
}

@test "remove: removing a recovered B/E snapshot uses the snapshot TOKEN to uninstall the old package" {
	make_local_profile "legacyapp" >/dev/null
	export MOCK_INSTALLED="pnix-0e418d6736-legacyapp"
	export MOCK_MANUAL_PKGS="pnix-0e418d6736-legacyapp-1.0_1"

	run "$PNIX_ROOT/bin/pnix-recover.sh" legacyapp -y
	[ "$status" -eq 0 ]
	[ "$(pnix_snapshot_meta "$(pnix_snapshot_installed_dir legacyapp)" TOKEN)" = "0e418d6736" ]

	# Machine current token differs from 0e418d6736, yet pnix-remove removes pnix-0e418d6736-legacyapp.
	run "$PNIX_ROOT/bin/pnix-remove.sh" legacyapp -y
	[ "$status" -eq 0 ]
	grep -q 'xbps-remove -y pnix-0e418d6736-legacyapp' "$BATS_TEST_TMPDIR/backend-args"
	[ ! -e "$(pnix_snapshot_installed_dir legacyapp)" ]
}
