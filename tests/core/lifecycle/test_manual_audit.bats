#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Tests for manual package snapshot/diff and install session audit.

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
	export TMPDIR="$BATS_TEST_TMPDIR/tmp"
	mkdir -p "$TMPDIR"
	export PNIX_UI=plain
	export PNIX_NO_PROMPT=1
	export PNIX_LANG=en
	export PNIX_NO_SELF_UPDATE_CHECK=1
	export PNIX_DISTRO=void
	export PNIX_BACKEND=xbps
	export PNIX_STATE_DIR="$BATS_TEST_TMPDIR/state"
	unset PNIX_STATE_FILE PNIX_MANUAL_AUDIT_FILE
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
}

teardown() {
	chmod -R u+w "$PNIX_STATE_DIR" 2>/dev/null || true
	pnix_test_assert_clean_repo
}

# Create a stub xbps-query that reads manual pkgvers from $MANUAL_STATE_FILE.
setup_stub_xbps_query() {
	local stub="$BATS_TEST_TMPDIR/qstub"
	mkdir -p "$stub"
	export MANUAL_STATE_FILE="$BATS_TEST_TMPDIR/manual_pkgs.txt"
	: >"$MANUAL_STATE_FILE"
	cat >"$stub/xbps-query" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -m)
    cat "${MANUAL_STATE_FILE:-/dev/null}"
    exit 0
    ;;
  -l)
    exit 0
    ;;
  *)
    exit 1
    ;;
esac
EOF
	chmod +x "$stub/xbps-query"
	export PATH="$stub:$PATH"
}

# Create a minimal local profile in the sandbox.
make_local_profile() {
	local name="$1" extra="${2:-}"
	local dir="$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/${name}"
	mkdir -p "$dir"
	cat >"${dir}/${name}.conf" <<EOF
NAME="${name}"
VERSION="1.0_1"
DESC="Test profile ${name}"
DEPS="pkg-${name}"
TAGS="pnix test"
${extra}
EOF
	printf '%s\n' "${dir}/${name}.conf"
}

@test "pnix_manual_snapshot sorts and deduplicates manual packages" {
	setup_stub_xbps_query
	printf 'zebra-1.0_1\ncups-2.4.20_2\nalpha-0.1_1\ncups-2.4.20_2\n' >"$MANUAL_STATE_FILE"
	local out="$BATS_TEST_TMPDIR/snap.txt"

	run pnix_manual_snapshot "$out"
	[ "$status" -eq 0 ]
	[ "$(cat "$out")" = $'alpha\ncups\nzebra' ]
}

@test "pnix_manual_diff returns after - before and ignores version bumps" {
	setup_stub_xbps_query
	printf 'pkg-old-1.0_1\ncups-2.4.20_1\n' >"$MANUAL_STATE_FILE"
	local before="$BATS_TEST_TMPDIR/before.txt"
	pnix_manual_snapshot "$before"

	# cups is upgraded in version (not a new package); new-pkg and pnix-tok-demo are added.
	printf 'pkg-old-1.0_1\ncups-2.4.20_2\npnix-tok-obsidian-vup-1.0_1\nnew-pkg-3.2_1\n' >"$MANUAL_STATE_FILE"

	run pnix_manual_diff "$before"
	[ "$status" -eq 0 ]
	[ "$output" = $'new-pkg\npnix-tok-obsidian-vup' ]
	# Auto-created after temp file must be cleaned up.
	[ -z "$(find "$TMPDIR" -maxdepth 1 -name 'pnix-manual-*' -print)" ]
}

