#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Manual cleanup for pnix test artifacts.
#
# The test suite already cleans up after itself: every test runs in a sandbox
# under $BATS_TEST_TMPDIR, and backend build dirs follow $TMPDIR. Run this
# script only when no pnix-install is running: it also removes live
# $TMPDIR/pnix-build-* directories (the local repository of an install).
#
# Usage:
#   tests/cleanup.sh            # remove test artifacts
#   tests/cleanup.sh --dry-run  # show what would be removed
#   tests/cleanup.sh --all      # also remove tests/tmp and bats tempdirs
#
# Removes:
#   - $TMPDIR/pnix-build-*      (backend TMP_DIR leftovers)
#   - $TMPDIR/pnix-tests-*      (reserved test sandbox prefix)
#   - $TMPDIR/bats-run-*        (bats tempdirs from interrupted runs, --all)
#   - tests/tmp/                (local scratch dir, --all)
#   - stray .conf files in profiles/*, cached_profiles/*, unused/*
#     that were created by tests (identified by test markers).
#
# Safe: never touches files that don't match the test markers.

set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PNIX_ROOT="${PNIX_ROOT:-$ROOT}"
# shellcheck source=../utils/common.sh
. "${ROOT}/utils/common.sh"
pnix_trap_errors
PROFILES_ROOT="${PNIX_PROFILES_ROOT:-$ROOT}"

DRY_RUN=0
CLEAN_ALL=0
for arg in "$@"; do
  case "$arg" in
    -n | --dry-run) DRY_RUN=1 ;;
    -a | --all) CLEAN_ALL=1 ;;
    -h | --help)
      sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "Unknown argument: $arg" >&2
      exit 2
      ;;
  esac
done

removed=0
run() {
  if [ "$DRY_RUN" -eq 1 ]; then
    echo "[dry-run] $*"
  else
    "$@"
  fi
  removed=$((removed + 1))
}

# Collect active test session TMP_DIRs so cleanup never touches live sessions.
# Scan both the primary cache dir and the read-only-HOME fallback under $TMPDIR.
declare -a SESSIONS_DIRS=()
if [ -n "${PNIX_TEST_SESSIONS_DIR:-}" ]; then
  SESSIONS_DIRS=("$PNIX_TEST_SESSIONS_DIR")
else
  SESSIONS_DIRS=(
    "${XDG_CACHE_HOME:-$HOME/.cache}/pnix/test-sessions"
    "${TMPDIR:-/tmp}/pnix-test-sessions-$(id -u)"
  )
fi
declare -A ACTIVE_SESSION_DIRS=()

_cleanup_session_kv() {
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

_cleanup_session_alive() {
  local file="$1" pid proc_name start_time cur_name cur_start stat rest
  pid="$(_cleanup_session_kv "$file" PID || true)"
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  kill -0 "$pid" 2> /dev/null || return 1
  start_time="$(_cleanup_session_kv "$file" START_TIME || true)"
  if [ -n "$start_time" ] && [ -r "/proc/${pid}/stat" ]; then
    stat="$(< "/proc/${pid}/stat")"
    rest="${stat##*) }"
    cur_start="$(printf '%s\n' "$rest" | awk '{ print $20 }')"
    [ "$cur_start" = "$start_time" ] || return 1
  fi
  proc_name="$(_cleanup_session_kv "$file" PROC_NAME || true)"
  if [ -n "$proc_name" ] && [ -r "/proc/${pid}/comm" ]; then
    cur_name="$(tr -d '\n' < "/proc/${pid}/comm")"
    [ "$cur_name" = "$proc_name" ] || return 1
  fi
  return 0
}

for sdir in "${SESSIONS_DIRS[@]}"; do
  [ -d "$sdir" ] || continue
  for sf in "$sdir"/*.session; do
    [ -f "$sf" ] || continue
    stmp="$(_cleanup_session_kv "$sf" TMP_DIR || true)"
    if _cleanup_session_alive "$sf"; then
      [ -n "$stmp" ] && ACTIVE_SESSION_DIRS["$stmp"]=1
    elif [ "$DRY_RUN" -eq 0 ]; then
      rm -f "$sf" 2> /dev/null || true
    fi
  done
done

_cleanup_dir_used_by_live_bats() {
  local dir="$1" env_file
  [ -n "$dir" ] || return 1
  for env_file in /proc/[0-9]*/environ; do
    [ -r "$env_file" ] || continue
    if grep -qxF "BATS_RUN_TMPDIR=${dir}" < <(tr '\0' '\n' < "$env_file" 2> /dev/null); then
      return 0
    fi
  done
  return 1
}

