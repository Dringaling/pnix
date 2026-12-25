#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Fail-first tests for Module 162 (2-step confirm in pnix-install, batch UX in pnix-list & pnix-recover).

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

make_profile() {
	local name="$1"
	local dir="$PNIX_ROOT/local/cached_profiles/void/$name"
	mkdir -p "$dir"
	cat >"$dir/$name.conf" <<EOF
NAME="$name"
VERSION="1.0_1"
DESC="profile $name"
DEPS="jq"
TAGS="pkg"
EOF
}

@test "Module 162 fail-first: pnix-install interactive asks 2 steps once for batch (mode + auto-yes)" {
	make_profile pkga
	make_profile pkgb

	local gum_stub="$BATS_TEST_TMPDIR/gum_stub"
	cat >"$gum_stub" <<'EOF'
#!/usr/bin/env bash
case "$1" in
choose)
	echo "CHOOSE: $*" >>"$BATS_TEST_TMPDIR/gum-calls"
	# Pick first item (Install and update — default)
	shift
	while [ $# -gt 0 ]; do
		case "$1" in
		--header|--height|--cursor|--selected-prefix|--unselected-prefix|--cursor-prefix|--limit) shift 2 ;;
		--) shift; [ $# -gt 0 ] && printf '%s\n' "$1"; exit 0 ;;
		--*) shift ;;
		*) printf '%s\n' "$1"; exit 0 ;;
		esac
	done
	exit 0
	;;
confirm)
	echo "CONFIRM: $*" >>"$BATS_TEST_TMPDIR/gum-calls"
	# Decline auto-yes (default No)
	exit 1
	;;
esac
exit 0
EOF
	local fzf_stub="$BATS_TEST_TMPDIR/fzf_stub"
	cat >"$fzf_stub" <<'EOF'
#!/usr/bin/env bash
echo "CHOOSE: $*" >>"$BATS_TEST_TMPDIR/gum-calls"
head -n 1
EOF
	chmod +x "$gum_stub" "$fzf_stub"

	unset PNIX_NO_PROMPT PNIX_UPDATE
	PNIX_ASSUME_TTY=1 PNIX_UI=auto PNIX_GUM_BIN="$gum_stub" PNIX_FZF_BIN="$fzf_stub" \
		run "$PNIX_ROOT/bin/pnix-install.sh" pkga pkgb
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/gum-calls" ]
	[ "$(grep -c '^CHOOSE:' "$BATS_TEST_TMPDIR/gum-calls")" -eq 1 ]
	[ "$(grep -c '^CONFIRM:' "$BATS_TEST_TMPDIR/gum-calls")" -eq 1 ]
}

@test "Module 162 fail-first: pnix-list --action install skips outer confirm, does not inject -y, and calls pnix-install once" {
	make_profile pkga
	make_profile pkgb

	local inst_stub="$BATS_TEST_TMPDIR/inst_stub"
	cat >"$inst_stub" <<'EOF'
#!/usr/bin/env bash
echo "INSTALL: $*" >>"$BATS_TEST_TMPDIR/inst-calls"
EOF
	chmod +x "$inst_stub"

	local gum_stub="$BATS_TEST_TMPDIR/gum_stub"
	cat >"$gum_stub" <<'EOF'
#!/usr/bin/env bash
case "$1" in
confirm|choose)
	echo "GUM: $*" >>"$BATS_TEST_TMPDIR/gum-calls"
	exit 1
	;;
esac
exit 0
EOF
	chmod +x "$gum_stub"

	local fzf_stub="$BATS_TEST_TMPDIR/fzf_stub"
	cat >"$fzf_stub" <<'EOF'
