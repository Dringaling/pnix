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
is_menu=0
for arg in "$@"; do
  [ "$arg" = "--nth=1" ] && is_menu=1
done
if [ "$is_menu" -eq 1 ]; then
  mapfile -t opts
  : >"${BATS_TEST_TMPDIR}/menu-items"
  for o in "${opts[@]}"; do
    printf '%s\n' "${o%%$'\t'*}" >>"${BATS_TEST_TMPDIR}/menu-items"
  done
  for o in "${opts[@]}"; do
    label="${o%%$'\t'*}"
    case "$label" in *"${MOCK_MENU_PICK:-Cancel}"*) printf '%s\n' "$o"; exit 0 ;; esac
  done
  exit 130
fi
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

	run "$PNIX_ROOT/bin/pnix-list.sh" --plain -s all
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -Eq '^casea[[:space:]]+(local|cached)[[:space:]]+installed[[:space:]]+9f8e7d6c5b[[:space:]]+missing'
	printf '%s\n' "$output" | grep -Eq '^casef[[:space:]]+(local|cached)[[:space:]]+no-meta[[:space:]]+9f8e7d6c5b[[:space:]]+missing'
	printf '%s\n' "$output" | grep -Eq '^caseb[[:space:]]+(local|cached)[[:space:]]+old-token[[:space:]]+1111111111[[:space:]]+missing'
	printf '%s\n' "$output" | grep -Eq '^casee[[:space:]]+orphan[[:space:]]+legacy-token[[:space:]]+2222222222[[:space:]]+missing'
	# Case D must NOT merge into usera's cased .conf row; Case C must be hidden.
	printf '%s\n' "$output" | grep -Eq '^cased[[:space:]]+(local|cached)[[:space:]]+-[[:space:]]+-[[:space:]]+-'
	[[ "$output" != *"casec"* ]]
	[[ "$output" != *"other-user:"* ]]

	run --separate-stderr "$PNIX_ROOT/bin/pnix-list.sh" --installed --plain
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -Eq '^casea[[:space:]]+(local|cached)[[:space:]]+installed[[:space:]]+9f8e7d6c5b'
	printf '%s\n' "$output" | grep -Eq '^casef[[:space:]]+(local|cached)[[:space:]]+no-meta[[:space:]]+9f8e7d6c5b'
	printf '%s\n' "$output" | grep -Eq '^caseb[[:space:]]+(local|cached)[[:space:]]+old-token[[:space:]]+1111111111'
	printf '%s\n' "$output" | grep -Eq '^casee[[:space:]]+orphan[[:space:]]+legacy-token[[:space:]]+2222222222'
	[[ "$output" != *"casec"* ]]
	[[ "$output" != *"cased"* ]]
	[[ "$stderr" == *"2 additional pnix package(s) belonging to other user(s)"* ]]
}

@test "matrix: --all-tokens includes C and D as other-user:<user>(<uid>) with source=- and snapshot=-" {
	setup_all_six_cases

	run "$PNIX_ROOT/bin/pnix-list.sh" --all-tokens --plain
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -Eq '^casea[[:space:]]+(local|cached)[[:space:]]+installed[[:space:]]+9f8e7d6c5b'
	printf '%s\n' "$output" | grep -Eq '^caseb[[:space:]]+(local|cached)[[:space:]]+old-token[[:space:]]+1111111111'
	printf '%s\n' "$output" | grep -Eq '^casec[[:space:]]+-[[:space:]]+other-user:userb\(1001\)[[:space:]]+3333333333[[:space:]]+-'
	printf '%s\n' "$output" | grep -Eq '^cased[[:space:]]+-[[:space:]]+other-user:userb\(1001\)[[:space:]]+9f8e7d6c5b[[:space:]]+-'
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

	run "$PNIX_ROOT/bin/pnix-list.sh" --installed --plain 2222222222 casee
	[ "$status" -eq 0 ]
	[[ "$output" == *"casee"* ]]
	[[ "$output" != *"casea"* ]]

	run "$PNIX_ROOT/bin/pnix-list.sh" --installed --plain 2222222222 nonexistent
	[ "$status" -eq 1 ]
}

