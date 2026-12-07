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
}