@test "pnix-install reports newly added manual packages at end of session and cleans tmpfs" {
	setup_stub_xbps_query
	printf 'pkg-old-1.0_1\n' >"$MANUAL_STATE_FILE"
	make_local_profile demo

	# Use a fake PNIX_ROOT overlay with a custom xbpsix-install.sh that mutates MANUAL_STATE_FILE.
	local fake_root="$BATS_TEST_TMPDIR/fake_root"
	mkdir -p "$fake_root/bin" "$fake_root/drivers/xbps"
	cp "$PNIX_ROOT/bin/pnix-install.sh" "$fake_root/bin/pnix-install.sh"
	ln -s "$PNIX_ROOT/utils" "$fake_root/utils"
	ln -s "$PNIX_ROOT/lang" "$fake_root/lang"
	ln -s "$PNIX_ROOT/drivers/xbps/xbpsix-query.sh" "$fake_root/drivers/xbps/xbpsix-query.sh"
	cat >"$fake_root/drivers/xbps/xbpsix-install.sh" <<'EOF'
#!/usr/bin/env bash
printf 'pnix-tok-obsidian-vup-1.0_1\ncups-2.4.20_2\n' >>"$MANUAL_STATE_FILE"
exit 0
EOF
	chmod +x "$fake_root/drivers/xbps/xbpsix-install.sh"

	run env PNIX_ROOT="$fake_root" "$fake_root/bin/pnix-install.sh" -y demo
	[ "$status" -eq 0 ]
	[[ "$output" == *"New manual packages added during this install session (2):"* ]]
	[[ "$output" == *"  - cups"* ]]
	[[ "$output" == *"  - pnix-tok-obsidian-vup"* ]]
	[[ "$output" != *"  - pkg-old"* ]]
	[ -z "$(find "$TMPDIR" -maxdepth 1 -name 'pnix-manual-*' -print)" ]
}

@test "pnix-install is silent when no new manual packages or on --dry-run" {
	setup_stub_xbps_query
	printf 'pkg-old-1.0_1\n' >"$MANUAL_STATE_FILE"
	make_local_profile demo

	local fake_root="$BATS_TEST_TMPDIR/fake_root"
	mkdir -p "$fake_root/bin" "$fake_root/drivers/xbps"
	cp "$PNIX_ROOT/bin/pnix-install.sh" "$fake_root/bin/pnix-install.sh"
	ln -s "$PNIX_ROOT/utils" "$fake_root/utils"
	ln -s "$PNIX_ROOT/lang" "$fake_root/lang"
	ln -s "$PNIX_ROOT/drivers/xbps/xbpsix-query.sh" "$fake_root/drivers/xbps/xbpsix-query.sh"
	cat >"$fake_root/drivers/xbps/xbpsix-install.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
	chmod +x "$fake_root/drivers/xbps/xbpsix-install.sh"

	# Case 1: no new manual packages -> silent.
	run env PNIX_ROOT="$fake_root" "$fake_root/bin/pnix-install.sh" -y demo
	[ "$status" -eq 0 ]
	[[ "$output" != *"New manual packages"* ]]
	[ -z "$(find "$TMPDIR" -maxdepth 1 -name 'pnix-manual-*' -print)" ]

	# Case 2: --dry-run -> skips audit even if state mutates, no temp file created.
	cat >"$fake_root/drivers/xbps/xbpsix-install.sh" <<'EOF'
#!/usr/bin/env bash
printf 'should-not-report-1.0_1\n' >>"$MANUAL_STATE_FILE"
exit 0
EOF
	chmod +x "$fake_root/drivers/xbps/xbpsix-install.sh"

	run env PNIX_ROOT="$fake_root" "$fake_root/bin/pnix-install.sh" -y demo -- --dry-run
	[ "$status" -eq 0 ]
	[[ "$output" != *"New manual packages"* ]]
	[[ "$output" != *"should-not-report"* ]]
	[ -z "$(find "$TMPDIR" -maxdepth 1 -name 'pnix-manual-*' -print)" ]
}

