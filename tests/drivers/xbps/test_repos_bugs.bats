#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Fail-first reproduction tests for REPOS normalization & PRE_DEPS stdin bugs
# discovered while investigating `MISSING: CRC-odyssey>=0` on repo.osowoso.org.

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
	export PNIX_FORCE_DISTRO=void
	export PNIX_FORCE_BACKEND=xbps
	export PNIX_NO_SELF_UPDATE_CHECK=1
}

teardown() {
	pnix_test_assert_clean_repo
}

run_xbps() {
	run "$PNIX_ROOT/drivers/xbps/xbpsix-install.sh" "$1"
}

@test "control: xbps-uhelper matches CRC-odyssey-1_12 against CRC-odyssey>=0" {
	command -v xbps-uhelper >/dev/null 2>&1 || skip "xbps-uhelper not installed"
	# xbps-uhelper pkgmatch exits 1 on match and 0 on non-match.
	run xbps-uhelper pkgmatch 'CRC-odyssey-1_12' 'CRC-odyssey>=0'
	[ "$status" -eq 1 ]
}

@test "REPOS bug 1: trailing slash is stripped before passing --repository to xbps-install" {
	cat >"$WORK/odyssey.conf" <<'EOF'
NAME="odyssey"
VERSION="1.0_1"
DESC="Odyssey repo test"
REPOS="https://repo.osowoso.org/x86_64/"
DEPS="CRC-odyssey"
TAGS="pnix"
EOF
	run_xbps "$WORK/odyssey.conf"
	[ "$status" -eq 0 ]

	local args="$BATS_TEST_TMPDIR/backend-args"
	grep -q -- '--repository=https://repo.osowoso.org/x86_64 ' "$args"
	! grep -q -- '--repository=https://repo.osowoso.org/x86_64/' "$args"
}

@test "REPOS bug 2: comments inside multiline REPOS are stripped" {
	cat >"$WORK/odyssey.conf" <<'EOF'
NAME="odyssey"
VERSION="1.0_1"
DESC="Odyssey repo test"
REPOS="
  # osowoso community repository
  https://repo.osowoso.org/x86_64 # inline comment
"
DEPS="CRC-odyssey"
TAGS="pnix"
EOF
	run_xbps "$WORK/odyssey.conf"
	[ "$status" -eq 0 ]

	local args="$BATS_TEST_TMPDIR/backend-args"
	grep -q -- '--repository=https://repo.osowoso.org/x86_64 ' "$args"
	! grep -q -- '--repository=#' "$args"
	! grep -q -- '--repository=osowoso' "$args"
	! grep -q -- '--repository=inline' "$args"
}

@test "REPOS bug 3: leading repository= prefix from xbps.d is normalized" {
	cat >"$WORK/odyssey.conf" <<'EOF'
NAME="odyssey"
VERSION="1.0_1"
DESC="Odyssey repo test"
REPOS="repository=https://repo.osowoso.org/x86_64"
DEPS="CRC-odyssey"
TAGS="pnix"
EOF
	run_xbps "$WORK/odyssey.conf"
	[ "$status" -eq 0 ]

	local args="$BATS_TEST_TMPDIR/backend-args"
	grep -q -- '--repository=https://repo.osowoso.org/x86_64 ' "$args"
	! grep -q -- '--repository=repository=' "$args"
}

@test "PRE_DEPS bug 4: xbps-install keeps caller stdin during PRE_DEPS stages (for RSA key prompt)" {
	local stub="$BATS_TEST_TMPDIR/stdin_bin"
	mkdir -p "$stub"
	cat >"$stub/xbps-install" <<EOF
#!/usr/bin/env bash
echo "xbps-install \$*" >>"$BATS_TEST_TMPDIR/backend-args"
pkg="\${!#}"
if [[ "\$pkg" == *-r1 ]]; then
	IFS= read -r answer || answer=""
	printf '%s\n' "\$answer" >"$BATS_TEST_TMPDIR/stage1-stdin"
fi
exit 0
EOF
	chmod +x "$stub/xbps-install"

	cat >"$WORK/odyssey.conf" <<'EOF'
NAME="odyssey"
VERSION="1.0_1"
DESC="Odyssey repo test"
REPOS="https://repo.osowoso.org/x86_64"
PRE_DEPS="
  CRC-odyssey
"
DEPS="hello"
TAGS="pnix"
EOF
	PATH="$stub:$PATH" run bash -c 'printf "y\n" | "$1" "$2"' _ \
		"$PNIX_ROOT/drivers/xbps/xbpsix-install.sh" "$WORK/odyssey.conf"
	[ "$status" -eq 0 ]
	[ "$(cat "$BATS_TEST_TMPDIR/stage1-stdin")" = "y" ]
}

@test "REPOS update-only: normalized REPOS is passed to xbps-install -Suy on -u" {
	cat >"$WORK/odyssey.conf" <<'EOF'
NAME="odyssey"
VERSION="1.0_1"
DESC="Odyssey repo test"
REPOS="
  # osowoso repo
  repository=https://repo.osowoso.org/x86_64/ # trailing slash + comment
"
DEPS="CRC-odyssey"
TAGS="pnix"
EOF
	run_xbps "$WORK/odyssey.conf"
	[ "$status" -eq 0 ]

	: >"$BATS_TEST_TMPDIR/backend-args"
	export MOCK_PKG_INSTALLED=1
	export MOCK_PKG_VERSION="1.0.1700000000_1"
	PNIX_UPDATE=1 run_xbps "$WORK/odyssey.conf"
	[ "$status" -eq 0 ]

	local args="$BATS_TEST_TMPDIR/backend-args"
	grep -q -- 'xbps-install -Suy --repository=https://repo.osowoso.org/x86_64$' "$args"
	! grep -q -- '--repository=repository=' "$args"
	! grep -q -- '--repository=#' "$args"
}
