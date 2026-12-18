#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Module 119 tests: interactive TTY flows for pnix-profile-sync and the
# pnix-update -> pnix-profile-sync actionable bridge.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export PNIX_PROFILES_ROOT="$BATS_TEST_TMPDIR/profiles-repo"
	export PNIX_LOCAL_PROFILES_ROOT="$PNIX_PROFILES_ROOT/local"
	mkdir -p \
		"$PNIX_PROFILES_ROOT/cached_profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/unused/void"

	git -C "$PNIX_PROFILES_ROOT" init -q -b main
	git -C "$PNIX_PROFILES_ROOT" config user.name "Tester"
	git -C "$PNIX_PROFILES_ROOT" config user.email "tester@example.com"
	printf 'local/\n' >"$PNIX_PROFILES_ROOT/.gitignore"

	make_upstream_profile office "libreoffice"
	make_upstream_profile dev "git"
	git -C "$PNIX_PROFILES_ROOT" add .
	git -C "$PNIX_PROFILES_ROOT" commit -q -m "initial"

	BASE_COMMIT="$(git -C "$PNIX_PROFILES_ROOT" rev-parse HEAD)"
	fork_local office "$BASE_COMMIT"
	fork_local dev "$BASE_COMMIT"

	STUB="$BATS_TEST_TMPDIR/stub"
	mkdir -p "$STUB"
	export FZF_LOG="$BATS_TEST_TMPDIR/fzf.log"
	export FZF_INPUT="$BATS_TEST_TMPDIR/fzf.input"
	export MENU_ITEMS="$BATS_TEST_TMPDIR/menu-items"
	export GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	export INSTALL_LOG="$BATS_TEST_TMPDIR/install.log"
	export EDIT_LOG="$BATS_TEST_TMPDIR/edit.log"
	export SYNC_LOG="$BATS_TEST_TMPDIR/sync.log"

	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
is_menu=0
for arg in "$@"; do
  [ "$arg" = "--nth=1" ] && is_menu=1
done
if [ "$is_menu" -eq 1 ]; then
  mapfile -t lines
  : >"${MENU_ITEMS:?}"
  for line in "${lines[@]}"; do
    printf '%s\n' "${line%%$'\t'*}" >>"${MENU_ITEMS:?}"
  done
  if [ -n "${MOCK_MENU_PICK:-}" ]; then
    for line in "${lines[@]}"; do
      if [ "${line%%$'\t'*}" = "$MOCK_MENU_PICK" ]; then
        printf '%s\n' "$line"
        exit 0
      fi
    done
    printf '%s\n' "$MOCK_MENU_PICK"
    exit 0
  fi
  head -n 1 "${MENU_ITEMS:?}"
  exit 0
fi
printf '%s\n' "$*" >"${FZF_LOG:?}"
cat >"${FZF_INPUT:?}"
if [ "${MOCK_FZF_CANCEL:-0}" = "1" ]; then
  exit 130
fi
if [ -n "${MOCK_FZF_MATCH:-}" ]; then
  IFS=',' read -ra pats <<< "$MOCK_FZF_MATCH"
  for p in "${pats[@]}"; do
    grep -F "$p" "${FZF_INPUT:?}" | head -n 1 || true
  done
  exit 0
fi
head -n 1 "${FZF_INPUT:?}"
EOF

	cat >"$STUB/gum" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${GUM_LOG:?}"
cmd="${1:-}"
shift || true
case "$cmd" in
  confirm)
    exit "${MOCK_GUM_CONFIRM:-1}"
    ;;
  style)
    sep=0
    for arg in "$@"; do
      if [ "$sep" -eq 1 ]; then
        printf '%s\n' "$arg"
      elif [ "$arg" = "--" ]; then
        sep=1
      fi
    done
    ;;
  *)
    exit 0
    ;;
esac
EOF

	cat >"$STUB/pnix-install" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${INSTALL_LOG:?}"
exit 0
EOF

	cat >"$STUB/pnix-edit" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${EDIT_LOG:?}"
exit 0
EOF

	chmod +x "$STUB/fzf" "$STUB/gum" "$STUB/pnix-install" "$STUB/pnix-edit"
	export PNIX_FZF_BIN="$STUB/fzf"
	export PNIX_GUM_BIN="$STUB/gum"
	export PNIX_INSTALL_BIN="$STUB/pnix-install"
	export PNIX_EDIT_BIN="$STUB/pnix-edit"
	export PNIX_UI=auto
	export PNIX_UI_PICKER=fzf
	export PNIX_ASSUME_TTY=1
	export PNIX_LANG=en
	unset PNIX_NO_PROMPT
	unset MOCK_FZF_CANCEL MOCK_FZF_MATCH MOCK_MENU_PICK MOCK_GUM_CONFIRM
}

