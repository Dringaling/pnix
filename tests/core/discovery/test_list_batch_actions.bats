#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix-list: source priority ordering, 4-action menu, batch remove & archive local.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export PNIX_LANG=en
	export PNIX_UI=auto
	export PNIX_ASSUME_TTY=1
	export PNIX_NO_SELF_UPDATE_CHECK=1
	unset PNIX_NO_PROMPT

	STUB="$BATS_TEST_TMPDIR/stub-bin"
	mkdir -p "$STUB"
	export FZF_LOG="$BATS_TEST_TMPDIR/fzf.log"
	export FZF_INPUT="$BATS_TEST_TMPDIR/fzf.input"
	export MENU_ITEMS="$BATS_TEST_TMPDIR/menu-items"
	export GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	export INSTALL_LOG="$BATS_TEST_TMPDIR/install.log"
	export REMOVE_LOG="$BATS_TEST_TMPDIR/remove.log"
	export GC_LOG="$BATS_TEST_TMPDIR/gc.log"

	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${FZF_LOG:?}"
is_menu=0
for arg in "$@"; do
  [ "$arg" = "--nth=1" ] && is_menu=1
done
mapfile -t lines
if [ "$is_menu" -eq 1 ]; then
  : >"${MENU_ITEMS:?}"
  for line in "${lines[@]}"; do
    printf '%s\n' "${line%%$'\t'*}" >>"${MENU_ITEMS:?}"
  done
  pick="${MOCK_MENU_PICK:-}"
  if [[ "$*" == *"Garbage collection (pnix-gc)"* ]]; then
    pick="${MOCK_GC_MENU_PICK:-${lines[0]%%$'\t'*}}"
  fi
  if [ -n "$pick" ]; then
    for line in "${lines[@]}"; do
      if [ "${line%%$'\t'*}" = "$pick" ]; then
        printf '%s\n' "$line"
        exit 0
      fi
    done
    printf '%s\n' "$pick"
    exit 0
  fi
  exit 130
fi
printf '%s\n' "${lines[@]}" >"${FZF_INPUT:?}"
if [ -n "${MOCK_FZF_MATCH:-}" ]; then
  IFS=',' read -r -a patterns <<<"$MOCK_FZF_MATCH"
  for line in "${lines[@]}"; do
    for pat in "${patterns[@]}"; do
      if [[ "$line" == *"$pat"* ]]; then
        printf '%s\n' "$line"
        break
      fi
    done
  done
  exit 0
fi
[ "${#lines[@]}" -gt 0 ] || exit 1
printf '%s\n' "${lines[0]}"
EOF
	chmod +x "$STUB/fzf"

	cat >"$STUB/gum" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${GUM_LOG:?}"
case "${1:-}" in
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
	chmod +x "$STUB/gum"

	cat >"$STUB/pnix-install" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${INSTALL_LOG:?}"
exit 0
EOF
	cat >"$STUB/pnix-remove" <<'EOF'
#!/usr/bin/env bash
printf 'SKIP_GC=%s ARGS=%s\n' "${PNIX_SKIP_GC:-0}" "$*" >>"${REMOVE_LOG:?}"
if [ -n "${MOCK_REMOVE_FAIL:-}" ] && [[ " $* " == *" ${MOCK_REMOVE_FAIL} "* ]]; then
  exit 1
fi
exit 0
EOF
	cat >"$STUB/pnix-gc" <<'EOF'
#!/usr/bin/env bash
printf 'GC_RUN%s\n' "${*:+ $*}" >>"${GC_LOG:?}"
exit 0
EOF
	chmod +x "$STUB/pnix-install" "$STUB/pnix-remove" "$STUB/pnix-gc"

	export PNIX_FZF_BIN="$STUB/fzf"
	export PNIX_GUM_BIN="$STUB/gum"
	export PNIX_INSTALL_BIN="$STUB/pnix-install"
	export PNIX_REMOVE_BIN="$STUB/pnix-remove"
	export PNIX_GC_BIN="$STUB/pnix-gc"

	export PNIX_PROFILES_ROOT="$BATS_TEST_TMPDIR/profiles"
	export PNIX_LOCAL_PROFILES_ROOT="$PNIX_PROFILES_ROOT/local"
	mkdir -p \
		"$PNIX_PROFILES_ROOT/cached_profiles/void/alpha-up" \
		"$PNIX_PROFILES_ROOT/cached_profiles/void/zeta-up" \
		"$PNIX_PROFILES_ROOT/cached_profiles/void/en-up" \
		"$PNIX_PROFILES_ROOT/templates/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/zeta-local" \
		"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/alpha-local" \
		"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/en-local" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/unused/void/old-unused"

	for p in alpha-up zeta-up en-up; do
		cat >"$PNIX_PROFILES_ROOT/cached_profiles/void/$p/$p.conf" <<EOF
NAME="$p"
VERSION="1.0_1"
DESC="Upstream $p"
DEPS="pkg-$p"
TAGS="pkg"
EOF
	done
	for p in alpha-local zeta-local en-local; do
		cat >"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/$p/$p.conf" <<EOF