@test "batch install and nested PRE_DEP_PROFILES print manual audit exactly once" {
	setup_stub_xbps_query
	printf 'pkg-old-1.0_1\n' >"$MANUAL_STATE_FILE"
	make_local_profile dep1
	make_local_profile app1 'PRE_DEP_PROFILES="dep1"'
	make_local_profile app2

	local fake_root="$BATS_TEST_TMPDIR/fake_root"
	mkdir -p "$fake_root/bin" "$fake_root/drivers/xbps"
	cp "$PNIX_ROOT/bin/pnix-install.sh" "$fake_root/bin/pnix-install.sh"
	ln -s "$PNIX_ROOT/utils" "$fake_root/utils"
	ln -s "$PNIX_ROOT/lang" "$fake_root/lang"
	ln -s "$PNIX_ROOT/drivers/xbps/xbpsix-query.sh" "$fake_root/drivers/xbps/xbpsix-query.sh"
	local audit_files_log="$BATS_TEST_TMPDIR/audit_files.log"
	: >"$audit_files_log"
	cat >"$fake_root/drivers/xbps/xbpsix-install.sh" <<EOF
#!/usr/bin/env bash
conf="\$1"
stem="\$(basename "\$conf" .conf)"
printf '%s\n' "\${PNIX_MANUAL_AUDIT_FILE:-}" >>"$audit_files_log"
printf 'pkg-%s-1.0_1\n' "\$stem" >>"\$MANUAL_STATE_FILE"
exit 0
EOF
	chmod +x "$fake_root/drivers/xbps/xbpsix-install.sh"

	run env PNIX_ROOT="$fake_root" "$fake_root/bin/pnix-install.sh" -y app1 app2
	[ "$status" -eq 0 ]

	# Exactly 1 header printed across dep1 + app1 + app2.
	local count
	count="$(printf '%s\n' "$output" | grep -c 'New manual packages added during this install session' || true)"
	[ "$count" -eq 1 ]
	[[ "$output" == *"  - pkg-dep1"* ]]
	[[ "$output" == *"  - pkg-app1"* ]]
	[[ "$output" == *"  - pkg-app2"* ]]

	# All 3 invocations saw the exact same single PNIX_MANUAL_AUDIT_FILE.
	local unique_files
	unique_files="$(sort -u "$audit_files_log" | wc -l)"
	[ "$unique_files" -eq 1 ]
	[ -z "$(find "$TMPDIR" -maxdepth 1 -name 'pnix-manual-*' -print)" ]
}

@test "manual audit runs on mid-session failure via EXIT trap and preserves existing EXIT trap" {
	setup_stub_xbps_query
	printf 'pkg-old-1.0_1\n' >"$MANUAL_STATE_FILE"
	local marker="$BATS_TEST_TMPDIR/existing_trap_ran"

	run bash -c '
		set -Eeuo pipefail
		source "$PNIX_ROOT/utils/common.sh"
		trap "touch \"$1\"" EXIT
		pnix_manual_audit_begin
		printf "leaked-dep-2.0_1\n" >>"$MANUAL_STATE_FILE"
		exit 42
	' _ "$marker"

	[ "$status" -eq 42 ]
	[ -f "$marker" ]
	[[ "$output" == *"New manual packages added during this install session (1):"* ]]
	[[ "$output" == *"  - leaked-dep"* ]]
	[ -z "$(find "$TMPDIR" -maxdepth 1 -name 'pnix-manual-*' -print)" ]
}

@test "nested in-process audit begin/end (e.g. flow -> search) reports only once at outer end" {
	setup_stub_xbps_query
	printf 'pkg-old-1.0_1\n' >"$MANUAL_STATE_FILE"

	run bash -c '
		set -Eeuo pipefail
		source "$PNIX_ROOT/utils/common.sh"
		pnix_manual_audit_begin
		pnix_manual_audit_begin
		printf "inner-pkg-1.0_1\n" >>"$MANUAL_STATE_FILE"
		pnix_manual_audit_end
		printf "AFTER_INNER\n"
		printf "outer-pkg-1.0_1\n" >>"$MANUAL_STATE_FILE"
		pnix_manual_audit_end
	'

	[ "$status" -eq 0 ]
	local count
	count="$(printf '%s\n' "$output" | grep -c 'New manual packages added during this install session' || true)"
	[ "$count" -eq 1 ]
	# Report must appear AFTER AFTER_INNER, containing both inner-pkg and outer-pkg.
	local after_part="${output#*AFTER_INNER}"
	[[ "$after_part" == *"inner-pkg"* ]]
	[[ "$after_part" == *"outer-pkg"* ]]
	[ -z "$(find "$TMPDIR" -maxdepth 1 -name 'pnix-manual-*' -print)" ]
}
