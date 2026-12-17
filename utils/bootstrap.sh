#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/bootstrap.sh - Shared frontend bootstrap helper.

[ -n "${_PNIX_BOOTSTRAP_LOADED:-}" ] && return 0
_PNIX_BOOTSTRAP_LOADED=1

# Bootstrap a frontend script: load detect.sh and common.sh, detect the host
# environment, and install the shared error trap.
pnix_bootstrap_frontend() {
  # shellcheck source=detect.sh
  . "${PNIX_ROOT}/utils/detect.sh"
  # shellcheck source=common.sh
  . "${PNIX_ROOT}/utils/common.sh"
  # shellcheck source=update.sh
  . "${PNIX_ROOT}/utils/update.sh"
  pnix_detect_env
  pnix_trap_errors
  if [ -z "${PNIX_CONFIG_FILE:-}" ] && declare -F pnix_config_file > /dev/null 2>&1; then
    local _cfg_file=""
    if _cfg_file="$(pnix_config_file 2> /dev/null)" && [ -n "$_cfg_file" ]; then
      export PNIX_CONFIG_FILE="$_cfg_file"
    fi
  fi
}

# Locate the pnix-core Go read-only binary.
# Resolution order: PNIX_CORE_BIN > ${PNIX_ROOT}/libexec/pnix-core > PATH.
pnix_core_bin() {
  if [ -n "${PNIX_CORE_BIN:-}" ]; then
    if [ -x "$PNIX_CORE_BIN" ]; then
      printf '%s\n' "$PNIX_CORE_BIN"
      return 0
    fi
    log_err_t msg.core_binary_missing "$PNIX_CORE_BIN"
    return 1
  fi
  if [ -n "${PNIX_ROOT:-}" ] && [ -x "${PNIX_ROOT}/libexec/pnix-core" ]; then
    printf '%s\n' "${PNIX_ROOT}/libexec/pnix-core"
    return 0
  fi
  local found
  if found="$(command -v pnix-core 2> /dev/null)" && [ -x "$found" ]; then
    printf '%s\n' "$found"
    return 0
  fi
  log_err_t msg.core_binary_missing "${PNIX_ROOT:-}/libexec/pnix-core"
  return 1
}