NAME="$p"
VERSION="1.0_1"
DESC="Local $p"
DEPS="pkg-$p"
TAGS="pkg"
EOF
	done
	ln -s "$PNIX_PROFILES_ROOT/cached_profiles/void/en-up" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void/en-up"
	ln -s "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/en-local" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void/en-local"

	cat >"$PNIX_PROFILES_ROOT/templates/void/aaa-tmpl.conf.template" <<'EOF'
NAME="__NAME__"
VERSION="1.0_1"
DESC="Starter template"
DEPS=""
TAGS="pkg"
EOF
	cat >"$PNIX_LOCAL_PROFILES_ROOT/unused/void/old-unused/old-unused.conf" <<'EOF'
NAME="old-unused"
VERSION="0.1_1"
DESC="Archived"
DEPS="oldpkg"
TAGS="pkg"
EOF
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "list-batch: plain table with -s all lists local, cached, enabled, template, and unused profiles" {
	run "$PNIX_ROOT/bin/pnix-list.sh" --plain -s all
	[ "$status" -eq 0 ]
	for name in alpha-local zeta-local alpha-up zeta-up en-local en-up aaa-tmpl old-unused; do
		[[ "$output" == *"$name"* ]]
	done
	# Enabled profiles keep their real source (local/cached) and show state=enabled.
	printf '%s\n' "$output" | grep -Eq '^en-local[[:space:]]+local[[:space:]]+enabled'
	printf '%s\n' "$output" | grep -Eq '^en-up[[:space:]]+cached[[:space:]]+enabled'
}

@test "list-batch: fzf input presents profile payloads and sources cleanly" {
	MOCK_FZF_MATCH="alpha-local" run "$PNIX_ROOT/bin/pnix-list.sh" --no-install -s all
	[ "$status" -eq 0 ]
	grep -q '^profile:alpha-local	' "$FZF_INPUT"
	grep -q '^profile:alpha-up	' "$FZF_INPUT"
	grep -q '^profile:en-local	' "$FZF_INPUT"
	grep -q '^profile:old-unused	' "$FZF_INPUT"
}

@test "list-batch: action menu hides Remove & archive local to unused when only upstream selected" {
	MOCK_FZF_MATCH="alpha-up,en-up" MOCK_MENU_PICK="Cancel" run "$PNIX_ROOT/bin/pnix-list.sh"
	[ "$status" -eq 0 ]
	grep -qx "Install" "$MENU_ITEMS"
	grep -qx "Remove" "$MENU_ITEMS"
	grep -qx "Cancel" "$MENU_ITEMS"
	! grep -q "archive local to unused" "$MENU_ITEMS"
}

@test "list-batch: action menu shows 4 items including Remove & archive local to unused when local selected" {
	MOCK_FZF_MATCH="alpha-up,en-local" MOCK_MENU_PICK="Cancel" run "$PNIX_ROOT/bin/pnix-list.sh"
	[ "$status" -eq 0 ]
	grep -qx "Install" "$MENU_ITEMS"
	grep -qx "Remove" "$MENU_ITEMS"
	grep -qx "Remove & archive local to unused" "$MENU_ITEMS"
	grep -qx "Cancel" "$MENU_ITEMS"
}

@test "list-batch: choosing Cancel in action menu exits 0 with no side effects" {
	MOCK_FZF_MATCH="en-local,en-up" MOCK_MENU_PICK="Cancel" run "$PNIX_ROOT/bin/pnix-list.sh"
	[ "$status" -eq 0 ]
	[ ! -s "$INSTALL_LOG" ]
	[ ! -s "$REMOVE_LOG" ]
	[ ! -s "$GC_LOG" ]
}

@test "list-batch: choosing Install from action menu installs selected profiles" {
	MOCK_FZF_MATCH="alpha-local,alpha-up" MOCK_MENU_PICK="Install" MOCK_GUM_CONFIRM=0 \
		run "$PNIX_ROOT/bin/pnix-list.sh"
	[ "$status" -eq 0 ]
	grep -qx -- 'alpha-local alpha-up' "$INSTALL_LOG"
	[[ "$output" == *"2 profile(s) succeeded, 0 failed."* ]]
}

@test "list-batch: Remove skips unenabled cached profile, removes enabled with PNIX_SKIP_GC=1, opens GC menu defaulting to dry-run" {
	MOCK_FZF_MATCH="en-local,en-up,alpha-up" MOCK_MENU_PICK="Remove" MOCK_GUM_CONFIRM=0 \
		run "$PNIX_ROOT/bin/pnix-list.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Skipping 'alpha-up'"* ]]
	grep -qx "SKIP_GC=1 ARGS=-y en-local" "$REMOVE_LOG"
	grep -qx "SKIP_GC=1 ARGS=-y en-up" "$REMOVE_LOG"
	[ "$(wc -l <"$REMOVE_LOG" | tr -d ' ')" -eq 2 ]
	grep -qx "Run dry-run only (preview, no removal)" <(head -n1 "$MENU_ITEMS")
	grep -qx "GC_RUN --dry-run" "$GC_LOG"
	[ "$(wc -l <"$GC_LOG" | tr -d ' ')" -eq 1 ]
	! grep -q "Run pnix-gc now?" "$GUM_LOG"
}