#!/usr/bin/env bash
cat | grep -E '(pkga|pkgb)' || true
EOF
	chmod +x "$fzf_stub"

	unset PNIX_NO_PROMPT
	PNIX_ASSUME_TTY=1 PNIX_UI=auto PNIX_GUM_BIN="$gum_stub" PNIX_FZF_BIN="$fzf_stub" PNIX_INSTALL_BIN="$inst_stub" \
		run "$PNIX_ROOT/bin/pnix-list.sh" --action install
	[ "$status" -eq 0 ]
	# No outer confirm prompt from pnix-list / pnix_search_install_profiles.
	[ ! -e "$BATS_TEST_TMPDIR/gum-calls" ]
	# Single batch call to pnix-install without injecting -y.
	[ "$(wc -l <"$BATS_TEST_TMPDIR/inst-calls")" -eq 1 ]
	! grep -q ' -y' "$BATS_TEST_TMPDIR/inst-calls"
	grep -q 'pkga pkgb' "$BATS_TEST_TMPDIR/inst-calls"
}

@test "Module 162 fail-first: pnix-list --action remove asks batch confirm 1 then auto-yes confirm 2 with warning" {
	make_profile pkga
	make_profile pkgb
	ln -sfn "../cached_profiles/void/pkga" "$PNIX_ROOT/local/profiles/void/pkga"
	ln -sfn "../cached_profiles/void/pkgb" "$PNIX_ROOT/local/profiles/void/pkgb"
	export MOCK_INSTALLED="pnix-deadbeef00-pkga pnix-deadbeef00-pkgb"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-pkga-1.0_1 pnix-deadbeef00-pkgb-1.0_1"

	local rm_stub="$BATS_TEST_TMPDIR/rm_stub"
	cat >"$rm_stub" <<'EOF'
#!/usr/bin/env bash
echo "REMOVE: $*" >>"$BATS_TEST_TMPDIR/rm-calls"
EOF
	chmod +x "$rm_stub"

	local gum_stub="$BATS_TEST_TMPDIR/gum_stub"
	cat >"$gum_stub" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = "confirm" ]; then
	echo "CONFIRM: $*" >>"$BATS_TEST_TMPDIR/gum-calls"
	# Accept both confirm 1 (batch) and confirm 2 (auto-yes)
	exit 0
fi
exit 0
EOF
	chmod +x "$gum_stub"

	local fzf_stub="$BATS_TEST_TMPDIR/fzf_stub"
	cat >"$fzf_stub" <<'EOF'
#!/usr/bin/env bash
cat | grep -E '(pkga|pkgb)' || true
EOF
	chmod +x "$fzf_stub"

	unset PNIX_NO_PROMPT
	PNIX_SKIP_GC=1 PNIX_ASSUME_TTY=1 PNIX_UI=auto PNIX_GUM_BIN="$gum_stub" PNIX_FZF_BIN="$fzf_stub" PNIX_REMOVE_BIN="$rm_stub" \
		run "$PNIX_ROOT/bin/pnix-list.sh" --action remove
	[ "$status" -eq 0 ]
	[ "$(grep -c '^CONFIRM:' "$BATS_TEST_TMPDIR/gum-calls")" -eq 2 ]
	# Because confirm 2 (auto-yes) was accepted, -y is passed to pnix-remove.
	grep -q 'REMOVE:.*-y' "$BATS_TEST_TMPDIR/rm-calls"
}

@test "Module 162 fail-first: pnix-recover asks confirmation only once for a batch of multiple profiles" {
	make_profile pkga
	make_profile pkgb
	export MOCK_INSTALLED="pnix-deadbeef00-pkga pnix-deadbeef00-pkgb"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-pkga-1.0_1 pnix-deadbeef00-pkgb-1.0_1"

	local gum_stub="$BATS_TEST_TMPDIR/gum_stub"
	cat >"$gum_stub" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = "confirm" ]; then
	echo "CONFIRM: $*" >>"$BATS_TEST_TMPDIR/gum-calls"
	exit 0
fi
exit 0
EOF
	chmod +x "$gum_stub"

	unset PNIX_NO_PROMPT
	PNIX_ASSUME_TTY=1 PNIX_UI=auto PNIX_GUM_BIN="$gum_stub" \
		run "$PNIX_ROOT/bin/pnix-recover.sh" pkga pkgb
	[ "$status" -eq 0 ]
	[ -f "$BATS_TEST_TMPDIR/gum-calls" ]
	[ "$(grep -c '^CONFIRM:' "$BATS_TEST_TMPDIR/gum-calls")" -eq 1 ]
}
