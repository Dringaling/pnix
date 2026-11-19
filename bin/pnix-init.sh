#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

# ------------------------------------------------------------------------------
# 1. LOCATE PROJECT ROOT (resolve symlinks)
# ------------------------------------------------------------------------------
SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
  DIR="$(cd -P "$(dirname "$SOURCE")" > /dev/null 2>&1 && pwd)"
  SOURCE="$(readlink "$SOURCE")"
  [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
PNIX_ROOT="$(cd -P "$(dirname "$SOURCE")/.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

# ------------------------------------------------------------------------------
# 2. LOAD SHARED LIBRARIES
# ------------------------------------------------------------------------------
# shellcheck source=../utils/detect.sh
. "${PNIX_ROOT}/utils/detect.sh"
# shellcheck source=../utils/common.sh
. "${PNIX_ROOT}/utils/common.sh"

# ------------------------------------------------------------------------------
# 3. DETECT ENVIRONMENT
# ------------------------------------------------------------------------------
pnix_detect_env
pnix_trap_errors
pnix_require_nonroot || exit 1

# ------------------------------------------------------------------------------
# 4. HELP
# ------------------------------------------------------------------------------
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help "$(basename "$0")" "" "${PNIX_BACKEND}ix-init"
  exit 0
fi

# The list mode moved to pnix-list; reject it before creating workspace files.
for arg in "$@"; do
  case "$arg" in
    -l | --list)
      log_err_t msg.init_list_moved
      exit 1
      ;;
  esac
done

# ------------------------------------------------------------------------------
# 5. ENSURE WORKSPACE DIRECTORIES EXIST
# ------------------------------------------------------------------------------
mkdir -p \
  "${PNIX_PROFILES_ROOT}/cached_profiles/${PNIX_DISTRO}" \
  "${PNIX_PROFILES_ROOT}/profiles/${PNIX_DISTRO}" \
  "${PNIX_PROFILES_ROOT}/unused/${PNIX_DISTRO}"

# Create the ownership token once; every package name derives from it.
if ! pnix_token_ensure > /dev/null; then
  log_err_t msg.cannot_create_the_ownership_token_in "$(pnix_state_file)"
  exit 1
fi

# ------------------------------------------------------------------------------
# 6. HAND OFF TO BACKEND DRIVER
# ------------------------------------------------------------------------------
DRIVER="${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-init.sh"

if [ ! -x "$DRIVER" ]; then
  log_err_t msg.backend_driver_not_found_or_not "$DRIVER"
  exit 1
fi

exec "$DRIVER" "$@"
