#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Verification & fail-first tests for Module 156 (pnix-remove multi-pkg & 3-choice GC prompt).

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

@test "Module 156 guard: pnix-remove pkga pkgb removes both packages in one call" {
	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/pkga" "$PNIX_ROOT/local/cached_profiles/void/pkgb"
	cat >"$PNIX_ROOT/local/cached_profiles/void/pkga/pkga.conf" <<'EOF'
NAME="pkga"
VERSION="1.0_1"
DESC="pkg a"
DEPS="jq"
TAGS="pkg"
EOF
	cat >"$PNIX_ROOT/local/cached_profiles/void/pkgb/pkgb.conf" <<'EOF'
NAME="pkgb"
VERSION="1.0_1"
DESC="pkg b"
DEPS="jq"
TAGS="pkg"
EOF
	export MOCK_INSTALLED="pnix-deadbeef00-pkga pnix-deadbeef00-pkgb"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-pkga-1.0_1 pnix-deadbeef00-pkgb-1.0_1"

	PNIX_SKIP_GC=1 run "$PNIX_ROOT/bin/pnix-remove.sh" --no-cleanup -y pkga pkgb
	[ "$status" -eq 0 ]
	grep -q 'xbps-remove -y pnix-deadbeef00-pkga$' "$BATS_TEST_TMPDIR/backend-args"
	grep -q 'xbps-remove -y pnix-deadbeef00-pkgb$' "$BATS_TEST_TMPDIR/backend-args"
}

@test "Module 156 fail-first: pnix-remove offers 3 GC choices (dry-run only, dry-run then confirm real, skip)" {
	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/pkga"
	cat >"$PNIX_ROOT/local/cached_profiles/void/pkga/pkga.conf" <<'EOF'
NAME="pkga"
VERSION="1.0_1"
DESC="pkg a"
DEPS="jq"
TAGS="pkg"
EOF
	local gc_stub="$BATS_TEST_TMPDIR/gc_stub"
	cat >"$gc_stub" <<'EOF'
#!/usr/bin/env bash
echo "gc $*" >>"$BATS_TEST_TMPDIR/gc-calls"
EOF
	chmod +x "$gc_stub"

	local gum_stub="$BATS_TEST_TMPDIR/gum_stub"
	cat >"$gum_stub" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = "choose" ]; then
	echo "CHOOSE: $*" >>"$BATS_TEST_TMPDIR/gum-calls"
	# Pick first option (dry-run only)
	for a in "$@"; do
		case "$a" in
		*dry-run*only*|*dry-run*)
			printf '%s\n' "$a"
			exit 0
			;;
		esac
	done
	exit 0
fi
exit 1
EOF
	local fzf_stub="$BATS_TEST_TMPDIR/fzf_stub"
	cat >"$fzf_stub" <<'EOF'
#!/usr/bin/env bash
echo "CHOOSE: $*" >>"$BATS_TEST_TMPDIR/gum-calls"
while IFS= read -r line; do
	case "$line" in
	*dry-run*only*|*dry-run*)
		printf '%s\n' "$line"
		exit 0
		;;
	esac
done
exit 1
EOF
	chmod +x "$gum_stub" "$fzf_stub"

	export MOCK_INSTALLED="pnix-deadbeef00-pkga"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-pkga-1.0_1"
	unset PNIX_NO_PROMPT
	PNIX_ASSUME_TTY=1 PNIX_UI=auto PNIX_GUM_BIN="$gum_stub" PNIX_FZF_BIN="$fzf_stub" PNIX_GC_BIN="$gc_stub" \
		run "$PNIX_ROOT/bin/pnix-remove.sh" --no-cleanup pkga
	[ "$status" -eq 0 ]

	# Expected after fix: gum choose is invoked with 3 GC options and runs `gc --dry-run`.
	[ -f "$BATS_TEST_TMPDIR/gum-calls" ]
	grep -q -- '--dry-run' "$BATS_TEST_TMPDIR/gc-calls"
}

