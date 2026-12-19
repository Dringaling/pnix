#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Verification & reproduction tests for discussions/031 #3 (symlinks, force reinstall, snapshot recover).

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "Mục 3.1 guard: pnix-install -f recreates missing local/profiles symlink and survives pnix-gc" {
	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/myapp"
	cat >"$PNIX_ROOT/local/cached_profiles/void/myapp/myapp.conf" <<'EOF'
NAME="myapp"
VERSION="1.0_1"
DESC="test profile"
DEPS="jq"
TAGS="pnix"
EOF
	# Ensure symlink in local/profiles/void/ is absent before force-reinstall.
	rm -f "$PNIX_ROOT/local/profiles/void/myapp"

	run "$PNIX_ROOT/bin/pnix-install.sh" -f -y myapp
	[ "$status" -eq 0 ]
	[ -L "$PNIX_ROOT/local/profiles/void/myapp" ]

	export MOCK_INSTALLED="pnix-deadbeef00-myapp"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-myapp-1.0_1"
	run "$PNIX_ROOT/bin/pnix-gc.sh" -y
	[ "$status" -eq 0 ]
	! grep -q 'xbps-remove .*pnix-deadbeef00-myapp' "$BATS_TEST_TMPDIR/backend-args" || return 1
}

@test "Mục 3.1b guard: pnix-list --action reinstall on legacy-token recreates symlink and snapshot" {
	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/legapp"
	cat >"$PNIX_ROOT/local/cached_profiles/void/legapp/legapp.conf" <<'EOF'
NAME="legapp"
VERSION="1.0_1"
DESC="legacy profile"
DEPS="jq"
TAGS="pnix"
EOF
	export MOCK_INSTALLED="pnix-1111111111-legapp"
	export MOCK_MANUAL_PKGS="pnix-1111111111-legapp-1.0_1"
	local fzf_stub="$BATS_TEST_TMPDIR/fzf_stub"
	cat >"$fzf_stub" <<'EOF'
#!/usr/bin/env bash
sed -n '2p'
EOF
	chmod +x "$fzf_stub"
	unset PNIX_NO_PROMPT
	PNIX_ASSUME_TTY=1 PNIX_FZF_BIN="$fzf_stub" PNIX_UI=fzf run "$PNIX_ROOT/bin/pnix-list.sh" --installed --action reinstall -y legapp
	[ "$status" -eq 0 ]
	[ -L "$PNIX_ROOT/local/profiles/void/legapp" ]
	[ -d "$PNIX_STATE_DIR/void/installed/legapp" ]
}

@test "Mục 3.2a bug: pnix-recover rejects local/cached_profiles missing required fields (VERSION/DESC/DEPS)" {
	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/badprof"
	cat >"$PNIX_ROOT/local/cached_profiles/void/badprof/badprof.conf" <<'EOF'
NAME="badprof"
EOF
	export MOCK_INSTALLED="pnix-deadbeef00-badprof"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-badprof-1.0_1"

	run "$PNIX_ROOT/bin/pnix-recover.sh" -y badprof
	[ "$status" -ne 0 ]
	[ ! -d "$PNIX_STATE_DIR/void/installed/badprof" ]
}

