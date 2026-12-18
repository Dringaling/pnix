#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Tests for backend extra help chain resolution via static # PNIX_EXTRA_HELP: metadata.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	export PNIX_NO_SELF_UPDATE_CHECK=1
	export PNIX_ASSUME_TTY=0
	export PNIX_UI=plain
	HELP_DIR="$BATS_TEST_TMPDIR/help"
	mkdir -p "$HELP_DIR"
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "help-chain: show_help reads # PNIX_EXTRA_HELP: statically from driver script without executing it" {
	local marker="$BATS_TEST_TMPDIR/driver-was-executed"
	cat >"$HELP_DIR/pnix-demo.en.help" <<'EOF'
# pnix-demo
Frontend demo help.
EOF
	cat >"$HELP_DIR/mockix-demo.en.help" <<'EOF'
## mockix-demo — Backend
Main backend help.
EOF
	cat >"$HELP_DIR/mockix-sub1.en.help" <<'EOF'
## mockix-sub1 — Sub 1
Sub 1 help.
EOF
	cat >"$HELP_DIR/mockix-sub2.en.help" <<'EOF'
## mockix-sub2 — Sub 2
Sub 2 help.
EOF
	cat >"$HELP_DIR/mockix-demo.sh" <<EOF
#!/usr/bin/env bash
# PNIX_EXTRA_HELP: mockix-sub1 mockix-sub2
touch "$marker"
exit 99
EOF
	chmod +x "$HELP_DIR/mockix-demo.sh"

	PNIX_LANG=en run show_help pnix-demo "$HELP_DIR" mockix-demo
	[ "$status" -eq 0 ]
	[ ! -e "$marker" ]
	[[ "$output" == *"# pnix-demo"* ]]
	[[ "$output" == *"## mockix-demo — Backend"* ]]
	[[ "$output" == *"## mockix-sub1 — Sub 1"* ]]
	[[ "$output" == *"## mockix-sub2 — Sub 2"* ]]
}

@test "help-chain: driver script metadata takes priority over help file fallback" {
	cat >"$HELP_DIR/pnix-prio.en.help" <<'EOF'
# pnix-prio
EOF
	cat >"$HELP_DIR/mockix-prio.en.help" <<'EOF'
# PNIX_EXTRA_HELP: mockix-from-help
## mockix-prio
EOF
	cat >"$HELP_DIR/mockix-from-driver.en.help" <<'EOF'
## mockix-from-driver
EOF
	cat >"$HELP_DIR/mockix-from-help.en.help" <<'EOF'
## mockix-from-help
EOF
	cat >"$HELP_DIR/mockix-prio.sh" <<'EOF'
#!/usr/bin/env bash
# PNIX_EXTRA_HELP: mockix-from-driver
EOF

	PNIX_LANG=en run show_help pnix-prio "$HELP_DIR" mockix-prio
	[ "$status" -eq 0 ]
	[[ "$output" == *"## mockix-from-driver"* ]]
	[[ "$output" != *"## mockix-from-help"* ]]

	# Remove driver script: fallback to en help file metadata.
	rm -f "$HELP_DIR/mockix-prio.sh"
	PNIX_LANG=en run show_help pnix-prio "$HELP_DIR" mockix-prio
	[ "$status" -eq 0 ]
	[[ "$output" == *"## mockix-from-help"* ]]
	[[ "$output" != *"## mockix-from-driver"* ]]
}

@test "help-chain: multi-hop chain, cycle protection, and deduplication" {
	cat >"$HELP_DIR/pnix-cycle.en.help" <<'EOF'
# pnix-cycle
EOF
	cat >"$HELP_DIR/mockix-a.en.help" <<'EOF'
## mockix-a
EOF
	cat >"$HELP_DIR/mockix-b.en.help" <<'EOF'
## mockix-b
EOF
	cat >"$HELP_DIR/mockix-c.en.help" <<'EOF'
## mockix-c
EOF
	cat >"$HELP_DIR/mockix-a.sh" <<'EOF'
#!/usr/bin/env bash
# PNIX_EXTRA_HELP: mockix-b mockix-c mockix-b
EOF
	cat >"$HELP_DIR/mockix-b.sh" <<'EOF'
#!/usr/bin/env bash
# PNIX_EXTRA_HELP: mockix-a mockix-c pnix-cycle
EOF
	cat >"$HELP_DIR/mockix-c.sh" <<'EOF'
#!/usr/bin/env bash
# PNIX_EXTRA_HELP: mockix-a
EOF

	PNIX_LANG=en run show_help pnix-cycle "$HELP_DIR" mockix-a
	[ "$status" -eq 0 ]
	[ "$(printf '%s\n' "$output" | grep -c '^# pnix-cycle$')" -eq 1 ]
	[ "$(printf '%s\n' "$output" | grep -c '^## mockix-a$')" -eq 1 ]
	[ "$(printf '%s\n' "$output" | grep -c '^## mockix-b$')" -eq 1 ]
	[ "$(printf '%s\n' "$output" | grep -c '^## mockix-c$')" -eq 1 ]
}

