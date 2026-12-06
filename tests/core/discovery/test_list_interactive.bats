#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix-list interactive fzf picker, preview, and pnix-install handoff.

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
	export INSTALL_LOG="$BATS_TEST_TMPDIR/install.log"
	export GUM_LOG="$BATS_TEST_TMPDIR/gum.log"

	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${FZF_LOG:?}"
mapfile -t lines
printf '%s\n' "${lines[@]}" >"${FZF_INPUT:?}"
if [ "${MOCK_FZF_CANCEL:-0}" = "1" ]; then
  exit 130
fi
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
if [ -n "${MOCK_INSTALL_FAIL:-}" ] && [[ " $* " == *" ${MOCK_INSTALL_FAIL} "* ]]; then
  exit 1
fi
exit 0
EOF
	chmod +x "$STUB/pnix-install"

	export PNIX_FZF_BIN="$STUB/fzf"
	export PNIX_GUM_BIN="$STUB/gum"
	export PNIX_INSTALL_BIN="$STUB/pnix-install"

	export PNIX_PROFILES_ROOT="$BATS_TEST_TMPDIR/profiles"
	export PNIX_LOCAL_PROFILES_ROOT="$PNIX_PROFILES_ROOT/local"
	mkdir -p \
		"$PNIX_PROFILES_ROOT/cached_profiles/void/brave" \
		"$PNIX_PROFILES_ROOT/cached_profiles/void/office" \
		"$PNIX_PROFILES_ROOT/templates/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/my-tools" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/unused/void/old-app"

	cat >"$PNIX_PROFILES_ROOT/cached_profiles/void/brave/brave.conf" <<'EOF'
NAME="brave"
VERSION="1.0_1"
DESC="Brave web browser"
DEPS="brave-browser"
TAGS="browser"
EOF
	cat >"$PNIX_PROFILES_ROOT/cached_profiles/void/office/office.conf" <<'EOF'
NAME="office"
VERSION="2.0_1"
DESC="Office productivity suite"
DEPS="libreoffice"
TAGS="office,doc"
EOF
	cat >"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/my-tools/my-tools.conf" <<'EOF'
NAME="my-tools"
VERSION="1.0_1"
DESC="Personal CLI tools"
DEPS="ripgrep fd"
TAGS="cli"
EOF
	ln -s "$PNIX_PROFILES_ROOT/cached_profiles/void/brave" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void/brave"

	cat >"$PNIX_PROFILES_ROOT/templates/void/basic.conf.template" <<'EOF'
NAME="__NAME__"
VERSION="1.0_1"
DESC="Basic starter template"
DEPS=""
EOF
	cat >"$PNIX_LOCAL_PROFILES_ROOT/unused/void/old-app/old-app.conf" <<'EOF'
NAME="old-app"
VERSION="0.9_1"
DESC="Archived old app"
DEPS="oldpkg"
EOF
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "list-interactive: picks enabled and cached profiles with fzf preview and installs with -y" {
	MOCK_FZF_MATCH="brave,office" run "$PNIX_ROOT/bin/pnix-list.sh" --action install -y
	[ "$status" -eq 0 ]
	grep -q -- '--multi' "$FZF_LOG"
	grep -q -- '--preview' "$FZF_LOG"
	grep -q -- '--preview-row {1}' "$FZF_LOG"
	grep -qx -- '-y brave' "$INSTALL_LOG"
	grep -qx -- '-y office' "$INSTALL_LOG"
	[[ "$output" == *"2 profile(s) succeeded, 0 failed."* ]]
}

@test "list-interactive: --plain prints static table on TTY without opening fzf" {
	run "$PNIX_ROOT/bin/pnix-list.sh" --plain
	[ "$status" -eq 0 ]
	[ ! -s "$FZF_LOG" ]
	[[ "$output" == *"NAME"* ]]
	[[ "$output" == *"SOURCE"* ]]
	[[ "$output" == *"brave"* ]]
}

@test "list-interactive: --names prints names only on TTY without opening fzf" {
	run "$PNIX_ROOT/bin/pnix-list.sh" --names
	[ "$status" -eq 0 ]
	[ ! -s "$FZF_LOG" ]
	printf '%s\n' "$output" | grep -qx 'brave'
	printf '%s\n' "$output" | grep -qx 'office'
}

@test "list-interactive: non-TTY run falls back to static table without opening fzf" {
	unset PNIX_ASSUME_TTY
	export PNIX_NO_PROMPT=1
	run "$PNIX_ROOT/bin/pnix-list.sh"
	[ "$status" -eq 0 ]
	[ ! -s "$FZF_LOG" ]
	[[ "$output" == *"NAME"* ]]
	[[ "$output" == *"brave"* ]]
}

@test "list-interactive: --no-install prints selected profile names without calling pnix-install" {
	MOCK_FZF_MATCH="brave,office" run "$PNIX_ROOT/bin/pnix-list.sh" --no-install
	[ "$status" -eq 0 ]
	[ ! -s "$INSTALL_LOG" ]
	printf '%s\n' "$output" | grep -qx 'brave'
	printf '%s\n' "$output" | grep -qx 'office'
}

@test "list-interactive: --assume-no skips install even when -y is also passed" {
	MOCK_FZF_MATCH="brave" run "$PNIX_ROOT/bin/pnix-list.sh" -y --assume-no
	[ "$status" -eq 0 ]
	[ ! -s "$INSTALL_LOG" ]
}

