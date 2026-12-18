#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/manual-audit.sh - Backend-neutral manual package snapshot/diff and
# end-of-install-session audit helpers.

# Capture sorted, deduplicated manually-installed package names into <out_file>.
# Delegates to drivers/<backend>/<backend>ix-query.sh --manual (100% backend-neutral).
# Usage: pnix_manual_snapshot <out_file>
pnix_manual_snapshot() {
  local out_file="${1:-}" driver tmp
  [ -n "$out_file" ] || return 1
  [ -n "${PNIX_ROOT:-}" ] && [ -n "${PNIX_BACKEND:-}" ] || return 1
  driver="${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-query.sh"
  [ -x "$driver" ] || return 1
  tmp="$(mktemp "${TMPDIR:-/tmp}/pnix-manual-snap.XXXXXX")" || return 1
  if ! "$driver" --manual 2> /dev/null > "$tmp"; then
    rm -f -- "$tmp"
    return 1
  fi
  if ! awk 'NF' "$tmp" | LC_ALL=C sort -u > "$out_file"; then
    rm -f -- "$tmp"
    return 1
  fi
  rm -f -- "$tmp"
  return 0
}

# Print newly added manual package names (after - before), one per line.
# When <after_file> is omitted, captures a temporary snapshot and cleans it up.
# Usage: pnix_manual_diff <before_file> [after_file]
pnix_manual_diff() {
  local before_file="${1:-}" after_file="${2:-}" tmp_after="" rc=0
  [ -n "$before_file" ] && [ -f "$before_file" ] || return 1
  if [ -z "$after_file" ]; then
    tmp_after="$(mktemp "${TMPDIR:-/tmp}/pnix-manual-after.XXXXXX")" || return 1
    if ! pnix_manual_snapshot "$tmp_after"; then
      rm -f -- "$tmp_after"
      return 1
    fi
    after_file="$tmp_after"
  elif [ ! -f "$after_file" ]; then
    return 1
  fi
  LC_ALL=C comm -13 <(LC_ALL=C sort -u -- "$before_file") <(LC_ALL=C sort -u -- "$after_file") || rc=$?
  [ -n "$tmp_after" ] && rm -f -- "$tmp_after"
  return "$rc"
}

# Chain pnix_manual_audit_end --force onto any existing EXIT trap without
# clobbering the caller's cleanup handler.
_pnix_manual_audit_install_exit_trap() {
  local existing="" cmd=""
  existing="$(trap -p EXIT 2> /dev/null || true)"
  if [ -n "$existing" ]; then
    cmd="${existing#trap -- \'}"
    cmd="${cmd%\' EXIT}"
    cmd="${cmd//\'\\\'\'/\'}"
    case "$cmd" in
      *pnix_manual_audit_end*) return 0 ;;
    esac
    # shellcheck disable=SC2064
    trap "pnix_manual_audit_end --force; ${cmd}" EXIT
  else
    trap 'pnix_manual_audit_end --force' EXIT
  fi
}

# Begin an outermost manual-package audit session.
# - No-op on --dry-run (flag or PNIX_DRY_RUN=1/true).
# - Nested in-process calls increment depth; child processes inheriting
#   PNIX_MANUAL_AUDIT_FILE are pure no-ops.
# Usage: pnix_manual_audit_begin [flags...]
pnix_manual_audit_begin() {
  local arg tmp
  case "${PNIX_DRY_RUN:-0}" in
    1 | true) return 0 ;;
  esac
  for arg in "$@"; do
    [ "$arg" = "--dry-run" ] && return 0
  done

  if [ "${_PNIX_MANUAL_AUDIT_OWNER:-0}" = "1" ]; then
    _PNIX_MANUAL_AUDIT_DEPTH=$((${_PNIX_MANUAL_AUDIT_DEPTH:-1} + 1))
    return 0
  fi
  if [ -n "${PNIX_MANUAL_AUDIT_FILE:-}" ]; then
    return 0
  fi

  tmp="$(mktemp "${TMPDIR:-/tmp}/pnix-manual-before.XXXXXX")" || return 0
  if ! pnix_manual_snapshot "$tmp"; then
    rm -f -- "$tmp"
    return 0
  fi
  export PNIX_MANUAL_AUDIT_FILE="$tmp"
  _PNIX_MANUAL_AUDIT_OWNER=1
  _PNIX_MANUAL_AUDIT_DEPTH=1
  _pnix_manual_audit_install_exit_trap
  return 0
}

# Finish the manual-package audit session (owner only), print newly added
# manual packages if any, and always clean up the tmpfs snapshot file.
# Usage: pnix_manual_audit_end [--force]
pnix_manual_audit_end() {
  local force=0 before_file="" added="" count=0 pkg=""
  [ "${1:-}" = "--force" ] && force=1
  [ "${_PNIX_MANUAL_AUDIT_OWNER:-0}" = "1" ] || return 0

  if [ "$force" -eq 0 ] && [ "${_PNIX_MANUAL_AUDIT_DEPTH:-1}" -gt 1 ]; then
    _PNIX_MANUAL_AUDIT_DEPTH=$((_PNIX_MANUAL_AUDIT_DEPTH - 1))
    return 0
  fi

  before_file="${PNIX_MANUAL_AUDIT_FILE:-}"
  unset PNIX_MANUAL_AUDIT_FILE _PNIX_MANUAL_AUDIT_OWNER _PNIX_MANUAL_AUDIT_DEPTH

  if [ -n "$before_file" ] && [ -f "$before_file" ]; then
    added="$(pnix_manual_diff "$before_file" 2> /dev/null || true)"
    rm -f -- "$before_file"
    if [ -n "$added" ]; then
      count="$(printf '%s\n' "$added" | awk 'NF { c++ } END { print c + 0 }')"
      if [ "$count" -gt 0 ]; then
        log_info_t msg.manual_audit_header "$count"
        while IFS= read -r pkg; do
          [ -n "$pkg" ] || continue
          printf '  - %s\n' "$pkg"
        done <<< "$added"
      fi
    fi
  fi
  return 0
}