teardown() {
	pnix_test_assert_clean_repo
}

make_upstream_profile() {
	local name="$1" deps="$2"
	mkdir -p "$PNIX_PROFILES_ROOT/cached_profiles/void/$name"
	cat >"$PNIX_PROFILES_ROOT/cached_profiles/void/$name/$name.conf" <<EOF
NAME="$name"
VERSION="1.0_1"
DESC="Profile $name"
DEPS="$deps"
TAGS="pnix"
EOF
}

fork_local() {
	local name="$1" commit="$2"
	cp -a "$PNIX_PROFILES_ROOT/cached_profiles/void/$name" "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/$name"
	printf 'commit=%s\npath=cached_profiles/void/%s\n' "$commit" "$name" \
		>"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/$name/.pnix-origin"
}

upstream_change() {
	local name="$1" line="$2"
	printf '# %s\n' "$line" >>"$PNIX_PROFILES_ROOT/cached_profiles/void/$name/$name.conf"
	git -C "$PNIX_PROFILES_ROOT" add "cached_profiles/void/$name"
	git -C "$PNIX_PROFILES_ROOT" commit -q -m "update $name"
}

@test "sync-interactive: bare run on TTY opens local picker and 4-action menu (Cancel leaves files untouched)" {
	upstream_change office "upstream-v2"

	MOCK_FZF_MATCH="office" MOCK_MENU_PICK="Cancel" run "$PNIX_ROOT/bin/pnix-profile-sync.sh"
	[ "$status" -eq 0 ]
	grep -qx "View diff" "$MENU_ITEMS"
	grep -qx "Take upstream (backup local)" "$MENU_ITEMS"
	grep -qx "Edit local" "$MENU_ITEMS"
	grep -qx "Cancel" "$MENU_ITEMS"
	! grep -q 'upstream-v2' "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/office.conf"
}

@test "sync-interactive: Esc in bare picker exits 0 without touching local profiles" {
	MOCK_FZF_CANCEL=1 run "$PNIX_ROOT/bin/pnix-profile-sync.sh"
	[ "$status" -eq 0 ]
	[ ! -e "$MENU_ITEMS" ]
}

@test "sync-interactive: Edit local action invokes PNIX_EDIT_BIN with chosen profile" {
	MOCK_FZF_MATCH="office" MOCK_MENU_PICK="Edit local" run "$PNIX_ROOT/bin/pnix-profile-sync.sh"
	[ "$status" -eq 0 ]
	grep -qx "office" "$EDIT_LOG"
}

@test "sync-interactive: --plain on TTY prints static status lines without picker or menu" {
	upstream_change office "upstream-v2"

	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --plain
	[ "$status" -eq 0 ]
	[[ "$output" == *"office: upstream changes available"* ]]
	[ ! -e "$FZF_LOG" ]
	[ ! -e "$MENU_ITEMS" ]
}

@test "sync-interactive: --take-upstream without names picks actionable profiles; none actionable exits 0" {
	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --take-upstream
	[ "$status" -eq 0 ]
	[[ "$output" == *"No local profiles have upstream updates"* ]]
	[ ! -e "$FZF_LOG" ]

	upstream_change office "upstream-v2"
	MOCK_FZF_MATCH="office" MOCK_GUM_CONFIRM=0 run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --take-upstream
	[ "$status" -eq 0 ]
	grep -q "^profile:office	" "$FZF_INPUT"
	grep -q "upstream-changed" "$FZF_INPUT"
	! grep -q "^profile:dev	" "$FZF_INPUT"
	grep -q 'upstream-v2' "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/office.conf"
}

@test "sync-interactive: --take-upstream without names fails non-interactively with msg.sync_requires_selection" {
	PNIX_NO_PROMPT=1 run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --take-upstream
	[ "$status" -eq 1 ]
	[[ "$output" == *"--all"* ]]
}