@test "help-chain: skips missing extra help and falls back to en when vi translation is absent" {
	cat >"$HELP_DIR/pnix-fb.vi.help" <<'EOF'
# pnix-fb (vi)
EOF
	cat >"$HELP_DIR/mockix-fb.vi.help" <<'EOF'
## mockix-fb (vi)
EOF
	cat >"$HELP_DIR/mockix-extra-vi.vi.help" <<'EOF'
## mockix-extra-vi (vi)
EOF
	cat >"$HELP_DIR/mockix-extra-en-only.en.help" <<'EOF'
## mockix-extra-en-only (en)
EOF
	cat >"$HELP_DIR/mockix-fb.sh" <<'EOF'
#!/usr/bin/env bash
# PNIX_EXTRA_HELP: mockix-missing mockix-extra-vi mockix-extra-en-only
EOF

	PNIX_LANG=vi run show_help pnix-fb "$HELP_DIR" mockix-fb
	[ "$status" -eq 0 ]
	[[ "$output" == *"# pnix-fb (vi)"* ]]
	[[ "$output" == *"## mockix-fb (vi)"* ]]
	[[ "$output" == *"## mockix-extra-vi (vi)"* ]]
	[[ "$output" == *"## mockix-extra-en-only (en)"* ]]
}

@test "help-chain: pnix-install -h on xbps includes xbpsix-install, xbpsix-src, and xbpsix-vup in en and vi" {
	PNIX_FORCE_DISTRO=void PNIX_FORCE_BACKEND=xbps PNIX_LANG=en run "$PNIX_ROOT/bin/pnix-install.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"# pnix-install"* ]]
	[[ "$output" == *"## xbpsix-install — Backend: xbps (Void Linux)"* ]]
	[[ "$output" == *"## xbpsix-src — Backend: xbps (Void Linux)"* ]]
	[[ "$output" == *"## xbpsix-vup — Backend: xbps (Void Linux)"* ]]
	[[ "$output" == *"SRC_DEPS"* ]]
	[[ "$output" == *"VUP_DEPS"* ]]
	[[ "$output" == *"xbpsix-install"* ]]

	PNIX_FORCE_DISTRO=void PNIX_FORCE_BACKEND=xbps PNIX_LANG=vi run "$PNIX_ROOT/bin/pnix-install.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"# pnix-install"* ]]
	[[ "$output" == *"## xbpsix-install — Backend: xbps (Void Linux)"* ]]
	[[ "$output" == *"## xbpsix-src — Backend: xbps (Void Linux)"* ]]
	[[ "$output" == *"## xbpsix-vup — Backend: xbps (Void Linux)"* ]]
	[[ "$output" == *"SRC_DEPS"* ]]
	[[ "$output" == *"VUP_DEPS"* ]]
	[[ "$output" == *"xbpsix-install"* ]]
}

@test "help-chain: pnix-gc -h on xbps includes xbpsix-gc and xbpsix-src in en and vi" {
	PNIX_FORCE_DISTRO=void PNIX_FORCE_BACKEND=xbps PNIX_LANG=en run "$PNIX_ROOT/bin/pnix-gc.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"# pnix-gc"* ]]
	[[ "$output" == *"## xbpsix-gc — Backend: xbps (Void Linux)"* ]]
	[[ "$output" == *"## xbpsix-src — Backend: xbps (Void Linux)"* ]]

	PNIX_FORCE_DISTRO=void PNIX_FORCE_BACKEND=xbps PNIX_LANG=vi run "$PNIX_ROOT/bin/pnix-gc.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"# pnix-gc"* ]]
	[[ "$output" == *"## xbpsix-gc — Backend: xbps (Void Linux)"* ]]
	[[ "$output" == *"## xbpsix-src — Backend: xbps (Void Linux)"* ]]
}

@test "help-chain: apt and pacman backends without PNIX_EXTRA_HELP are unaffected" {
	PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt PNIX_LANG=en run "$PNIX_ROOT/bin/pnix-install.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"# pnix-install"* ]]
	[[ "$output" == *"# aptix-install"* ]]
	[[ "$output" != *"xbpsix-src"* ]]
	[[ "$output" != *"xbpsix-vup"* ]]

	PNIX_FORCE_DISTRO=arch PNIX_FORCE_BACKEND=pacman PNIX_LANG=en run "$PNIX_ROOT/bin/pnix-install.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"# pnix-install"* ]]
	[[ "$output" == *"# pacmanix-install"* ]]
	[[ "$output" != *"xbpsix-src"* ]]
	[[ "$output" != *"xbpsix-vup"* ]]
}

@test "help-chain: utils/help.sh and frontends remain 100% backend-neutral" {
	! grep -Eq 'xbpsix-src|xbpsix-vup' "$PNIX_ROOT/utils/help.sh" "$PNIX_ROOT"/bin/pnix-*.sh
	run bash "$PNIX_ROOT/scripts/check-frontend-neutral.sh"
	[ "$status" -eq 0 ]
}
