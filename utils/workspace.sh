#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/workspace.sh - Per-user workspace directory and state/token bootstrap.

_pnix_workspace_distro_valid() {
  [[ "${1:-}" =~ ^[a-z0-9][a-z0-9._-]*$ ]]
}

_pnix_workspace_known_distro() {
  local name="${1:-}"
  if [ -n "${PNIX_DISTRO:-}" ] && [ "$name" = "$PNIX_DISTRO" ]; then
    return 0
  fi
  case "$name" in
    void | debian | ubuntu | mint | linuxmint | antix | arch | artix) return 0 ;;
  esac
  return 1
}

# Ensure XDG local overlay directories (including per-distro subdirectories) and
# per-distro state/ownership token exist. Safe and idempotent: never overwrites
# an existing token and respects PNIX_TOKEN and PNIX_WORKSPACE_READONLY=1.
# Usage: pnix_workspace_ensure [--best-effort] [--no-token]
pnix_workspace_ensure() {
  local best_effort=0 no_token=0 local_root distro d state_err
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --best-effort) best_effort=1 ;;
      --no-token) no_token=1 ;;
    esac
    shift
  done

  [ "${PNIX_WORKSPACE_READONLY:-0}" = "1" ] && return 0

  if [ "$(pnix_current_uid 2> /dev/null || id -u)" = "0" ] \
    && [ "${PNIX_ALLOW_ROOT:-0}" != "1" ]; then
    [ "$best_effort" -eq 1 ] && return 0
    return 1
  fi

  local_root="$(pnix_local_profiles_root 2> /dev/null || true)"
  [ -n "$local_root" ] || {
    [ "$best_effort" -eq 1 ] && return 0
    return 1
  }

  distro="${PNIX_DISTRO:-}"
  for d in \
    "${local_root}/profiles" \
    "${local_root}/cached_profiles" \
    "${local_root}/unused" \
    "${local_root}/backup"; do
    if ! mkdir -p "$d" 2> /dev/null; then
      [ "$best_effort" -eq 1 ] && return 0
      return 1
    fi
  done

  if _pnix_workspace_distro_valid "$distro"; then
    for d in \
      "${local_root}/profiles/${distro}" \
      "${local_root}/cached_profiles/${distro}" \
      "${local_root}/unused/${distro}" \
      "${local_root}/backup/${distro}"; do
      if ! mkdir -p "$d" 2> /dev/null; then
        [ "$best_effort" -eq 1 ] && return 0
        return 1
      fi
    done
  fi

  if [ "$no_token" -eq 0 ]; then
    if _pnix_workspace_distro_valid "$distro" || [ -n "${PNIX_STATE_FILE:-}" ]; then
      if [ "$best_effort" -eq 1 ]; then
        pnix_state_prepare > /dev/null 2>&1 || return 0
        pnix_token_ensure > /dev/null 2>&1 || return 0
      else
        pnix_state_prepare || return 1
        if ! pnix_token_ensure > /dev/null; then
          state_err="$(pnix_state_file 2> /dev/null || printf '%s' "${PNIX_STATE_DIR:-state}")"
          log_err_t msg.cannot_create_the_ownership_token_in "$state_err"
          return 1
        fi
      fi
    fi
  fi

  return 0
}

# Warn on stderr when a profile file or directory sits directly under
# local/{cached_profiles,profiles}/ without a <distro>/ parent directory.
pnix_workspace_warn_flat_dirs() {
  local distro="${PNIX_DISTRO:-}" local_root base entry name was_null=0
  [ "${PNIX_WORKSPACE_READONLY:-0}" = "1" ] && return 0
  _pnix_workspace_distro_valid "$distro" || return 0
  local_root="$(pnix_local_profiles_root 2> /dev/null || true)"
  [ -n "$local_root" ] || return 0

  shopt -q nullglob && was_null=1
  shopt -s nullglob
  for base in "${local_root}/cached_profiles" "${local_root}/profiles"; do
    [ -d "$base" ] || continue
    for entry in "$base"/*; do
      [ -e "$entry" ] || [ -L "$entry" ] || continue
      name="$(basename "$entry")"
      _pnix_workspace_known_distro "$name" && continue
      if { [ -f "$entry" ] && [[ "$name" == *.conf ]]; } \
        || { [ -d "$entry" ] && [ -f "${entry}/${name}.conf" ]; } \
        || [ -L "$entry" ]; then
        log_warn_t msg.workspace_flat_entry "$name" "$base" "${base}/${distro}/${name}" >&2
      fi
    done
  done
  [ "$was_null" -eq 1 ] || shopt -u nullglob
}
