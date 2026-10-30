#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

# ------------------------------------------------------------------------------
# 1. LOCATE PROJECT ROOT & LOAD LIBRARIES
# ------------------------------------------------------------------------------
SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
  DIR="$(cd -P "$(dirname "$SOURCE")" > /dev/null 2>&1 && pwd)"
  SOURCE="$(readlink "$SOURCE")"
  [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
PNIX_ROOT="$(cd -P "$(dirname "$SOURCE")/../.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

. "${PNIX_ROOT}/utils/detect.sh"
. "${PNIX_ROOT}/utils/common.sh"

pnix_detect_env
pnix_trap_errors
pnix_mark_backend_called "$(basename "$0" .sh)"

# ------------------------------------------------------------------------------
# 2. HELP
# ------------------------------------------------------------------------------
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help "$(basename "$0")"
  exit 0
fi

# ------------------------------------------------------------------------------
# 3. ARGUMENT PARSING
# ------------------------------------------------------------------------------
CONF_FILE=""
BACKEND_FLAGS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    --no-hooks)
      export PNIX_NO_HOOKS=1
      shift
      ;;
    --)
      shift
      BACKEND_FLAGS=("$@")
      break
      ;;
    -*)
      BACKEND_FLAGS+=("$1")
      shift
      ;;
    *)
      if [ -z "$CONF_FILE" ]; then
        CONF_FILE="$1"
      else
        BACKEND_FLAGS+=("$1")
      fi
      shift
      ;;
  esac
done

if [ -z "$CONF_FILE" ]; then
  log_err "No profile given."
  exit 1
fi

if [ ! -f "$CONF_FILE" ]; then
  log_err "Profile not found: $CONF_FILE"
  exit 1
fi

pnix_reject_recursive_flags pacman "${BACKEND_FLAGS[@]}" || exit 1

# ------------------------------------------------------------------------------
# 4. LOAD PROFILE
# ------------------------------------------------------------------------------
unset -f post_remove 2> /dev/null || true

HOOKS=""
NAME=""

. "$CONF_FILE"

# Hooks: --no-hooks wins over HOOKS=false; missing/empty keeps them enabled.
HOOKS_ENABLED=true
HOOKS_DISABLED_REASON=""
if ! pnix_hooks_setting_valid "${HOOKS:-}"; then
  log_warn "Invalid HOOKS='${HOOKS}' in $CONF_FILE; hooks stay enabled."
fi
if ! pnix_hooks_enabled "${HOOKS:-true}"; then
  HOOKS_ENABLED=false
  if [ "${PNIX_NO_HOOKS:-0}" = "1" ]; then
    HOOKS_DISABLED_REASON="--no-hooks"
  else
    HOOKS_DISABLED_REASON="HOOKS=false"
  fi
  if pnix_conf_has_hooks "$CONF_FILE"; then
    log_warn "Hooks disabled (${HOOKS_DISABLED_REASON}) for ${NAME:-$CONF_FILE}; post_remove() will not run."
  fi
else
  # Optional hooks live next to the profile: <name>-hooks.sh.
  pnix_load_conf_hooks "$CONF_FILE" || true
fi

if [ -z "${NAME:-}" ]; then
  log_err "$CONF_FILE is missing NAME."
  exit 1
fi

PKG_TOKEN="$(pnix_token)" || {
  log_err "No ownership token in $(pnix_state_file); run 'pnix-init' first."
  exit 1
}
PKG_NAME="$(pnix_pkg_name "$NAME" "$PKG_TOKEN")" || {
  log_err "$CONF_FILE has an invalid NAME: use lowercase [a-z0-9+._-], keep it short, and avoid pnix command names."
  exit 1
}

log_info "Profile: $(basename "$CONF_FILE") | Metapackage: $PKG_NAME"

# ------------------------------------------------------------------------------
# 5. REMOVE METAPACKAGE
# ------------------------------------------------------------------------------
if pacman -Q "$PKG_NAME" > /dev/null 2>&1; then
  log_info "Removing metapackage: $PKG_NAME"
  elevate pacman -Rn --noconfirm "${BACKEND_FLAGS[@]}" "$PKG_NAME"
  log_info "Removed: $PKG_NAME"
else
  log_info "Metapackage '$PKG_NAME' is not installed; skipping removal."
fi

# Pre-requisite helpers are installed stage 1..N, so remove them in reverse
# order. Discover them by name: the profile may have changed since install.
while IFS= read -r helper; do
  [ -n "$helper" ] || continue
  log_info "Removing pre-requisite metapackage: $helper"
  elevate pacman -Rn --noconfirm "${BACKEND_FLAGS[@]}" "$helper" || {
    log_err "Failed to remove pre-requisite metapackage '$helper'."
    exit 1
  }
  pnix_record_del "$helper" || log_warn "Cannot drop the build record for $helper."
done < <(
  pacman -Qeq 2> /dev/null | while IFS= read -r pkg; do
    [ -n "$pkg" ] || continue
    case "$pkg" in
      "$PKG_NAME"-r[0-9]*)
        printf '%s\t%s\n' "${pkg##*-r}" "$pkg"
        ;;
    esac
  done | sort -rn | cut -f2
)

pnix_record_del "$PKG_NAME" || log_warn "Cannot drop the build record for $PKG_NAME."

# ------------------------------------------------------------------------------
# 6. POST-REMOVE HOOK
# ------------------------------------------------------------------------------
if [ "$HOOKS_ENABLED" = true ] && declare -f post_remove > /dev/null 2>&1; then
  log_info "Running post_remove() for ${PKG_NAME}..."
  post_remove
  unset -f post_remove 2> /dev/null || true
fi

log_info "Profile '${PKG_NAME}' removed successfully."