@test "Mục 3.2b bug: pnix-recover rejects profile with invalid hooks syntax and cleans staging" {
	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/badhook"
	cat >"$PNIX_ROOT/local/cached_profiles/void/badhook/badhook.conf" <<'EOF'
NAME="badhook"
VERSION="1.0_1"
DESC="bad hooks"
DEPS="jq"
TAGS="pkg"
EOF
	cat >"$PNIX_ROOT/local/cached_profiles/void/badhook/badhook-hooks.sh" <<'EOF'
post_install() {
  if true; then
EOF
	export MOCK_INSTALLED="pnix-deadbeef00-badhook"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-badhook-1.0_1"

	run "$PNIX_ROOT/bin/pnix-recover.sh" -y badhook
	[ "$status" -ne 0 ]
	[ ! -d "$PNIX_STATE_DIR/void/installed/badhook" ]
	[ ! -d "$PNIX_STATE_DIR/void/staging/badhook" ]
}

@test "Mục 3.2c bug: pnix-recover does not quarantine existing valid snapshot if new snapshot write fails" {
	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/failprof/assets"
	cat >"$PNIX_ROOT/local/cached_profiles/void/failprof/failprof.conf" <<'EOF'
NAME="failprof"
VERSION="1.0_1"
DESC="fail mid-way"
DEPS="jq"
TAGS="pkg"
EOF
	# Put a binary (NUL byte) file in assets/ so pnix_snapshot_write fails mid-way.
	printf '\x00\x01\x02' >"$PNIX_ROOT/local/cached_profiles/void/failprof/assets/bin.dat"
	export MOCK_INSTALLED="pnix-deadbeef00-failprof"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-failprof-1.0_1"

	run "$PNIX_ROOT/bin/pnix-recover.sh" -y failprof
	[ "$status" -ne 0 ]
	[ ! -d "$PNIX_STATE_DIR/void/installed/failprof" ]
	[ ! -d "$PNIX_STATE_DIR/void/staging/failprof" ]
}

@test "Mục 3.3 bug: pnix-recover --token <old> does not skip when installed snapshot belongs to another token" {
	. "$PNIX_ROOT/utils/detect.sh"
	. "$PNIX_ROOT/utils/common.sh"
	. "$PNIX_ROOT/utils/state.sh"
	. "$PNIX_ROOT/utils/snapshot.sh"
	pnix_detect_env
	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/tokapp"
	cat >"$PNIX_ROOT/local/cached_profiles/void/tokapp/tokapp.conf" <<'EOF'
NAME="tokapp"
VERSION="1.0_1"
DESC="token app"
DEPS="jq"
TAGS="pkg"
EOF
	# Existing valid snapshot belongs to deadbeef00, NOT 1111111111.
	pnix_snapshot_write "$PNIX_ROOT/local/cached_profiles/void/tokapp/tokapp.conf" \
		"pnix-deadbeef00-tokapp" "deadbeef00" 0
	pnix_snapshot_commit "tokapp"

	export MOCK_INSTALLED="pnix-1111111111-tokapp"
	export MOCK_MANUAL_PKGS="pnix-1111111111-tokapp-1.0_1"

	run "$PNIX_ROOT/bin/pnix-recover.sh" --token 1111111111 -y tokapp
	[ "$status" -eq 0 ]
	[ "$(pnix_snapshot_meta "$PNIX_STATE_DIR/void/installed/tokapp" TOKEN)" = "1111111111" ]
}

@test "Mục 3.2d bug: pnix-recover keeps the installed snapshot when the new snapshot write fails" {
	. "$PNIX_ROOT/utils/detect.sh"
	. "$PNIX_ROOT/utils/common.sh"
	. "$PNIX_ROOT/utils/state.sh"
	. "$PNIX_ROOT/utils/snapshot.sh"
	pnix_detect_env
	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/keepapp"
	cat >"$PNIX_ROOT/local/cached_profiles/void/keepapp/keepapp.conf" <<'EOF'
NAME="keepapp"
VERSION="1.0_1"
DESC="keep me"
DEPS="jq"
TAGS="pkg"
EOF
	# Existing valid snapshot under deadbeef00, while the package uses 1111111111.
	pnix_snapshot_write "$PNIX_ROOT/local/cached_profiles/void/keepapp/keepapp.conf" \
		"pnix-deadbeef00-keepapp" "deadbeef00" 0
	pnix_snapshot_commit "keepapp"
	# A file where the staging directory should be makes pnix_snapshot_write fail
	# after validation, so the old snapshot must stay where it is.
	mkdir -p "$PNIX_STATE_DIR/void"
	rm -rf "$PNIX_STATE_DIR/void/staging"
	printf 'blocked\n' >"$PNIX_STATE_DIR/void/staging"

	export MOCK_INSTALLED="pnix-1111111111-keepapp"
	export MOCK_MANUAL_PKGS="pnix-1111111111-keepapp-1.0_1"

	run "$PNIX_ROOT/bin/pnix-recover.sh" --token 1111111111 -y keepapp
	[ "$status" -ne 0 ]
	[ "$(pnix_snapshot_meta "$PNIX_STATE_DIR/void/installed/keepapp" TOKEN)" = "deadbeef00" ]
	[ ! -d "$PNIX_STATE_DIR/void/broken" ] || ! compgen -G "$PNIX_STATE_DIR/void/broken/keepapp.*" >/dev/null
}

@test "Mục 3.3b bug: pnix-list reports no-snap when the snapshot belongs to another token" {
	. "$PNIX_ROOT/utils/detect.sh"
	. "$PNIX_ROOT/utils/common.sh"
	. "$PNIX_ROOT/utils/state.sh"
	. "$PNIX_ROOT/utils/snapshot.sh"
	pnix_detect_env
	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/toklist"
	cat >"$PNIX_ROOT/local/cached_profiles/void/toklist/toklist.conf" <<'EOF'
NAME="toklist"
VERSION="1.0_1"
DESC="token list"
DEPS="jq"
TAGS="pkg"
EOF
	# Valid snapshot belongs to deadbeef00, but the installed package is 1111111111.
	pnix_snapshot_write "$PNIX_ROOT/local/cached_profiles/void/toklist/toklist.conf" \
		"pnix-deadbeef00-toklist" "deadbeef00" 0
	pnix_snapshot_commit "toklist"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/pnix-1111111111-toklist.meta" \
		"pnix-1111111111-toklist" "toklist" "1111111111" "1000" "usera" \
		"2026-01-01T00:00:00Z" "2026-01-02T00:00:00Z" "void"

	export MOCK_INSTALLED="pnix-1111111111-toklist"
	export MOCK_MANUAL_PKGS="pnix-1111111111-toklist-1.0_1"

	run "$PNIX_ROOT/bin/pnix-list.sh" --installed --plain
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -Eq '^toklist[[:space:]]+(local|cached)[[:space:]]+old-token[[:space:]]+1111111111[[:space:]]+missing'
}

@test "Force-reinstall case 1: no existing token generates token, symlinks local/profiles, creates snapshot" {
	. "$PNIX_ROOT/utils/detect.sh"
	. "$PNIX_ROOT/utils/common.sh"
	. "$PNIX_ROOT/utils/state.sh"
	. "$PNIX_ROOT/utils/snapshot.sh"
	pnix_detect_env

	rm -f "$(pnix_state_file)"
	unset PNIX_TOKEN
	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/notok"
	cat >"$PNIX_ROOT/local/cached_profiles/void/notok/notok.conf" <<'EOF'
NAME="notok"
VERSION="1.0_1"
DESC="no token"
DEPS="jq"
TAGS="pkg"
EOF

	run "$PNIX_ROOT/bin/pnix-install.sh" -f -y notok
	[ "$status" -eq 0 ]
	[ -L "$PNIX_ROOT/local/profiles/void/notok" ]
	[ -d "$PNIX_STATE_DIR/void/installed/notok" ]
	local tok
	tok="$(pnix_token)"
	[ -n "$tok" ]
	[ "$(pnix_snapshot_meta "$PNIX_STATE_DIR/void/installed/notok" TOKEN)" = "$tok" ]
}

@test "Force-reinstall case 2: legacy-token + no-snapshot via pnix-install -f creates symlink and snapshot" {
	. "$PNIX_ROOT/utils/detect.sh"
	. "$PNIX_ROOT/utils/common.sh"
	. "$PNIX_ROOT/utils/state.sh"
	. "$PNIX_ROOT/utils/snapshot.sh"
	pnix_detect_env

	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/legnosnap"
	cat >"$PNIX_ROOT/local/cached_profiles/void/legnosnap/legnosnap.conf" <<'EOF'
NAME="legnosnap"
VERSION="1.0_1"
DESC="legacy no snap"
DEPS="jq"
TAGS="pkg"
EOF
	export MOCK_INSTALLED="pnix-1111111111-legnosnap"
	export MOCK_MANUAL_PKGS="pnix-1111111111-legnosnap-1.0_1"

	run "$PNIX_ROOT/bin/pnix-install.sh" -f -y legnosnap
	[ "$status" -eq 0 ]
	[ -L "$PNIX_ROOT/local/profiles/void/legnosnap" ]
	[ "$(pnix_snapshot_status legnosnap deadbeef00)" = "valid" ]
}

@test "Force-reinstall case 3: legacy-token + legacy-snapshot (no meta/SNAPSHOT_HASH) replaces snapshot and keeps symlink" {
	. "$PNIX_ROOT/utils/detect.sh"
	. "$PNIX_ROOT/utils/common.sh"
	. "$PNIX_ROOT/utils/state.sh"
	. "$PNIX_ROOT/utils/snapshot.sh"
	pnix_detect_env

	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/legsnap"
	cat >"$PNIX_ROOT/local/cached_profiles/void/legsnap/legsnap.conf" <<'EOF'
NAME="legsnap"
VERSION="1.0_1"
DESC="legacy snap"
DEPS="jq"
TAGS="pkg"
EOF
	# Simulate a legacy snapshot dir in installed/ without meta or SNAPSHOT_HASH.
	mkdir -p "$PNIX_STATE_DIR/void/installed/legsnap"
	cp "$PNIX_ROOT/local/cached_profiles/void/legsnap/legsnap.conf" \
		"$PNIX_STATE_DIR/void/installed/legsnap/legsnap.conf"
	pnix_snapshot_seal "$PNIX_STATE_DIR/void/installed/legsnap"

	export MOCK_INSTALLED="pnix-1111111111-legsnap"
	export MOCK_MANUAL_PKGS="pnix-1111111111-legsnap-1.0_1"

	run "$PNIX_ROOT/bin/pnix-install.sh" -f -y legsnap
	[ "$status" -eq 0 ]
	[ -L "$PNIX_ROOT/local/profiles/void/legsnap" ]
	[ "$(pnix_snapshot_status legsnap deadbeef00)" = "valid" ]
}

@test "Force-reinstall case 4: correct token + missing snapshot creates symlink and valid snapshot" {
	. "$PNIX_ROOT/utils/detect.sh"
	. "$PNIX_ROOT/utils/common.sh"
	. "$PNIX_ROOT/utils/state.sh"
	. "$PNIX_ROOT/utils/snapshot.sh"
	pnix_detect_env

	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/curnosnap"
	cat >"$PNIX_ROOT/local/cached_profiles/void/curnosnap/curnosnap.conf" <<'EOF'
NAME="curnosnap"
VERSION="1.0_1"
DESC="cur no snap"
DEPS="jq"
TAGS="pkg"
EOF
	export MOCK_INSTALLED="pnix-deadbeef00-curnosnap"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-curnosnap-1.0_1"

	run "$PNIX_ROOT/bin/pnix-install.sh" -f -y curnosnap
	[ "$status" -eq 0 ]
	[ -L "$PNIX_ROOT/local/profiles/void/curnosnap" ]
	[ "$(pnix_snapshot_status curnosnap deadbeef00)" = "valid" ]
}

@test "Force-reinstall case 5: correct token + snapshot missing meta/SNAPSHOT_HASH repairs snapshot and keeps symlink" {
	. "$PNIX_ROOT/utils/detect.sh"
	. "$PNIX_ROOT/utils/common.sh"
	. "$PNIX_ROOT/utils/state.sh"
	. "$PNIX_ROOT/utils/snapshot.sh"
	pnix_detect_env

	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/nometa"
	cat >"$PNIX_ROOT/local/cached_profiles/void/nometa/nometa.conf" <<'EOF'
NAME="nometa"
VERSION="1.0_1"
DESC="missing meta"
DEPS="jq"
TAGS="pkg"
EOF
	mkdir -p "$PNIX_STATE_DIR/void/installed/nometa"
	cp "$PNIX_ROOT/local/cached_profiles/void/nometa/nometa.conf" \
		"$PNIX_STATE_DIR/void/installed/nometa/nometa.conf"
	printf 'PKG_NAME=pnix-deadbeef00-nometa\nTOKEN=deadbeef00\n' \
		>"$PNIX_STATE_DIR/void/installed/nometa/meta"
	pnix_snapshot_seal "$PNIX_STATE_DIR/void/installed/nometa"

	export MOCK_INSTALLED="pnix-deadbeef00-nometa"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-nometa-1.0_1"

	run "$PNIX_ROOT/bin/pnix-install.sh" -f -y nometa
	[ "$status" -eq 0 ]
	[ -L "$PNIX_ROOT/local/profiles/void/nometa" ]
	[ "$(pnix_snapshot_status nometa deadbeef00)" = "valid" ]
}

@test "Force-reinstall extra: Case D (other-user package) refuses -f without creating symlink" {
	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/foreign"
	cat >"$PNIX_ROOT/local/cached_profiles/void/foreign/foreign.conf" <<'EOF'
NAME="foreign"
VERSION="1.0_1"
DESC="other user"
DEPS="jq"
TAGS="pkg"
EOF
	export MOCK_INSTALLED="pnix-deadbeef00-foreign"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-foreign-1.0_1"
	mkdir -p "$PNIX_PKG_META_DIR"
	cat >"$PNIX_PKG_META_DIR/pnix-deadbeef00-foreign.meta" <<'EOF'
SCHEMA=1
PKG_NAME=pnix-deadbeef00-foreign
PROFILE=foreign
TOKEN=deadbeef00
OWNER_UID=99999
OWNER_USER=otheruser
EOF

	run "$PNIX_ROOT/bin/pnix-install.sh" -f -y foreign
	[ "$status" -ne 0 ]
	[ ! -e "$PNIX_ROOT/local/profiles/void/foreign" ]
	[ ! -L "$PNIX_ROOT/local/profiles/void/foreign" ]
}

@test "Force-reinstall extra: Case C (other user, different token) allows -f install with own token" {
	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/casec"
	cat >"$PNIX_ROOT/local/cached_profiles/void/casec/casec.conf" <<'EOF'
NAME="casec"
VERSION="1.0_1"
DESC="other user different token"
DEPS="jq"
TAGS="pkg"
EOF
	export MOCK_INSTALLED="pnix-1111111111-casec"
	export MOCK_MANUAL_PKGS="pnix-1111111111-casec-1.0_1"
	mkdir -p "$PNIX_PKG_META_DIR"
	cat >"$PNIX_PKG_META_DIR/pnix-1111111111-casec.meta" <<'EOF'
SCHEMA=1
PKG_NAME=pnix-1111111111-casec
PROFILE=casec
TOKEN=1111111111
OWNER_UID=99999
OWNER_USER=otheruser
EOF

	run "$PNIX_ROOT/bin/pnix-install.sh" -f -y casec
	[ "$status" -eq 0 ]
	[ -L "$PNIX_ROOT/local/profiles/void/casec" ]
	[ -d "$PNIX_STATE_DIR/void/installed/casec" ]
}

@test "Force-reinstall extra: mid-install backend failure preserves pre-existing symlink and does not commit staging" {
	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/failre"
	cat >"$PNIX_ROOT/local/cached_profiles/void/failre/failre.conf" <<'EOF'
NAME="failre"
VERSION="1.0_1"
DESC="fail mid reinstall"
DEPS="jq"
TAGS="pkg"
EOF
	ln -sfn "../../cached_profiles/void/failre" "$PNIX_ROOT/local/profiles/void/failre"

	MOCK_BACKEND_FAIL=1 run "$PNIX_ROOT/bin/pnix-install.sh" -f -y failre
	[ "$status" -ne 0 ]
	[ -L "$PNIX_ROOT/local/profiles/void/failre" ]
	[ ! -d "$PNIX_STATE_DIR/void/installed/failre" ]
}

@test "Force-reinstall extra: refuses -f when existing snapshot has different BACKEND" {
	. "$PNIX_ROOT/utils/detect.sh"
	. "$PNIX_ROOT/utils/common.sh"
	. "$PNIX_ROOT/utils/state.sh"
	. "$PNIX_ROOT/utils/snapshot.sh"
	pnix_detect_env

	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/bmm"
	cat >"$PNIX_ROOT/local/cached_profiles/void/bmm/bmm.conf" <<'EOF'
NAME="bmm"
VERSION="1.0_1"
DESC="backend mismatch"
DEPS="jq"
TAGS="pkg"
EOF
	mkdir -p "$PNIX_STATE_DIR/void/installed/bmm"
	cp "$PNIX_ROOT/local/cached_profiles/void/bmm/bmm.conf" \
		"$PNIX_STATE_DIR/void/installed/bmm/bmm.conf"
	printf 'PKG_NAME=pnix-deadbeef00-bmm\nTOKEN=deadbeef00\nBACKEND=apt\n' \
		>"$PNIX_STATE_DIR/void/installed/bmm/meta"
	pnix_snapshot_seal "$PNIX_STATE_DIR/void/installed/bmm"

	run "$PNIX_ROOT/bin/pnix-install.sh" -f -y bmm
	[ "$status" -ne 0 ]
}

@test "Force-reinstall extra: normalizes real dir or dangling symlink in local/profiles and survives pnix-gc --prune" {
	mkdir -p "$PNIX_ROOT/local/profiles/void/realdir"
	cat >"$PNIX_ROOT/local/profiles/void/realdir/realdir.conf" <<'EOF'
NAME="realdir"
VERSION="1.0_1"
DESC="real dir in profiles"
DEPS="jq"
TAGS="pkg"
EOF
	ln -sfn "/nonexistent/target/dang" "$PNIX_ROOT/local/profiles/void/dang"
	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/dang"
	cat >"$PNIX_ROOT/local/cached_profiles/void/dang/dang.conf" <<'EOF'
NAME="dang"
VERSION="1.0_1"
DESC="dangling symlink"
DEPS="jq"
TAGS="pkg"
EOF

	run "$PNIX_ROOT/bin/pnix-install.sh" -f -y realdir
	[ "$status" -eq 0 ]
	[ -L "$PNIX_ROOT/local/profiles/void/realdir" ]
	[ -d "$PNIX_ROOT/local/cached_profiles/void/realdir" ]

	run "$PNIX_ROOT/bin/pnix-install.sh" -f -y dang
	[ "$status" -eq 0 ]
	[ -L "$PNIX_ROOT/local/profiles/void/dang" ]
	[ -e "$PNIX_ROOT/local/profiles/void/dang" ]

	export MOCK_INSTALLED="pnix-deadbeef00-realdir pnix-deadbeef00-dang"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-realdir-1.0_1 pnix-deadbeef00-dang-1.0_1"
	run "$PNIX_ROOT/bin/pnix-gc.sh" --prune -y
	[ "$status" -eq 0 ]
	[ -d "$PNIX_STATE_DIR/void/installed/realdir" ]
	[ -d "$PNIX_STATE_DIR/void/installed/dang" ]
	! grep -q 'xbps-remove .*pnix-deadbeef00-' "$BATS_TEST_TMPDIR/backend-args" || return 1
}