# Fresh dirs may belong to a suite that has not registered its .session yet.
DEFAULT_STALE_AGE=7200
STALE_AGE="${PNIX_TEST_STALE_AGE:-$DEFAULT_STALE_AGE}"
[[ "$STALE_AGE" =~ ^[0-9]+$ ]] || STALE_AGE=$DEFAULT_STALE_AGE
_cleanup_dir_is_fresh() {
  local mtime
  mtime="$(stat -c %Y "$1" 2> /dev/null)" || return 1
  [ $(($(date +%s) - mtime)) -lt "$STALE_AGE" ]
}

# 1. Backend temp dirs and stale test sandboxes.
TMP_ROOT="${TMPDIR:-/tmp}"
for d in "$TMP_ROOT"/pnix-build-* "$TMP_ROOT"/pnix-tests-*; do
  [ -e "$d" ] || continue
  if [ -n "${ACTIVE_SESSION_DIRS[$d]:-}" ]; then
    continue
  fi
  case "$d" in
    */pnix-tests-*) _cleanup_dir_is_fresh "$d" && continue ;;
  esac
  run chmod -R u+w "$d"
  run rm -rf "$d"
done

# 2. Bats tempdirs (only if bats was interrupted and no active session owns it).
if [ "$CLEAN_ALL" -eq 1 ]; then
  for d in "$TMP_ROOT"/bats-run-*; do
    [ -e "$d" ] || continue
    if [ -n "${ACTIVE_SESSION_DIRS[$d]:-}" ]; then
      continue
    fi
    _cleanup_dir_is_fresh "$d" && continue
    if _cleanup_dir_used_by_live_bats "$d"; then
      continue
    fi
    run chmod -R u+w "$d"
    run rm -rf "$d"
  done
fi

# 3. Local scratch dir.
if [ "$CLEAN_ALL" -eq 1 ] && [ -d "$ROOT/tests/tmp" ]; then
  run rm -rf "$ROOT/tests/tmp"
fi

# 4. Stray test .conf files across all distros.
#    Tests use DESC="test profile" or DESC=test, and NAME=work / pnix-work.
#    The optional (meta-|pnix-) group also cleans artifacts from older runs.
is_test_conf() {
  local f="$1"
  # Tolerate optional quotes, trailing whitespace, and CRLF line endings.
  grep -qE '^DESC="?test( profile)?"?[[:space:]]*$' "$f" 2> /dev/null && return 0
  grep -qE '^NAME="?((meta|pnix)-)?work"?[[:space:]]*$' "$f" 2> /dev/null && return 0
  return 1
}

for base in profiles cached_profiles unused; do
  for dir in "$PROFILES_ROOT/$base"/*/; do
    [ -d "$dir" ] || continue
    for f in "$dir"*.conf; do
      [ -e "$f" ] || continue
      # Skip symlinks pointing outside the repo (user-owned).
      if [ -L "$f" ]; then
        target="$(readlink -f "$f" 2> /dev/null || true)"
        case "$target" in
          "$ROOT"/*) ;;
          *) continue ;;
        esac
      fi
      if is_test_conf "$f"; then
        run rm -f "$f"
      fi
    done
  done
done

if [ "$DRY_RUN" -eq 1 ]; then
  echo "[dry-run] $removed item(s) would be removed"
else
  echo "[INFO] cleanup complete ($removed item(s) removed)"
fi
