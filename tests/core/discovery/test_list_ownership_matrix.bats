#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Module 130: 6-case ownership matrix (A-F) in pnix-list, read-only C/D in
# --all-tokens, B/E migration via Reinstall (--force), and A/F/B/E Recover.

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
	export PNIX_DISTRO=void
	export PNIX_BACKEND=xbps
	export PNIX_TOKEN=9f8e7d6c5b
	export PNIX_FAKE_UID=1000
	export PNIX_FAKE_USER=usera
	export PNIX_NO_SELF_UPDATE_CHECK=1
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/snapshot.sh
	source "$PNIX_ROOT/utils/snapshot.sh"

	STUB="$BATS_TEST_TMPDIR/stub-bin"
	mkdir -p "$STUB"
}

teardown() {
	pnix_test_assert_clean_repo
}

make_profile() {
	local name="$1"
	local dir="$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/${name}"
	mkdir -p "$dir"
	cat >"${dir}/${name}.conf" <<EOF
NAME="${name}"
VERSION="1.0_1"
DESC="Profile ${name}"
DEPS="pkg-${name}"
TAGS="test"
EOF
}

write_meta() {
	local pkg="$1" prof="$2" tok="$3" uid="$4" user="$5"
	pnix_pkg_meta_write "$PNIX_PKG_META_DIR/${pkg}.meta" \
		"$pkg" "$prof" "$tok" "$uid" "$user" \
		"2026-01-01T00:00:00Z" "2026-01-02T00:00:00Z" "void"
}

make_stubs() {
	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
cat >"${BATS_TEST_TMPDIR}/fzf-input"
if [ -n "${MOCK_FZF_MATCH:-}" ]; then
  IFS=',' read -r -a pats <<<"$MOCK_FZF_MATCH"
  while IFS= read -r line; do
    for pat in "${pats[@]}"; do
      if [[ "$line" == *"$pat"* ]]; then
        printf '%s\n' "$line"
        break
      fi
    done
  done <"${BATS_TEST_TMPDIR}/fzf-input"
else
  sed -n '1p' "${BATS_TEST_TMPDIR}/fzf-input"
fi
EOF
	cat >"$STUB/gum" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  choose)
    shift
    opts=()
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --header | --height | --limit) shift 2 ;;
        --*) shift ;;
        *) opts+=("$1"); shift ;;
      esac
    done
    printf '%s\n' "${opts[@]}" >"${BATS_TEST_TMPDIR}/menu-items"
    for o in "${opts[@]}"; do
      case "$o" in *"${MOCK_MENU_PICK:-Cancel}"*) printf '%s\n' "$o"; exit 0 ;; esac
    done
    exit 130
    ;;
  confirm)
    [ "${MOCK_GUM_CONFIRM:-1}" = "0" ] && exit 0
    exit 1
    ;;
  style | join)
    printf '%s\n' "${*: -1}"
    exit 0
    ;;
esac
exit 0
EOF
	cat >"$STUB/pnix-remove" <<'EOF'
#!/usr/bin/env bash
printf 'TOK=%s SKIP_GC=%s ARGS=%s\n' "${PNIX_TOKEN:-}" "${PNIX_SKIP_GC:-0}" "$*" >>"${BATS_TEST_TMPDIR}/call-remove"
[ "${MOCK_REMOVE_FAIL:-0}" = "1" ] && exit 1
exit 0
EOF
	cat >"$STUB/pnix-install" <<'EOF'
#!/usr/bin/env bash
printf 'TOK=%s ARGS=%s\n' "${PNIX_TOKEN:-}" "$*" >>"${BATS_TEST_TMPDIR}/call-install"
exit 0
EOF
	cat >"$STUB/pnix-recover" <<'EOF'
#!/usr/bin/env bash
printf 'TOK=%s ARGS=%s\n' "${PNIX_TOKEN:-}" "$*" >>"${BATS_TEST_TMPDIR}/call-recover"
exit 0
EOF
	cat >"$STUB/pnix-gc" <<'EOF'