@test "list-batch: Remove GC menu dry-run then real confirms with --default=false" {
	MOCK_FZF_MATCH="en-local" MOCK_MENU_PICK="Remove" \
		MOCK_GC_MENU_PICK="Run dry-run first, then confirm real cleanup" \
		MOCK_GUM_CONFIRM=0 \
		run "$PNIX_ROOT/bin/pnix-list.sh"
	[ "$status" -eq 0 ]
	grep -q "confirm --default=false Run the real 'pnix-gc' cleanup now?" "$GUM_LOG"
	grep -qx "GC_RUN --dry-run" "$GC_LOG"
	grep -qx "GC_RUN" "$GC_LOG"
	[ "$(wc -l <"$GC_LOG" | tr -d ' ')" -eq 2 ]
}

@test "list-batch: Remove & Unused prints local list and upstream notice; declining aborts safely" {
	MOCK_FZF_MATCH="en-local,en-up,alpha-local" \
		MOCK_MENU_PICK="Remove & archive local to unused" \
		MOCK_GUM_CONFIRM=1 \
		run "$PNIX_ROOT/bin/pnix-list.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Only local profiles will be moved to local/unused/"* ]]
	[[ "$output" == *"  - alpha-local"* ]]
	[[ "$output" == *"  - en-local"* ]]
	[[ "$output" == *"Upstream profiles kept intact"* ]]
	[[ "$output" == *"en-up"* ]]
	[ ! -s "$REMOVE_LOG" ]
	[ ! -s "$GC_LOG" ]
	[ -d "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/alpha-local" ]
}

@test "list-batch: Remove & Unused removes local with -u, upstream without -u, archives unenabled local, runs GC once" {
	MOCK_FZF_MATCH="en-local,en-up,alpha-local" \
		MOCK_MENU_PICK="Remove & archive local to unused" \
		run "$PNIX_ROOT/bin/pnix-list.sh" -y
	[ "$status" -eq 0 ]
	grep -qx "SKIP_GC=1 ARGS=-y -u en-local" "$REMOVE_LOG"
	grep -qx "SKIP_GC=1 ARGS=-y en-up" "$REMOVE_LOG"
	[ ! -d "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/alpha-local" ]
	[ -d "$PNIX_LOCAL_PROFILES_ROOT/unused/void/alpha-local" ]
	[ -d "$PNIX_PROFILES_ROOT/cached_profiles/void/en-up" ]
	[ "$(wc -l <"$GC_LOG" | tr -d ' ')" -eq 1 ]
}

@test "list-batch: archiving unenabled local profile into existing unused name adds unique suffix" {
	mkdir -p "$PNIX_LOCAL_PROFILES_ROOT/unused/void/alpha-local"
	MOCK_FZF_MATCH="alpha-local" run "$PNIX_ROOT/bin/pnix-list.sh" --action remove-unused -y
	[ "$status" -eq 0 ]
	[ ! -d "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/alpha-local" ]
	[ -d "$PNIX_LOCAL_PROFILES_ROOT/unused/void/alpha-local" ]
	matches="$(find "$PNIX_LOCAL_PROFILES_ROOT/unused/void" -maxdepth 1 -name 'alpha-local.*' | wc -l | tr -d ' ')"
	[ "$matches" -eq 1 ]
}

@test "list-batch: partial remove failure continues remaining profile, runs GC once, exits 1" {
	MOCK_REMOVE_FAIL="en-local" MOCK_FZF_MATCH="en-local,en-up" \
		run "$PNIX_ROOT/bin/pnix-list.sh" --action remove -y
	[ "$status" -eq 1 ]
	grep -qx "SKIP_GC=1 ARGS=-y en-local" "$REMOVE_LOG"
	grep -qx "SKIP_GC=1 ARGS=-y en-up" "$REMOVE_LOG"
	[[ "$output" == *"1 profile(s) removed, 1 failed."* ]]
	[ "$(wc -l <"$GC_LOG" | tr -d ' ')" -eq 1 ]
}

@test "list-batch: --action invalid fails before opening fzf" {
	run "$PNIX_ROOT/bin/pnix-list.sh" --action bogus
	[ "$status" -eq 1 ]
	[[ "$output" == *"Invalid action: bogus"* ]]
	[ ! -s "$FZF_LOG" ]
}

@test "list-batch: --action remove-unused with upstream-only warns no local and removes without -u" {
	MOCK_FZF_MATCH="en-up" run "$PNIX_ROOT/bin/pnix-list.sh" --action remove-unused -y
	[ "$status" -eq 0 ]
	[[ "$output" == *"No local profiles in selection to archive"* ]]
	grep -qx "SKIP_GC=1 ARGS=-y en-up" "$REMOVE_LOG"
	[ -d "$PNIX_PROFILES_ROOT/cached_profiles/void/en-up" ]
}