@test "sync-interactive: taking upstream for enabled profile prompts reinstall once; --no-install skips" {
	upstream_change office "upstream-v2"
	ln -s "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office" "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/office"

	MOCK_GUM_CONFIRM=0 run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --take-upstream -y office
	[ "$status" -eq 0 ]
	grep -qx -- '-y office' "$INSTALL_LOG"

	upstream_change office "upstream-v3"
	rm -f "$INSTALL_LOG"
	MOCK_GUM_CONFIRM=0 run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --take-upstream -y --no-install office
	[ "$status" -eq 0 ]
	[ ! -e "$INSTALL_LOG" ]
}

@test "sync-interactive: taking upstream for two enabled profiles prompts batched reinstall once" {
	upstream_change office "upstream-v2"
	upstream_change dev "upstream-v2"
	ln -s "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office" "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/office"
	ln -s "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/dev" "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/dev"

	MOCK_GUM_CONFIRM=0 run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --take-upstream -y office dev
	[ "$status" -eq 0 ]
	[ "$(wc -l <"$INSTALL_LOG" | tr -d ' ')" -eq 1 ]
	grep -qx -- '-y office dev' "$INSTALL_LOG"
}

setup_update_remote() {
	local bare="$BATS_TEST_TMPDIR/profiles-remote.git"
	local work="$BATS_TEST_TMPDIR/profiles-remote-work"
	git init -q --bare "$bare"
	git -C "$PNIX_PROFILES_ROOT" remote add origin "$bare"
	git -C "$PNIX_PROFILES_ROOT" push -q -u origin main
	git clone -q "$bare" "$work"
	git -C "$work" config user.name "Upstream"
	git -C "$work" config user.email "up@example.com"
	printf '# remote-update\n' >>"$work/cached_profiles/void/office/office.conf"
	git -C "$work" add .
	git -C "$work" commit -q -m "remote update"
	git -C "$work" push -q origin main
}

@test "update-sync-bridge: skips interactive prompt when pnix-profile-sync --check is clean (rc=0)" {
	setup_update_remote
	cat >"$STUB/sync-clean" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${SYNC_LOG:?}"
exit 0
EOF
	chmod +x "$STUB/sync-clean"

	PNIX_SYNC_BIN="$STUB/sync-clean" MOCK_GUM_CONFIRM=0 \
		run "$PNIX_ROOT/bin/pnix-update.sh" -y --no-cores
	[ "$status" -eq 0 ]
	grep -qx -- '--check' "$SYNC_LOG"
	[ "$(wc -l <"$SYNC_LOG" | tr -d ' ')" -eq 1 ]
	[[ "$output" == *"up to date with upstream"* ]]
}

@test "update-sync-bridge: launches interactive pnix-profile-sync when --check finds actionable changes and user confirms" {
	setup_update_remote
	cat >"$STUB/sync-actionable" <<'EOF'
#!/usr/bin/env bash
printf 'CALL:%s\n' "$*" >>"${SYNC_LOG:?}"
if [ "${1:-}" = "--check" ]; then
  printf 'office\toffice: upstream changes available\n'
  exit 1
fi
exit 0
EOF
	chmod +x "$STUB/sync-actionable"

	PNIX_SYNC_BIN="$STUB/sync-actionable" MOCK_GUM_CONFIRM=0 \
		run "$PNIX_ROOT/bin/pnix-update.sh" -y --no-cores
	[ "$status" -eq 0 ]
	grep -qx 'CALL:--check' "$SYNC_LOG"
	grep -qx 'CALL:' "$SYNC_LOG"
	[[ "$output" == *"office: upstream changes available"* ]]
}

@test "update-sync-bridge: declining sync prompt prints hint without launching interactive sync" {
	setup_update_remote
	cat >"$STUB/sync-actionable" <<'EOF'
#!/usr/bin/env bash
printf 'CALL:%s\n' "$*" >>"${SYNC_LOG:?}"
if [ "${1:-}" = "--check" ]; then
  printf 'office\toffice: upstream changes available\n'
  exit 1
fi
exit 0
EOF
	chmod +x "$STUB/sync-actionable"

	PNIX_SYNC_BIN="$STUB/sync-actionable" MOCK_GUM_CONFIRM=1 \
		run "$PNIX_ROOT/bin/pnix-update.sh" -y --no-cores
	[ "$status" -eq 0 ]
	grep -qx 'CALL:--check' "$SYNC_LOG"
	! grep -qx 'CALL:' "$SYNC_LOG"
	[[ "$output" == *"pnix-profile-sync"* ]]
}
