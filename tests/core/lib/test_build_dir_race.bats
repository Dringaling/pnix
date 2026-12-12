#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Guard against the install/cleanup race: the test suite must never delete
# $TMPDIR/pnix-build-*, because a running pnix-install keeps its local
# repository there and xbps-install reports "not found in repository pool"
# when the directory disappears between indexing and installing.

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

make_conf() {
	local path="$1" name="${2:-myapp}"
	cat >"$path" <<EOF
NAME="$name"
VERSION="1.0"
DESC="test profile"
DEPS=""
TAGS="pnix"
EOF
}

@test "purge: leaves backend build dirs alone" {
	mkdir -p "$TMPDIR/pnix-build-live"
	pnix_test_purge_leftovers
	[ -d "$TMPDIR/pnix-build-live" ]
}

@test "purge: removes stale bats run dirs" {
	mkdir -p "$TMPDIR/bats-run-stale"
	touch -d "3 hours ago" "$TMPDIR/bats-run-stale"
	BATS_RUN_TMPDIR="$TMPDIR/bats-run-current" pnix_test_purge_leftovers
	[ ! -e "$TMPDIR/bats-run-stale" ]
}

@test "purge: keeps the current bats run dir" {
	mkdir -p "$TMPDIR/bats-run-current"
	BATS_RUN_TMPDIR="$TMPDIR/bats-run-current" pnix_test_purge_leftovers
	[ -d "$TMPDIR/bats-run-current" ]
}

@test "purge: removes reserved test sandboxes" {
	mkdir -p "$TMPDIR/pnix-tests-old"
	touch -d "3 hours ago" "$TMPDIR/pnix-tests-old"
	pnix_test_purge_leftovers
	[ ! -e "$TMPDIR/pnix-tests-old" ]
}

@test "purge: leaves unrelated paths alone" {
	mkdir -p "$TMPDIR/pnix-other" "$TMPDIR/unrelated"
	pnix_test_purge_leftovers
	[ -d "$TMPDIR/pnix-other" ]
	[ -d "$TMPDIR/unrelated" ]
}

@test "purge: is idempotent" {
	mkdir -p "$TMPDIR/pnix-build-live"
	pnix_test_purge_leftovers
	pnix_test_purge_leftovers
	[ -d "$TMPDIR/pnix-build-live" ]
}

@test "install: a purge during the build keeps the local repository" {
	local bin="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$bin"
	cat >"$bin/xbps-rindex" <<'EOF'
#!/usr/bin/env bash
pnix_test_purge_leftovers
exit 0
EOF
	cat >"$bin/xbps-install" <<'EOF'
#!/usr/bin/env bash
repo=""
for arg in "$@"; do
	case "$arg" in
		--repository=*) repo="${arg#--repository=}" ;;
	esac
done
if [ -n "$repo" ] && [ -d "$repo" ]; then
	printf 'present\n' >"$PNIX_REPO_PROBE"
else
	printf 'missing\n' >"$PNIX_REPO_PROBE"
fi
exit 0
EOF
	chmod +x "$bin/xbps-rindex" "$bin/xbps-install"
	export PATH="$bin:$PATH"
	export -f pnix_test_purge_leftovers
	export PNIX_REPO_PROBE="$BATS_TEST_TMPDIR/repo-probe"
	make_conf "$WORK/myapp.conf"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	[ "$(cat "$PNIX_REPO_PROBE")" = "present" ]
}

@test "cleanup: --dry-run lists but keeps backend build dirs" {
	mkdir -p "$PNIX_ROOT/tests"
	cp "$PNIX_TESTS_DIR/cleanup.sh" "$PNIX_ROOT/tests/cleanup.sh"
	mkdir -p "$TMPDIR/pnix-build-keep"
	run bash "$PNIX_ROOT/tests/cleanup.sh" --dry-run
	[ "$status" -eq 0 ]
	[[ "$output" == *"pnix-build-keep"* ]]
	[ -d "$TMPDIR/pnix-build-keep" ]
}

@test "cleanup: removes backend build dirs when run manually" {
	mkdir -p "$PNIX_ROOT/tests"
	cp "$PNIX_TESTS_DIR/cleanup.sh" "$PNIX_ROOT/tests/cleanup.sh"
	mkdir -p "$TMPDIR/pnix-build-old"
	run bash "$PNIX_ROOT/tests/cleanup.sh"
	[ "$status" -eq 0 ]
	[ ! -e "$TMPDIR/pnix-build-old" ]
}

@test "cleanup: help warns about running installs" {
	run bash "$PNIX_TESTS_DIR/cleanup.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"pnix-install"* ]]
	[[ "$output" == *"pnix-build-"* ]]
}
