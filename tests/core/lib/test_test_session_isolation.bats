#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Tests for test session isolation (Module 155).

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export ISO_TMP="$BATS_TEST_TMPDIR/iso_tmp"
	export ISO_SESSIONS="$BATS_TEST_TMPDIR/iso_sessions"
	mkdir -p "$ISO_TMP" "$ISO_SESSIONS"
	BG_PIDS=()
}

teardown() {
	local p
	for p in "${BG_PIDS[@]:-}"; do
		[ -n "$p" ] && kill "$p" 2>/dev/null || true
	done
	pnix_test_assert_clean_repo
}

@test "session isolation: register writes metadata and unregister removes it" {
	PNIX_TEST_SESSIONS_DIR="$ISO_SESSIONS" \
		BATS_RUN_TMPDIR="$ISO_TMP/bats-run-self" \
		PNIX_TEST_SESSION_ID="self-session" \
		pnix_test_session_register

	local sfile="$ISO_SESSIONS/self-session.session"
	[ -f "$sfile" ]
	grep -q '^SESSION_ID=self-session$' "$sfile"
	grep -q "^PID=$$\$" "$sfile"
	grep -q '^TMP_DIR=.*bats-run-self$' "$sfile"

	PNIX_TEST_SESSIONS_DIR="$ISO_SESSIONS" \
		PNIX_TEST_SESSION_ID="self-session" \
		pnix_test_session_unregister
	[ ! -f "$sfile" ]
}

@test "session isolation: purge_leftovers and cleanup.sh skip live session" {
	local other_dir="$ISO_TMP/bats-run-live"
	mkdir -p "$other_dir"
	sleep 30 </dev/null >/dev/null 2>&1 3>&- &
	local live_pid=$!
	BG_PIDS+=("$live_pid")

	local comm start_time
	comm="$(_pnix_proc_comm "$live_pid")"
	start_time="$(_pnix_proc_start_time "$live_pid")"
	cat >"$ISO_SESSIONS/live-sess.session" <<EOF
SESSION_ID=live-sess
PID=${live_pid}
PROC_NAME=${comm}
START_TIME=${start_time}
TMP_DIR=${other_dir}
CREATED_AT=1700000000
EOF

	TMPDIR="$ISO_TMP" PNIX_TEST_SESSIONS_DIR="$ISO_SESSIONS" \
		BATS_RUN_TMPDIR="$ISO_TMP/bats-run-current" \
		PNIX_TEST_SESSION_ID="current-sess" \
		pnix_test_purge_leftovers

	[ -d "$other_dir" ]
	[ -f "$ISO_SESSIONS/live-sess.session" ]

	TMPDIR="$ISO_TMP" PNIX_TEST_SESSIONS_DIR="$ISO_SESSIONS" \
		run "$REAL_ROOT/tests/cleanup.sh" --all
	[ "$status" -eq 0 ]
	[ -d "$other_dir" ]
	[ -f "$ISO_SESSIONS/live-sess.session" ]
}

@test "session isolation: purge_leftovers cleans dead session including sealed 0500/0400 files" {
	local dead_dir="$ISO_TMP/bats-run-dead"
	mkdir -p "$dead_dir/sealed"
	echo "data" >"$dead_dir/sealed/file"
	chmod 0400 "$dead_dir/sealed/file"
	chmod 0500 "$dead_dir/sealed"

	cat >"$ISO_SESSIONS/dead-sess.session" <<EOF
SESSION_ID=dead-sess
PID=99999999
PROC_NAME=bats
START_TIME=12345
TMP_DIR=${dead_dir}
CREATED_AT=1700000000
EOF

	TMPDIR="$ISO_TMP" PNIX_TEST_SESSIONS_DIR="$ISO_SESSIONS" \
		BATS_RUN_TMPDIR="$ISO_TMP/bats-run-current" \
		PNIX_TEST_SESSION_ID="current-sess" \
		pnix_test_purge_leftovers

	[ ! -d "$dead_dir" ]
	[ ! -f "$ISO_SESSIONS/dead-sess.session" ]
}