@test "list-interactive: cancelling fzf with Esc exits 0 with no [ERROR] and no install" {
	MOCK_FZF_CANCEL=1 run "$PNIX_ROOT/bin/pnix-list.sh" -y
	[ "$status" -eq 0 ]
	[ ! -s "$INSTALL_LOG" ]
	[[ "$output" != *"[ERROR]"* ]]
}

@test "list-interactive: unused selection prints hint, templates are excluded from picker, and cached installs" {
	MOCK_FZF_MATCH="old-app,office" run "$PNIX_ROOT/bin/pnix-list.sh" -s all -a --action install -y
	[ "$status" -eq 0 ]
	! grep -q 'basic' "$FZF_INPUT"
	[[ "$output" == *"unused/"* ]]
	grep -qx -- '-y office' "$INSTALL_LOG"
	! grep -q 'old-app' "$INSTALL_LOG"
}

@test "list-interactive: --source template stays static on TTY without opening fzf" {
	run "$PNIX_ROOT/bin/pnix-list.sh" --source template
	[ "$status" -eq 0 ]
	[ ! -s "$FZF_LOG" ]
	[ ! -s "$INSTALL_LOG" ]
	[[ "$output" == *"basic"* ]]
}

@test "list-interactive: --preview-row renders profile preview without brand header or errors" {
	local rows_file="$BATS_TEST_TMPDIR/rows.tsv"
	printf 'cached\t-\t-\toffice\t-\t2.0_1\t1\tOffice productivity suite\t%s\t-\t-\t-\n' \
		"$PNIX_PROFILES_ROOT/cached_profiles/void/office/office.conf" >"$rows_file"
	export PNIX_LIST_ROWS_FILE="$rows_file"
	export PNIX_HEADER=always

	run "$PNIX_ROOT/bin/pnix-list.sh" --preview-row "1"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Source       : cached"* ]]
	[[ "$output" == *"Profile      : office"* ]]
	[[ "$output" == *"Office productivity suite"* ]]
	[[ "$output" == *"libreoffice"* ]]
	[[ "$output" != *"Poor Man's Nix"* ]]
	[[ "$output" != *"[ERROR]"* ]]
}

@test "list-interactive: partial install failure continues to next profile and exits 1" {
	MOCK_INSTALL_FAIL="brave" MOCK_FZF_MATCH="brave,office" run "$PNIX_ROOT/bin/pnix-list.sh" --action install -y
	[ "$status" -eq 1 ]
	grep -qx -- '-y brave' "$INSTALL_LOG"
	grep -qx -- '-y office' "$INSTALL_LOG"
	[[ "$output" == *"1 profile(s) succeeded, 1 failed."* ]]
}

@test "list-interactive: query filters fzf input and exits 1 before fzf when nothing matches" {
	MOCK_FZF_MATCH="brave" run "$PNIX_ROOT/bin/pnix-list.sh" brave --no-install
	[ "$status" -eq 0 ]
	grep -q 'brave' "$FZF_INPUT"
	! grep -q 'office' "$FZF_INPUT"

	rm -f "$FZF_LOG"
	run "$PNIX_ROOT/bin/pnix-list.sh" no-such-profile-xyz
	[ "$status" -eq 1 ]
	[ ! -s "$FZF_LOG" ]
}

@test "list-interactive: --installed --plain and --details stay non-picker on TTY" {
	cat >"$PNIX_ROOT/drivers/xbps/xbpsix-list.sh" <<'EOF'
#!/usr/bin/env bash
printf 'INSTALLED_DRIVER_OK\n'
EOF
	chmod +x "$PNIX_ROOT/drivers/xbps/xbpsix-list.sh"

	export PNIX_TOKEN=deadbeef00
	run "$PNIX_ROOT/bin/pnix-list.sh" --installed --plain
	[ "$status" -eq 0 ]
	[[ "$output" == *"SOURCE"*"STATUS"*"NAME"* ]]
	[ ! -s "$FZF_LOG" ]

	run "$PNIX_ROOT/bin/pnix-list.sh" --details office
	[ "$status" -eq 0 ]
	[[ "$output" == *"Profile: office"* ]]
	[ ! -s "$FZF_LOG" ]
}

@test "list-interactive: real PTY with PNIX_UI=auto opens picker inside command substitution" {
	command -v python3 >/dev/null 2>&1 || skip "python3 required for PTY test"
	unset PNIX_ASSUME_TTY
	MOCK_FZF_MATCH="brave" run python3 -c '
import os, pty, select, subprocess, sys
master, slave = pty.openpty()
proc = subprocess.Popen(
    [sys.argv[1], "--no-install"],
    stdin=slave, stdout=slave, stderr=slave, close_fds=True
)
os.close(slave)
out = bytearray()
while True:
    r, _, _ = select.select([master], [], [], 0.2)
    if r:
        try:
            chunk = os.read(master, 4096)
            if not chunk:
                break
            out.extend(chunk)
        except OSError:
            break
    elif proc.poll() is not None:
        break
os.close(master)
rc = proc.wait()
sys.stdout.write(out.decode("utf-8", errors="replace"))
sys.exit(rc)
' "$PNIX_ROOT/bin/pnix-list.sh"
	[ "$status" -eq 0 ]
	[ -s "$FZF_INPUT" ]
	grep -q 'brave' "$FZF_INPUT"
	[[ "$output" == *"brave"* ]]
	[[ "$output" != *"No profiles or templates found"* ]]
}
