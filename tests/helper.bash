#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Shared BATS helpers for the pnix test suite.
#
# Every test runs inside a throw-away sandbox under $BATS_TEST_TMPDIR, which
# bats creates and removes itself, so the suite only writes in /tmp.
# Leftovers owned by the suite (stale bats tempdirs) are purged once per run
# from setup_file(); tests/cleanup.sh stays available as the manual tool for
# the rest. Backend build dirs are user state: a live pnix-install keeps its
# local repository there, so the suite must never purge $TMPDIR/pnix-build-*.

# Reverse helper location resolution (follows symlinked tests/<subdir>/helper.bash).
_pnix_tests_self="${BASH_SOURCE[0]}"
while [ -L "$_pnix_tests_self" ]; do
  _pnix_tests_dir="$(cd -P "$(dirname "$_pnix_tests_self")" > /dev/null 2>&1 && pwd)"
  _pnix_tests_self="$(readlink "$_pnix_tests_self")"
  [[ $_pnix_tests_self != /* ]] && _pnix_tests_self="${_pnix_tests_dir}/${_pnix_tests_self}"
done
PNIX_TESTS_DIR="$(cd -P "$(dirname "$_pnix_tests_self")" > /dev/null 2>&1 && pwd)"
export PNIX_TESTS_DIR
unset _pnix_tests_self _pnix_tests_dir

# Directory holding active test-session metadata files.
# Falls back to a per-user directory under $TMPDIR when $HOME/.cache is
# read-only (e.g. sandboxed or CI environments).
_pnix_test_sessions_dir() {
  if [ -n "${PNIX_TEST_SESSIONS_DIR:-}" ]; then
    printf '%s\n' "$PNIX_TEST_SESSIONS_DIR"
    return 0
  fi
  local primary="${XDG_CACHE_HOME:-$HOME/.cache}/pnix/test-sessions"
  if { [ -d "$primary" ] && [ -w "$primary" ]; } || mkdir -p "$primary" 2> /dev/null; then
    printf '%s\n' "$primary"
    return 0
  fi
  printf '%s\n' "${TMPDIR:-/tmp}/pnix-test-sessions-$(id -u)"
}

# Read a KEY=VALUE field from a .session file without sourcing it.
_pnix_session_kv() {
  local file="$1" key="$2" line
  [ -r "$file" ] || return 1
  while IFS= read -r line; do
    case "$line" in
      "${key}="*)
        printf '%s\n' "${line#"${key}="}"
        return 0
        ;;
    esac
  done < "$file"
  return 1
}

# Process start time (field 22 of /proc/<pid>/stat) to guard against PID reuse.
_pnix_proc_start_time() {
  local pid="$1" stat rest
  [ -r "/proc/${pid}/stat" ] || return 1
  stat="$(< "/proc/${pid}/stat")" || return 1
  rest="${stat##*) }"
  printf '%s\n' "$rest" | awk '{ print $20 }'
}

# Process command name for PID identity verification.
_pnix_proc_comm() {
  local pid="$1"
  if [ -r "/proc/${pid}/comm" ]; then
    tr -d '\n' < "/proc/${pid}/comm"
    printf '\n'
    return 0
  fi
  ps -p "$pid" -o comm= 2> /dev/null | head -n 1 | tr -d '[:space:]'
}

# Return 0 when the session recorded in <file> is still running.
_pnix_session_is_alive() {
  local file="$1" pid proc_name start_time cur_name cur_start
  pid="$(_pnix_session_kv "$file" PID || true)"
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  kill -0 "$pid" 2> /dev/null || return 1
  start_time="$(_pnix_session_kv "$file" START_TIME || true)"
  if [ -n "$start_time" ]; then
    cur_start="$(_pnix_proc_start_time "$pid" 2> /dev/null || true)"
    [ -n "$cur_start" ] && [ "$cur_start" = "$start_time" ] || return 1
  fi
  proc_name="$(_pnix_session_kv "$file" PROC_NAME || true)"
  if [ -n "$proc_name" ]; then
    cur_name="$(_pnix_proc_comm "$pid" 2> /dev/null || true)"
    [ -n "$cur_name" ] && [ "$cur_name" = "$proc_name" ] || return 1
  fi
  return 0
}

# Return 0 when <dir> is older than PNIX_TEST_STALE_AGE seconds (default 7200).
# Freshly created directories may belong to a suite that has not registered its
# .session yet, so they are never treated as stale.
_pnix_dir_is_stale() {
  local dir="$1" default_age=7200 age mtime now
  age="${PNIX_TEST_STALE_AGE:-$default_age}"
  [[ "$age" =~ ^[0-9]+$ ]] || age="$default_age"
  mtime="$(stat -c %Y "$dir" 2> /dev/null)" || return 1
  now="$(date +%s)"
  [ $((now - mtime)) -ge "$age" ]
}

# Return 0 if any live process references <dir> as BATS_RUN_TMPDIR in /proc.
_pnix_dir_used_by_live_bats() {
  local dir="$1" env_file
  [ -n "$dir" ] || return 1
  for env_file in /proc/[0-9]*/environ; do
    [ -r "$env_file" ] || continue
    if tr '\0' '\n' < "$env_file" 2> /dev/null | grep -qxF "BATS_RUN_TMPDIR=${dir}"; then
      return 0
    fi
  done
  return 1
}

# Register the current test session so other sessions will not purge its temp dir.
pnix_test_session_register() {
  local sdir sid pid proc_name start_time tmp_dir sfile tmp
  sdir="$(_pnix_test_sessions_dir)"
  mkdir -p "$sdir" 2> /dev/null || return 0
  pid="${PNIX_TEST_SESSION_PID:-$$}"
  sid="${PNIX_TEST_SESSION_ID:-$(basename "${BATS_RUN_TMPDIR:-pnix-$$}")-${pid}}"
  export PNIX_TEST_SESSION_ID="$sid"
  proc_name="$(_pnix_proc_comm "$pid" 2> /dev/null || true)"
  start_time="$(_pnix_proc_start_time "$pid" 2> /dev/null || true)"
  tmp_dir="${BATS_RUN_TMPDIR:-}"
  sfile="${sdir}/${sid}.session"
  tmp="${sfile}.$$"
  {
    printf 'SESSION_ID=%s\n' "$sid"
    printf 'PID=%s\n' "$pid"
    printf 'PROC_NAME=%s\n' "$proc_name"
    printf 'START_TIME=%s\n' "$start_time"
    printf 'TMP_DIR=%s\n' "$tmp_dir"
    printf 'CREATED_AT=%s\n' "$(date +%s)"
  } > "$tmp" 2> /dev/null && mv -f "$tmp" "$sfile" 2> /dev/null || rm -f "$tmp" 2> /dev/null || true
}

# Unregister the current test session on clean file teardown.
pnix_test_session_unregister() {
  local sdir sid
  [ -n "${PNIX_TEST_SESSION_ID:-}" ] || return 0
  sdir="$(_pnix_test_sessions_dir)"
  sid="$PNIX_TEST_SESSION_ID"
  rm -f "${sdir}/${sid}.session" 2> /dev/null || true
}

teardown_file() {
  pnix_test_session_unregister
}

# Remove artifacts left behind by dead/interrupted runs while protecting active
# test sessions recorded in ~/.cache/pnix/test-sessions/.
pnix_test_purge_leftovers() {
  local root="${TMPDIR:-/tmp}" sdir dir sfile sid stmp
  local -A live_dirs=()
  local -a stale_dirs=()

  pnix_test_session_register
  sdir="$(_pnix_test_sessions_dir)"
  [ -n "${BATS_RUN_TMPDIR:-}" ] && live_dirs["$BATS_RUN_TMPDIR"]=1

  if [ -d "$sdir" ]; then
    for sfile in "$sdir"/*.session; do
      [ -f "$sfile" ] || continue
      sid="$(_pnix_session_kv "$sfile" SESSION_ID || true)"
      stmp="$(_pnix_session_kv "$sfile" TMP_DIR || true)"
      if [ "$sid" = "${PNIX_TEST_SESSION_ID:-}" ]; then
        [ -n "$stmp" ] && live_dirs["$stmp"]=1
        continue
      fi
      if _pnix_session_is_alive "$sfile"; then
        [ -n "$stmp" ] && live_dirs["$stmp"]=1
      else
        [ -n "$stmp" ] && stale_dirs+=("$stmp")
        rm -f "$sfile" 2> /dev/null || true
      fi
    done
  fi

  for dir in "${stale_dirs[@]}"; do
    [ -n "$dir" ] && [ -d "$dir" ] || continue
    [ -z "${live_dirs[$dir]:-}" ] || continue
    if _pnix_dir_used_by_live_bats "$dir"; then
      continue
    fi
    chmod -R u+w "$dir" 2> /dev/null || true
    rm -rf "$dir" 2> /dev/null || true
  done

  for dir in "${root}"/pnix-tests-* "${root}"/bats-run-*; do
    [ -d "$dir" ] || continue
    [ -z "${live_dirs[$dir]:-}" ] || continue
    _pnix_dir_is_stale "$dir" || continue
    if _pnix_dir_used_by_live_bats "$dir"; then
      continue
    fi
    chmod -R u+w "$dir" 2> /dev/null || true
    rm -rf "$dir" 2> /dev/null || true
  done
}

# Resolve the pnix-profiles repository next to (or inside) the cores checkout.
pnix_test_profiles_root() {
  local cand
  if [ -n "${PNIX_PROFILES_ROOT:-}" ]; then
    printf '%s\n' "$PNIX_PROFILES_ROOT"
    return 0
  fi
  for cand in "$REAL_ROOT" "$REAL_ROOT/pnix-profiles" "$REAL_ROOT/../pnix-profiles"; do
    if [ -d "$cand/profiles" ] || [ -d "$cand/cached_profiles" ] || [ -d "$cand/templates" ]; then
      (cd "$cand" && pwd -P)
      return 0
    fi
  done
  printf '%s\n' "$REAL_ROOT"
}

# Record the repository state so teardown() can prove tests never write to it.
pnix_test_snapshot_repo() {
  REAL_ROOT="$(cd -P "$PNIX_TESTS_DIR/.." && pwd)"
  export REAL_ROOT
  PROFILES_ROOT="$(pnix_test_profiles_root)"
  export PROFILES_ROOT
  git -C "$PROFILES_ROOT" status --porcelain -- profiles cached_profiles unused templates \
    > "$BATS_FILE_TMPDIR/repo.snapshot" 2> /dev/null || true
}

# Create the per-test sandbox and point pnix at it.
pnix_test_setup() {
  REAL_ROOT="${REAL_ROOT:-$(cd -P "$PNIX_TESTS_DIR/.." && pwd)}"
  export REAL_ROOT
  PROFILES_ROOT="$(pnix_test_profiles_root)"
  export PROFILES_ROOT
  unset PNIX_PROFILES_ROOT
  export PNIX_ROOT="$BATS_TEST_TMPDIR/pnix"
  # State, config and local profiles live under XDG dirs; tests that exercise
  # the real XDG defaults unset these overrides. Keeping them inside the
  # sandbox prevents legacy tests from touching $HOME.
  export PNIX_STATE_DIR="$BATS_TEST_TMPDIR/pnix-state"
  export PNIX_STATE_FILE="$PNIX_ROOT/.pnix.state"
  export PNIX_CONFIG_FILE="$PNIX_ROOT/.pnix.local.config"
  export PNIX_LOCAL_PROFILES_ROOT="$PNIX_ROOT/local"
  export PNIX_PKG_META_DIR="$BATS_TEST_TMPDIR/pkg-meta"
  # Backend build dirs follow TMPDIR, so keep them inside the sandbox.
  export TMPDIR="$BATS_TEST_TMPDIR/tmp"
  # Keep per-test session registry calls inside the sandbox so unit tests that
  # exercise pnix_test_purge_leftovers never touch the parent suite's sessions.
  export PNIX_TEST_SESSIONS_DIR="$BATS_TEST_TMPDIR/test-sessions"
  mkdir -p "$PNIX_ROOT" "$TMPDIR"
  cp -a "$REAL_ROOT/bin" "$REAL_ROOT/utils" "$REAL_ROOT/drivers" "$PNIX_ROOT/"
  for _readme in "$REAL_ROOT"/README*.md; do
    [ -f "$_readme" ] && cp -a "$_readme" "$PNIX_ROOT/"
  done
  if [ -d "$REAL_ROOT/libexec" ]; then
    cp -a "$REAL_ROOT/libexec" "$PNIX_ROOT/"
  fi
  if [ -d "$REAL_ROOT/scripts" ]; then
    cp -a "$REAL_ROOT/scripts" "$PNIX_ROOT/"
  fi
  if [ -d "$REAL_ROOT/lang" ]; then
    cp -a "$REAL_ROOT/lang" "$PNIX_ROOT/"
  fi
  for _cfg in views.tsv .pnix.config; do
    [ -f "$REAL_ROOT/$_cfg" ] && cp -a "$REAL_ROOT/$_cfg" "$PNIX_ROOT/"
  done
  if [ -d "$PROFILES_ROOT/templates" ]; then
    cp -a "$PROFILES_ROOT/templates" "$PNIX_ROOT/"
  fi
  mkdir -p "$PNIX_ROOT/local/profiles/void" \
    "$PNIX_ROOT/local/cached_profiles/void" \
    "$PNIX_ROOT/local/unused/void"
  # Compatibility aliases for tests written against the old layout. Production
  # code only reads local/; the aliases keep the test suite focused on behavior.
  ln -sfn local/profiles "$PNIX_ROOT/profiles"
  ln -sfn local/cached_profiles "$PNIX_ROOT/cached_profiles"
  ln -sfn local/unused "$PNIX_ROOT/unused"
  export PATH="$PNIX_TESTS_DIR/mocks:$PATH"
  # Ensure mocks are executable regardless of repo file modes.
  chmod +x "$PNIX_TESTS_DIR"/mocks/* 2> /dev/null || true
  export PNIX_FORCE_DISTRO=void
  export PNIX_FORCE_BACKEND=xbps
  export PNIX_NO_PROMPT=1
  export PNIX_SELF_UPDATE_CHECK=0
  export PNIX_INDEX_CACHE_DIR="$BATS_TEST_TMPDIR/index"
  export PNIX_GC_BIN="$PNIX_TESTS_DIR/mocks/pnix-gc"
  # Deterministic identity: token prefixes every package name, epoch goes into
  # the version. Tests that exercise token creation must unset PNIX_TOKEN.
  export PNIX_TOKEN=deadbeef00
  export PNIX_BUILD_EPOCH=1700000000
  # Source builds: keep the xbps-src workspace inside the sandbox and never warn
  # about disk space during tests.
  export PNIX_SRC_DIR="$BATS_TEST_TMPDIR/src"
  export PNIX_SRC_MIN_FREE_MB=0
  # Mocks rely on these; bats does not export them to child processes.
  export BATS_TEST_TMPDIR
  export BATS_TEST_DIRNAME
  export WORK="$BATS_TEST_TMPDIR/work"
  mkdir -p "$WORK"
  cd "$WORK" || return 1
}

# Fail when a test leaves files behind in the repository.
pnix_test_assert_clean_repo() {
  local current
  # Unseal read-only snapshots inside the test sandbox so BATS teardown can
  # remove $BATS_TEST_TMPDIR without Permission denied errors.
  if [ -n "${BATS_TEST_TMPDIR:-}" ] && [ -d "$BATS_TEST_TMPDIR" ]; then
    chmod -R u+w "$BATS_TEST_TMPDIR" 2> /dev/null || true
  fi
  current="$(mktemp)"
  git -C "$PROFILES_ROOT" status --porcelain -- profiles cached_profiles unused templates \
    > "$current" 2> /dev/null || true
  if ! diff -u "$BATS_FILE_TMPDIR/repo.snapshot" "$current"; then
    rm -f "$current"
    echo "tests wrote into the repository; use the sandbox at \$PNIX_ROOT instead" >&2
    return 1
  fi
  rm -f "$current"
}