@test "matrix: preview shows Snapshot for A/F/B/E and hardcodes snapshot=- for C/D" {
	local inst="$BATS_TEST_TMPDIR/inst.tsv"
	printf 'name\tstate\ttoken\towner_uid\ncaseb\told-token\t1111111111\t1000\ncasec\tother-user:userb(1001)\t3333333333\t1001\n' >"$inst"

	run "$PNIX_ROOT/libexec/pnix-core" preview --distro void --id "profile:caseb:1111111111" --installed-file "$inst"
	[ "$status" -eq 0 ]
	[[ "$output" == *"old-token"* ]]
	[[ "$output" == *"missing"* ]]

	run "$PNIX_ROOT/libexec/pnix-core" preview --distro void --id "other:casec:3333333333:1001" --installed-file "$inst"
	[ "$status" -eq 0 ]
	[[ "$output" == *"other-user:userb(1001)"* ]]
	[[ "$output" == *"SNAPSHOT: -"* ]]
	[[ "$output" == *"read-only"* ]]
}

@test "matrix: SNAPSHOT column reports valid, missing, and - in both plain and TTY modes" {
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
	printf '%s\n' "$output" | grep -Eq '^regyes[[:space:]]+(local|cached)[[:space:]]+installed[[:space:]]+9f8e7d6c5b[[:space:]]+valid'
	printf '%s\n' "$output" | grep -Eq '^regnometa[[:space:]]+(local|cached)[[:space:]]+no-meta[[:space:]]+9f8e7d6c5b[[:space:]]+valid'
	printf '%s\n' "$output" | grep -Eq '^regnosnap[[:space:]]+(local|cached)[[:space:]]+installed[[:space:]]+9f8e7d6c5b[[:space:]]+missing'
	printf '%s\n' "$output" | grep -Eq '^regno[[:space:]]+(local|cached)[[:space:]]+no-meta[[:space:]]+9f8e7d6c5b[[:space:]]+missing'
	printf '%s\n' "$output" | grep -Eq '^reguninst[[:space:]]+(local|cached)[[:space:]]+-[[:space:]]+-[[:space:]]+-'

	run "$PNIX_ROOT/bin/pnix-list.sh" --all-tokens --plain
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -Eq '^otheru[[:space:]]+-[[:space:]]+other-user:userb\(1001\)[[:space:]]+3333333333[[:space:]]+-'

	# TTY picker also exposes SNAPSHOT values in fzf input.
	make_stubs
	tty_env
	MOCK_FZF_MATCH="regnometa" run "$PNIX_ROOT/bin/pnix-list.sh" --installed --no-install
	[ "$status" -eq 0 ]
	grep -Eq 'regyes.*installed.*valid' "$BATS_TEST_TMPDIR/fzf-input"
	grep -Eq 'regnosnap.*installed.*missing' "$BATS_TEST_TMPDIR/fzf-input"
	grep -Eq 'regno[[:space:]].*no-meta.*missing' "$BATS_TEST_TMPDIR/fzf-input"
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
	grep -qx 'Recover snapshot / .meta (pnix-recover)' "$BATS_TEST_TMPDIR/menu-items"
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

@test "matrix: exact metadata search matches no-meta/NO-META for Case F and E without matching Case A" {
	setup_all_six_cases

	run "$PNIX_ROOT/bin/pnix-list.sh" --plain -s all no-meta
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -Eq '^casef[[:space:]]+(local|cached)[[:space:]]+no-meta'
	printf '%s\n' "$output" | grep -Eq '^casee[[:space:]]+orphan[[:space:]]+legacy-token'
	[[ "$output" != *"casea"* ]]
	[[ "$output" != *"caseb"* ]]

	run "$PNIX_ROOT/bin/pnix-list.sh" --plain -s all NO-META
	[ "$status" -eq 0 ]
	printf '%s\n' "$output" | grep -Eq '^casef[[:space:]]+(local|cached)[[:space:]]+no-meta'
	printf '%s\n' "$output" | grep -Eq '^casee[[:space:]]+orphan[[:space:]]+legacy-token'
	[[ "$output" != *"casea"* ]]
	[[ "$output" != *"caseb"* ]]
}
