#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix-select: candidate sources and plain output.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/list.sh
	source "$PNIX_ROOT/utils/list.sh"
	# shellcheck source=../utils/profile.sh
	source "$PNIX_ROOT/utils/profile.sh"
	# shellcheck source=../utils/search.sh
	source "$PNIX_ROOT/utils/search.sh"
	# shellcheck source=../utils/actions.sh
	source "$PNIX_ROOT/utils/actions.sh"
	export PNIX_DISTRO=void
	export PNIX_UI=plain
	mkdir -p "$PNIX_ROOT/catalog" "$PNIX_ROOT/cached_profiles/void/office"
	cat >"$PNIX_ROOT/catalog/void-official.tsv" <<'EOF'
pkg	desc	repo_id	tags	repo_url	long_desc
libreoffice	Bộ văn phòng	void	office,doc		
EOF
	cat >"$PNIX_ROOT/cached_profiles/void/office/office.conf" <<'EOF'
NAME="office"
VERSION="1.0_1"
DESC="Office profile"
DEPS="
  git
"
TAGS="pnix metapackage"
EOF
	STUB="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB"
	cat >"$STUB/xbps-query" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  -l) printf 'ii foo-1.0_1 Foo\n' ;;
  -m) printf 'installed-pkg\n' ;;
  *) exit 1 ;;
esac
EOF
	chmod +x "$STUB/xbps-query"
	export PATH="$STUB:$PATH"
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "select: --scope void lists official catalog packages" {
	run "$PNIX_ROOT/bin/pnix-select.sh" --plain --scope void
	[ "$status" -eq 0 ]
	[[ "$output" == *"libreoffice"* ]]
}

@test "select: --scope profile lists profiles directly without extracting DEPS" {
	run "$PNIX_ROOT/bin/pnix-select.sh" --plain --scope profile
	[ "$status" -eq 0 ]
	[[ "$output" == *"office"* ]]
	[[ "$output" != *"git"* ]]
}

@test "select: --state installed lists installed pnix profiles" {
	cat >"$PNIX_ROOT/drivers/xbps/xbpsix-list.sh" <<'EOF'
#!/usr/bin/env bash
printf 'pnix-deadbeef00-office\toffice\tdeadbeef00\t1000\tusera\tinstalled\n'
EOF
	chmod +x "$PNIX_ROOT/drivers/xbps/xbpsix-list.sh"
	export PNIX_TOKEN=deadbeef00
	export PNIX_TEST_UID=1000
	run "$PNIX_ROOT/bin/pnix-select.sh" --plain --scope profile --state installed
	[ "$status" -eq 0 ]
	[[ "$output" == *"office"* ]]
}

@test "select: invalid --scope, --source, or --state fails fast" {
	run "$PNIX_ROOT/bin/pnix-select.sh" --plain --scope invalid
	[ "$status" -ne 0 ]
	run "$PNIX_ROOT/bin/pnix-select.sh" --plain --source installed
	[ "$status" -ne 0 ]
	run "$PNIX_ROOT/bin/pnix-select.sh" --plain --state bogus
	[ "$status" -ne 0 ]
}

@test "select: empty candidate set exits non-zero" {
	rm -f "$PNIX_ROOT/catalog/void-official.tsv"
	rm -rf "$PNIX_ROOT/cached_profiles/void/office"
	run "$PNIX_ROOT/bin/pnix-select.sh" --plain --scope void
	[ "$status" -eq 1 ]
}

@test "select: interactive mixed profile and package selection ignores other:* and passes clean rows to actions menu" {
	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
printf 'profile:office\toffice\n'
printf 'void:libreoffice\tlibreoffice\n'
printf 'other:foreign-app:deadbeef01:1001\tforeign-app\n'
EOF
	cat >"$STUB/gum" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = "choose" ]; then
  printf '%s\n' "$*" >"${MOCK_GUM_ARGS:?}"
  printf 'Exit\n'
  exit 0
fi
exit 0
EOF
	chmod +x "$STUB/fzf" "$STUB/gum"
	export PNIX_FZF_BIN="$STUB/fzf"
	export PNIX_GUM_BIN="$STUB/gum"
	export MOCK_GUM_ARGS="$BATS_TEST_TMPDIR/gum.args"
	export PNIX_UI=auto
	export PNIX_ASSUME_TTY=1
	unset PNIX_NO_PROMPT

	run "$PNIX_ROOT/bin/pnix-select.sh" --scope all
	[ "$status" -eq 0 ]
	# Mixed profiles + packages menu should appear, and foreign-app must not leak.
	[ -s "$MOCK_GUM_ARGS" ]
	! grep -q 'foreign-app' "$MOCK_GUM_ARGS"
}
