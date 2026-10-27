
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
pnix_mark_backend_called "$(basename "$0" .sh)"

PROFILES_DIR="${PNIX_ROOT}/profiles/${PNIX_DISTRO}"

# ------------------------------------------------------------------------------
# 2. HELP
# ------------------------------------------------------------------------------
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help "$(basename "$0")"
  exit 0
fi

# ------------------------------------------------------------------------------
# 3. VALIDATE ARGUMENTS
# ------------------------------------------------------------------------------
TARGET="${1:-}"
if [ -z "$TARGET" ]; then
  log_err "Missing package name."
  exit 1
fi

# ------------------------------------------------------------------------------
# 4. SEARCH PROFILES FOR EXACT TOKEN MATCH IN DEPS
# ------------------------------------------------------------------------------
echo "==> Tracing package '$TARGET'..."
echo ""

found=0
shopt -s nullglob
for conf in "${PROFILES_DIR}"/*.conf; do
  [ -e "$conf" ] || continue

  P_NAME=""
  P_VERSION=""
  P_DESC=""
  P_DEPS=""
  # shellcheck source=/dev/null
  . "$conf" 2> /dev/null || true

  # Match TARGET as a whole token (optionally followed by a version operator).
  match=$(printf '%s\n' "${P_DEPS:-}" \
    | sed -e 's/#.*//' \
    | grep -E "(^|[[:space:]])${TARGET}([<>=~].*)?([[:space:]]|$)" || true)

  if [ -n "$match" ]; then
    found=1
    if xbps-query "${P_NAME:-}" > /dev/null 2>&1; then
      status="Active"
    else
      status="Unregistered"
    fi
    echo "  * Profile : ${P_NAME:-$(basename "$conf")}"
    echo "    Version : ${P_VERSION:-1.0}"
    echo "    Status  : $status"
    echo "    Purpose : ${P_DESC:-no description}"
    echo "    Path    : $(readlink -f "$conf")"
    echo "    --------------------------------------------------"
  fi
done
shopt -u nullglob

if [ "$found" -eq 0 ]; then
  echo "  -> No profile declares package '$TARGET'."
  echo "     (It may be installed directly or be an indirect dependency.)"
fi
