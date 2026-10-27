#!/usr/bin/env bash
set -euo pipefail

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

# shellcheck source=../../utils/detect.sh
# shellcheck disable=SC1091
. "${PNIX_ROOT}/utils/detect.sh"
# shellcheck source=../../utils/common.sh
# shellcheck disable=SC1091
. "${PNIX_ROOT}/utils/common.sh"

pnix_detect_env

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

# ------------------------------------------------------------------------------
# 4. LOAD PROFILE
# ------------------------------------------------------------------------------
unset -f post_remove 2> /dev/null || true

NAME=""

# shellcheck source=/dev/null
. "$CONF_FILE"

if [ -z "${NAME:-}" ]; then
  log_err "$CONF_FILE is missing NAME."
  exit 1
fi

log_info "Profile: $(basename "$CONF_FILE") | Metapackage: $NAME"

# ------------------------------------------------------------------------------
# 5. REMOVE METAPACKAGE
# ------------------------------------------------------------------------------
# Test hook: simulate a backend failure.
if [ "${MOCK_BACKEND_FAIL:-0}" = "1" ]; then
  log_err "Simulated backend failure (MOCK_BACKEND_FAIL=1)."
  exit 1
fi

if xbps-query "$NAME" > /dev/null 2>&1; then
  log_info "Removing metapackage: $NAME"
  elevate xbps-remove -y "${BACKEND_FLAGS[@]}" "$NAME"
  log_info "Removed: $NAME"
else
  log_info "Metapackage '$NAME' is not installed; skipping removal."
fi

# ------------------------------------------------------------------------------
# 6. POST-REMOVE HOOK
# ------------------------------------------------------------------------------
if declare -f post_remove > /dev/null 2>&1; then
  log_info "Running post_remove() for ${NAME}..."
  post_remove
  unset -f post_remove 2> /dev/null || true
fi

log_info "Profile '${NAME}' removed successfully."