_gc156_setup() {
	mkdir -p "$PNIX_ROOT/local/cached_profiles/void/pkga"
	cat >"$PNIX_ROOT/local/cached_profiles/void/pkga/pkga.conf" <<'EOF2'
NAME="pkga"
VERSION="1.0_1"
DESC="pkg a"
DEPS="jq"
EOF2
	cat >"$BATS_TEST_TMPDIR/gc_stub" <<'EOF2'
#!/usr/bin/env bash
echo "gc $*" >>"$BATS_TEST_TMPDIR/gc-calls"
EOF2
	chmod +x "$BATS_TEST_TMPDIR/gc_stub"
	export MOCK_INSTALLED="pnix-deadbeef00-pkga"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-pkga-1.0_1"
	unset PNIX_NO_PROMPT
}

_gc156_gum() {
	# $1 = substring of the option to pick; $2 = confirm answer (yes/no)
	cat >"$BATS_TEST_TMPDIR/gum_stub" <<EOF2
#!/usr/bin/env bash
if [ "\$1" = "choose" ]; then
	for a in "\$@"; do
		case "\$a" in
		*"$1"*) printf '%s\n' "\$a"; exit 0 ;;
		esac
	done
	exit 1
fi
if [ "\$1" = "confirm" ]; then
	[ "$2" = "yes" ]; exit \$?
fi
exit 1
EOF2
	cat >"$BATS_TEST_TMPDIR/fzf_stub" <<EOF2
#!/usr/bin/env bash
while IFS= read -r line; do
	case "\$line" in
	*"$1"*) printf '%s\n' "\$line"; exit 0 ;;
	esac
done
exit 1
EOF2
	chmod +x "$BATS_TEST_TMPDIR/gum_stub" "$BATS_TEST_TMPDIR/fzf_stub"
}

@test "Module 156: dry-run then confirm declined does not run real gc" {
	_gc156_setup
	_gc156_gum "dry-run first" no
	PNIX_ASSUME_TTY=1 PNIX_UI=auto PNIX_GUM_BIN="$BATS_TEST_TMPDIR/gum_stub" PNIX_FZF_BIN="$BATS_TEST_TMPDIR/fzf_stub" PNIX_GC_BIN="$BATS_TEST_TMPDIR/gc_stub" \
		run "$PNIX_ROOT/bin/pnix-remove.sh" --no-cleanup pkga
	[ "$status" -eq 0 ]
	grep -qx 'gc --dry-run' "$BATS_TEST_TMPDIR/gc-calls"
	[ "$(wc -l <"$BATS_TEST_TMPDIR/gc-calls")" -eq 1 ]
}

@test "Module 156: dry-run then confirm accepted runs real gc" {
	_gc156_setup
	_gc156_gum "dry-run first" yes
	PNIX_ASSUME_TTY=1 PNIX_UI=auto PNIX_GUM_BIN="$BATS_TEST_TMPDIR/gum_stub" PNIX_FZF_BIN="$BATS_TEST_TMPDIR/fzf_stub" PNIX_GC_BIN="$BATS_TEST_TMPDIR/gc_stub" \
		run "$PNIX_ROOT/bin/pnix-remove.sh" --no-cleanup pkga
	[ "$status" -eq 0 ]
	grep -qx 'gc --dry-run' "$BATS_TEST_TMPDIR/gc-calls"
	grep -qx 'gc ' "$BATS_TEST_TMPDIR/gc-calls"
}

@test "Module 156: skip option and non-interactive never call gc" {
	_gc156_setup
	_gc156_gum "Skip" no
	PNIX_ASSUME_TTY=1 PNIX_UI=auto PNIX_GUM_BIN="$BATS_TEST_TMPDIR/gum_stub" PNIX_FZF_BIN="$BATS_TEST_TMPDIR/fzf_stub" PNIX_GC_BIN="$BATS_TEST_TMPDIR/gc_stub" \
		run "$PNIX_ROOT/bin/pnix-remove.sh" --no-cleanup pkga
	[ "$status" -eq 0 ]
	[ ! -f "$BATS_TEST_TMPDIR/gc-calls" ]
	PNIX_NO_PROMPT=1 PNIX_GC_BIN="$BATS_TEST_TMPDIR/gc_stub" \
		run "$PNIX_ROOT/bin/pnix-remove.sh" --no-cleanup pkga
	[ ! -f "$BATS_TEST_TMPDIR/gc-calls" ]
}