@test "session isolation: purge_leftovers cleans session on PID reuse (wrong START_TIME/PROC_NAME)" {
	local reused_dir="$ISO_TMP/bats-run-reused"
	mkdir -p "$reused_dir"
	sleep 30 </dev/null >/dev/null 2>&1 3>&- &
	local reused_pid=$!
	BG_PIDS+=("$reused_pid")

	cat >"$ISO_SESSIONS/reused-sess.session" <<EOF
SESSION_ID=reused-sess
PID=${reused_pid}
PROC_NAME=nonexistent-old-proc
START_TIME=1
TMP_DIR=${reused_dir}
CREATED_AT=1700000000
EOF

	TMPDIR="$ISO_TMP" PNIX_TEST_SESSIONS_DIR="$ISO_SESSIONS" \
		BATS_RUN_TMPDIR="$ISO_TMP/bats-run-current" \
		PNIX_TEST_SESSION_ID="current-sess" \
		pnix_test_purge_leftovers

	[ ! -d "$reused_dir" ]
	[ ! -f "$ISO_SESSIONS/reused-sess.session" ]
}

@test "session isolation: dead session sharing TMP_DIR with live session preserves TMP_DIR" {
	local shared_dir="$ISO_TMP/bats-run-shared"
	mkdir -p "$shared_dir"
	sleep 30 </dev/null >/dev/null 2>&1 3>&- &
	local live_pid=$!
	BG_PIDS+=("$live_pid")

	local comm start_time
	comm="$(_pnix_proc_comm "$live_pid")"
	start_time="$(_pnix_proc_start_time "$live_pid")"
	cat >"$ISO_SESSIONS/live-shared.session" <<EOF
SESSION_ID=live-shared
PID=${live_pid}
PROC_NAME=${comm}
START_TIME=${start_time}
TMP_DIR=${shared_dir}
CREATED_AT=1700000000
EOF
	cat >"$ISO_SESSIONS/dead-shared.session" <<EOF
SESSION_ID=dead-shared
PID=99999999
PROC_NAME=bats
START_TIME=12345
TMP_DIR=${shared_dir}
CREATED_AT=1700000000
EOF

	TMPDIR="$ISO_TMP" PNIX_TEST_SESSIONS_DIR="$ISO_SESSIONS" \
		BATS_RUN_TMPDIR="$ISO_TMP/bats-run-current" \
		PNIX_TEST_SESSION_ID="current-sess" \
		pnix_test_purge_leftovers

	[ -d "$shared_dir" ]
	[ -f "$ISO_SESSIONS/live-shared.session" ]
	[ ! -f "$ISO_SESSIONS/dead-shared.session" ]
}

# --- Module 155 (phase 2): grace period for unregistered, freshly created dirs ---

@test "session isolation: purge_leftovers keeps fresh unregistered bats-run dir (suite-start race)" {
	# A suite creates bats-run-X before its first file registers a .session and
	# without any process we can detect; a concurrent/orphaned purge must not delete it.
	local fresh_dir="$ISO_TMP/bats-run-fresh"
	mkdir -p "$fresh_dir"
	echo "1" >"$fresh_dir/test_list_file.txt"

	TMPDIR="$ISO_TMP" PNIX_TEST_SESSIONS_DIR="$ISO_SESSIONS" \
		BATS_RUN_TMPDIR="$ISO_TMP/bats-run-current" \
		PNIX_TEST_SESSION_ID="current-sess" \
		pnix_test_purge_leftovers

	[ -d "$fresh_dir" ]
	[ -f "$fresh_dir/test_list_file.txt" ]
}