#!/usr/bin/env bash
printf 'ARGS=%s\n' "$*" >>"${BATS_TEST_TMPDIR}/call-gc"
exit 0
EOF
	chmod +x "$STUB"/*
	export PNIX_FZF_BIN="$STUB/fzf" PNIX_GUM_BIN="$STUB/gum"
	export PNIX_REMOVE_BIN="$STUB/pnix-remove" PNIX_INSTALL_BIN="$STUB/pnix-install"
	export PNIX_RECOVER_BIN="$STUB/pnix-recover" PNIX_GC_BIN="$STUB/pnix-gc"
}

tty_env() {
	unset PNIX_NO_PROMPT
	export PNIX_ASSUME_TTY=1 PNIX_UI=auto PNIX_NO_SELF_UPDATE_CHECK=1
}

setup_all_six_cases() {
	# Profiles for A, F, B (with conf), and D (same token + name, other user).
	make_profile casea
	make_profile casef
	make_profile caseb
	make_profile cased

	# A: same UID (1000), cur_tok (9f8e7d6c5b)
	write_meta "pnix-9f8e7d6c5b-casea" "casea" "9f8e7d6c5b" "1000" "usera"
	# F: no .meta, cur_tok (9f8e7d6c5b)
	# B: same UID (1000), old token (1111111111)
	write_meta "pnix-1111111111-caseb" "caseb" "1111111111" "1000" "usera"
	# E: no .meta, legacy token (2222222222) without .conf
	# C: other UID (1001), other token (3333333333)
	write_meta "pnix-3333333333-casec" "casec" "3333333333" "1001" "userb"
	# D: other UID (1001), SAME token (9f8e7d6c5b) - rare collision
	write_meta "pnix-9f8e7d6c5b-cased" "cased" "9f8e7d6c5b" "1001" "userb"

	export MOCK_INSTALLED="pnix-9f8e7d6c5b-casea pnix-9f8e7d6c5b-casef pnix-1111111111-caseb pnix-2222222222-casee pnix-3333333333-casec pnix-9f8e7d6c5b-cased"
	export MOCK_MANUAL_PKGS="pnix-9f8e7d6c5b-casea-1.0_1 pnix-9f8e7d6c5b-casef-1.0_1 pnix-1111111111-caseb-1.0_1 pnix-2222222222-casee-1.0_1 pnix-3333333333-casec-1.0_1 pnix-9f8e7d6c5b-cased-1.0_1"
}

@test "matrix: default pnix-list and --installed show A, F, B, E and hide C, D (without merging D into .conf)" {
	setup_all_six_cases

	run "$PNIX_ROOT/bin/pnix-list.sh" --plain
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -Eq '^(local|cached) +installed +no-snap +casea +9f8e7d6c5b '
	printf '%s\n' "$output" | grep -Eq '^(local|cached) +installed +no +casef +9f8e7d6c5b '
	printf '%s\n' "$output" | grep -Eq '^(local|cached) +old-token +no-snap +caseb +1111111111 '
	printf '%s\n' "$output" | grep -Eq '^orphan +legacy-token +no +casee +2222222222 '
	# Case D must NOT merge into usera's cased .conf row; Case C must be hidden.
	printf '%s\n' "$output" | grep -Eq '^(local|cached) +- +- +cased +- '
	[[ "$output" != *"casec"* ]]
	[[ "$output" != *"other-user:"* ]]

	run --separate-stderr "$PNIX_ROOT/bin/pnix-list.sh" --installed --plain
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -Eq '^(local|cached) +installed +no-snap +casea +9f8e7d6c5b '
	printf '%s\n' "$output" | grep -Eq '^(local|cached) +installed +no +casef +9f8e7d6c5b '
	printf '%s\n' "$output" | grep -Eq '^(local|cached) +old-token +no-snap +caseb +1111111111 '
	printf '%s\n' "$output" | grep -Eq '^orphan +legacy-token +no +casee +2222222222 '
	[[ "$output" != *"casec"* ]]
	[[ "$output" != *"cased"* ]]
	[[ "$stderr" == *"2 additional pnix package(s) belonging to other user(s)"* ]]
}

@test "matrix: --all-tokens appends C and D as other-user:<user>(<uid>) at the bottom" {
	setup_all_six_cases

	run "$PNIX_ROOT/bin/pnix-list.sh" --all-tokens --plain
	[ "$status" -eq 0 ]
	local l_a l_b l_c l_d
	l_a="$(printf '%s\n' "$output" | grep -n ' casea ' | cut -d: -f1)"
	l_b="$(printf '%s\n' "$output" | grep -n ' caseb ' | cut -d: -f1)"
	l_c="$(printf '%s\n' "$output" | grep -n ' casec ' | cut -d: -f1)"
	l_d="$(printf '%s\n' "$output" | grep -n ' cased ' | cut -d: -f1)"
	[ "$l_a" -lt "$l_b" ]
	[ "$l_b" -lt "$l_c" ]
	[ "$l_b" -lt "$l_d" ]
	printf '%s\n' "$output" | grep -Eq '^orphan +other-user:userb\(1001\) +- +casec +3333333333 '
	printf '%s\n' "$output" | grep -Eq '^orphan +other-user:userb\(1001\) +- +cased +9f8e7d6c5b '
}

@test "matrix: --installed --pkg-names returns ONLY A and F (safe for internal scripts)" {
	setup_all_six_cases

	run "$PNIX_ROOT/bin/pnix-list.sh" --installed --pkg-names
	[ "$status" -eq 0 ]
	[ "$(printf '%s\n' "$output" | wc -l)" -eq 2 ]
	[[ "$output" == *"pnix-9f8e7d6c5b-casea"* ]]
	[[ "$output" == *"pnix-9f8e7d6c5b-casef"* ]]
	[[ "$output" != *"caseb"* ]]
	[[ "$output" != *"casee"* ]]
	[[ "$output" != *"casec"* ]]
	[[ "$output" != *"cased"* ]]
}

@test "matrix: multi-word QUERY matches token + name on installed old/legacy packages" {
	setup_all_six_cases

	run "$PNIX_ROOT/bin/pnix-list.sh" --plain 2222222222 casee
	[ "$status" -eq 0 ]
	[[ "$output" == *"casee"* ]]
	[[ "$output" != *"casea"* ]]

	run "$PNIX_ROOT/bin/pnix-list.sh" --plain 2222222222 nonexistent
	[ "$status" -eq 1 ]
}

@test "matrix: preview shows Snapshot for A/F/B/E and hides Snapshot for C/D" {
	local rows="$BATS_TEST_TMPDIR/rows.tsv"
	printf 'cached\told-token\tno-snap\tcaseb\t1111111111\t1.0_1\t1\tProfile caseb\t-\tpnix-1111111111-caseb\t1000\tusera\n' >"$rows"
	printf 'orphan\tother-user:userb(1001)\t-\tcasec\t3333333333\t?\t-\t-\t-\tpnix-3333333333-casec\t1001\tuserb\n' >>"$rows"

	run env PNIX_LIST_ROWS_FILE="$rows" "$PNIX_ROOT/bin/pnix-list.sh" --preview-row 1
	[ "$status" -eq 0 ]
	[[ "$output" == *"Registered   : no-snap"* ]]
	[[ "$output" == *"Snapshot     : missing"* ]]

	run env PNIX_LIST_ROWS_FILE="$rows" "$PNIX_ROOT/bin/pnix-list.sh" --preview-row 2
	[ "$status" -eq 0 ]
	[[ "$output" != *"Registered"* ]]
	[[ "$output" != *"Snapshot"* ]]
}

@test "matrix: REGISTERED column reports yes, no-meta, no-snap, no, and - in both plain and TTY modes" {
	make_profile regyes
	make_profile regnometa
	make_profile regnosnap
	make_profile regno
	make_profile reguninst
	# Write valid sealed snapshots for regyes and regnometa.
	pnix_snapshot_write "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/regyes/regyes.conf" \
		"pnix-9f8e7d6c5b-regyes" "9f8e7d6c5b" 0
	pnix_snapshot_commit regyes
	pnix_snapshot_write "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/regnometa/regnometa.conf" \
		"pnix-9f8e7d6c5b-regnometa" "9f8e7d6c5b" 0
	pnix_snapshot_commit regnometa
	# Write .meta for regyes and regnosnap only.
	write_meta "pnix-9f8e7d6c5b-regyes" "regyes" "9f8e7d6c5b" "1000" "usera"
	write_meta "pnix-9f8e7d6c5b-regnosnap" "regnosnap" "9f8e7d6c5b" "1000" "usera"
	write_meta "pnix-3333333333-otheru" "otheru" "3333333333" "1001" "userb"

	export MOCK_INSTALLED="pnix-9f8e7d6c5b-regyes pnix-9f8e7d6c5b-regnometa pnix-9f8e7d6c5b-regnosnap pnix-9f8e7d6c5b-regno pnix-3333333333-otheru"
	export MOCK_MANUAL_PKGS="pnix-9f8e7d6c5b-regyes-1.0_1 pnix-9f8e7d6c5b-regnometa-1.0_1 pnix-9f8e7d6c5b-regnosnap-1.0_1 pnix-9f8e7d6c5b-regno-1.0_1 pnix-3333333333-otheru-1.0_1"

	run "$PNIX_ROOT/bin/pnix-list.sh" --plain
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -Eq '^(local|cached) +installed +yes +regyes +9f8e7d6c5b '
	printf '%s\n' "$output" | grep -Eq '^(local|cached) +installed +no-meta +regnometa +9f8e7d6c5b '
	printf '%s\n' "$output" | grep -Eq '^(local|cached) +installed +no-snap +regnosnap +9f8e7d6c5b '
	printf '%s\n' "$output" | grep -Eq '^(local|cached) +installed +no +regno +9f8e7d6c5b '
	printf '%s\n' "$output" | grep -Eq '^(local|cached) +- +- +reguninst +- '

	run "$PNIX_ROOT/bin/pnix-list.sh" --all-tokens --plain
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -Eq '^orphan +other-user:userb\(1001\) +- +otheru +3333333333 '

	# TTY picker also exposes REGISTERED so fzf can filter by no-meta / no-snap.
	make_stubs
	tty_env
	MOCK_FZF_MATCH="regnometa" run "$PNIX_ROOT/bin/pnix-list.sh" --installed --no-install
	[ "$status" -eq 0 ]
	grep -Eq 'installed +yes +regyes ' "$BATS_TEST_TMPDIR/fzf-input"
	grep -Eq 'installed +no-meta +regnometa ' "$BATS_TEST_TMPDIR/fzf-input"
	grep -Eq 'installed +no-snap +regnosnap ' "$BATS_TEST_TMPDIR/fzf-input"
	grep -Eq 'installed +no +regno ' "$BATS_TEST_TMPDIR/fzf-input"
}

@test "matrix: Reinstall (--force) on B/E with .conf removes old package (--no-hooks --no-cleanup) then installs under cur_tok" {
	setup_all_six_cases
	make_stubs
	tty_env

	MOCK_FZF_MATCH="caseb" MOCK_MENU_PICK="Reinstall" \
		run "$PNIX_ROOT/bin/pnix-list.sh" --installed -y
	[ "$status" -eq 0 ]
	grep -qx 'Reinstall (--force)' "$BATS_TEST_TMPDIR/menu-items"
	grep -qx 'TOK=1111111111 SKIP_GC=1 ARGS=--no-hooks --no-cleanup -y caseb' "$BATS_TEST_TMPDIR/call-remove"
	grep -qx 'TOK=9f8e7d6c5b ARGS=--force -y caseb' "$BATS_TEST_TMPDIR/call-install"
}

@test "matrix: Reinstall (--force) skips B/E without .conf with a warning and leaves package untouched" {
	setup_all_six_cases
	make_stubs
	tty_env

	MOCK_FZF_MATCH="casee" \
		run "$PNIX_ROOT/bin/pnix-list.sh" --installed --action reinstall -y
	[ "$status" -eq 0 ]
	[ ! -f "$BATS_TEST_TMPDIR/call-remove" ]
	[ ! -f "$BATS_TEST_TMPDIR/call-install" ]
	[[ "$output" == *"pnix-2222222222-casee"* ]]
}

@test "matrix: Reinstall (--force) aborts install step if old-token remove fails" {
	setup_all_six_cases
	make_stubs
	tty_env

	MOCK_FZF_MATCH="caseb" MOCK_REMOVE_FAIL=1 \
		run "$PNIX_ROOT/bin/pnix-list.sh" --installed --action reinstall -y
	[ "$status" -eq 1 ]
	[ -f "$BATS_TEST_TMPDIR/call-remove" ]
	[ ! -f "$BATS_TEST_TMPDIR/call-install" ]
}

@test "matrix: Recover works for A, F, B, and E (passing PNIX_TOKEN=<old> for B and E)" {
	setup_all_six_cases
	make_stubs
	tty_env

	MOCK_FZF_MATCH="casea,casef,caseb,casee" MOCK_MENU_PICK="Recover" \
		run "$PNIX_ROOT/bin/pnix-list.sh" --installed -y
	[ "$status" -eq 0 ]
	grep -qx 'Recover snapshot (pnix-recover)' "$BATS_TEST_TMPDIR/menu-items"
	grep -q 'TOK=9f8e7d6c5b ARGS=-y casea casef' "$BATS_TEST_TMPDIR/call-recover"
	grep -qx 'TOK=1111111111 ARGS=-y caseb' "$BATS_TEST_TMPDIR/call-recover"
	grep -qx 'TOK=2222222222 ARGS=-y casee' "$BATS_TEST_TMPDIR/call-recover"
}

@test "matrix: C and D in --all-tokens are strictly read-only (no actions executed)" {
	setup_all_six_cases
	make_stubs
	tty_env

	MOCK_FZF_MATCH="casec,cased" \
		run "$PNIX_ROOT/bin/pnix-list.sh" --all-tokens -y
	[ "$status" -eq 0 ]
	[ ! -f "$BATS_TEST_TMPDIR/menu-items" ]
	[ ! -f "$BATS_TEST_TMPDIR/call-remove" ]
	[ ! -f "$BATS_TEST_TMPDIR/call-install" ]
	[ ! -f "$BATS_TEST_TMPDIR/call-recover" ]
	[ ! -f "$BATS_TEST_TMPDIR/call-gc" ]
	[[ "$output" == *"read-only reference"* ]]

	# Mixed B + C runs only on B and warns about C.
	MOCK_FZF_MATCH="caseb,casec" \
		run "$PNIX_ROOT/bin/pnix-list.sh" --all-tokens --action gc-token -y
	[ "$status" -eq 0 ]
	grep -qx 'ARGS=--token 1111111111 -y' "$BATS_TEST_TMPDIR/call-gc"
	! grep -q '3333333333' "$BATS_TEST_TMPDIR/call-gc"
	[[ "$output" == *"read-only reference"* ]]
}