@test "session isolation: purge_leftovers still removes old unregistered bats-run dir" {
	local old_dir="$ISO_TMP/bats-run-old"
	mkdir -p "$old_dir"
	touch -d '3 hours ago' "$old_dir"

	TMPDIR="$ISO_TMP" PNIX_TEST_SESSIONS_DIR="$ISO_SESSIONS" \
		BATS_RUN_TMPDIR="$ISO_TMP/bats-run-current" \
		PNIX_TEST_SESSION_ID="current-sess" \
		pnix_test_purge_leftovers

	[ ! -d "$old_dir" ]
}

@test "session isolation: cleanup.sh --all keeps fresh unregistered bats-run dir" {
	local fresh_dir="$ISO_TMP/bats-run-fresh2"
	mkdir -p "$fresh_dir"

	TMPDIR="$ISO_TMP" PNIX_TEST_SESSIONS_DIR="$ISO_SESSIONS" \
		run "$REAL_ROOT/tests/cleanup.sh" --all
	[ "$status" -eq 0 ]
	[ -d "$fresh_dir" ]
}

@test "session isolation: purge_leftovers keeps fresh pnix-tests dir of an unregistered suite" {
	local fresh_dir="$ISO_TMP/pnix-tests-fresh"
	mkdir -p "$fresh_dir"

	TMPDIR="$ISO_TMP" PNIX_TEST_SESSIONS_DIR="$ISO_SESSIONS" \
		BATS_RUN_TMPDIR="$ISO_TMP/bats-run-current" \
		PNIX_TEST_SESSION_ID="current-sess" \
		pnix_test_purge_leftovers

	[ -d "$fresh_dir" ]
}

@test "session isolation: read-only XDG_CACHE_HOME falls back to per-user TMPDIR sessions dir" {
	local ro_cache="$BATS_TEST_TMPDIR/ro-cache"
	mkdir -p "$ro_cache"
	chmod 0500 "$ro_cache"

	local expected_dir="$ISO_TMP/pnix-test-sessions-$(id -u)"
	local sfile="$expected_dir/ro-sess.session"

	(
		unset PNIX_TEST_SESSIONS_DIR
		export XDG_CACHE_HOME="$ro_cache"
		export TMPDIR="$ISO_TMP"
		export BATS_RUN_TMPDIR="$ISO_TMP/bats-run-ro"
		export PNIX_TEST_SESSION_ID="ro-sess"
		pnix_test_session_register
		[ -f "$sfile" ]
		grep -q '^TMP_DIR=.*bats-run-ro$' "$sfile"
		pnix_test_session_unregister
		[ ! -f "$sfile" ]
	)
	local rc=$?
	chmod 0700 "$ro_cache"
	[ "$rc" -eq 0 ]
}

@test "session isolation: dead session never deletes TMP_DIR still used by a live bats process" {
	local live_bats_dir="$ISO_TMP/bats-run-live-worker"
	mkdir -p "$live_bats_dir"
	BATS_RUN_TMPDIR="$live_bats_dir" sleep 30 </dev/null >/dev/null 2>&1 3>&- &
	local live_pid=$!
	BG_PIDS+=("$live_pid")

	cat >"$ISO_SESSIONS/dead-worker.session" <<EOF
SESSION_ID=dead-worker
PID=99999999
PROC_NAME=bash
START_TIME=12345
TMP_DIR=${live_bats_dir}
CREATED_AT=1700000000
EOF

	TMPDIR="$ISO_TMP" PNIX_TEST_SESSIONS_DIR="$ISO_SESSIONS" \
		BATS_RUN_TMPDIR="$ISO_TMP/bats-run-other" \
		PNIX_TEST_SESSION_ID="other-sess" \
		pnix_test_purge_leftovers

	[ -d "$live_bats_dir" ]
	[ ! -f "$ISO_SESSIONS/dead-worker.session" ]
}

@test "session isolation: pnix_test_setup isolates PNIX_TEST_SESSIONS_DIR inside BATS_TEST_TMPDIR" {
	[[ "$PNIX_TEST_SESSIONS_DIR" == "$BATS_TEST_TMPDIR/"* ]]
}
