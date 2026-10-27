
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
# 3. TABLE HEADER
# ------------------------------------------------------------------------------
printf "%-20s %-14s %-10s %-6s %-40s\n" "NAME" "STATUS" "VERSION" "DEPS" "DESC"
printf "%-20s %-14s %-10s %-6s %-40s\n" "----" "------" "-------" "----" "----"

# ------------------------------------------------------------------------------
# 4. ITERATE MANUALLY-INSTALLED PACKAGES, FILTER BY pnix TAG
# ------------------------------------------------------------------------------
while IFS= read -r pkg; do
  [ -z "$pkg" ] && continue

  pkg_name="$(xbps-uhelper getpkgname "$pkg" 2> /dev/null || echo "$pkg" | sed 's/-[0-9].*//')"

  tags="$(xbps-query -p tags "$pkg_name" 2> /dev/null || true)"
  [[ "$tags" =~ (^|[[:space:]])pnix($|[[:space:]]) ]] || continue

  # Look up the matching profile for VERSION / DESC / DEPS count.
  version="?"
  desc=""
  dep_count=0
  shopt -s nullglob
  for conf in "${PROFILES_DIR}"/*.conf; do
    [ -e "$conf" ] || continue
    P_NAME=""
    P_VERSION=""
    P_DESC=""
    P_DEPS=""
    # shellcheck source=/dev/null
    . "$conf" 2> /dev/null || true
    if [ "${P_NAME:-}" = "$pkg_name" ]; then
      version="${P_VERSION:-1.0}"
      desc="${P_DESC:-}"
      if [ -n "${P_DEPS:-}" ]; then
        dep_count=$(printf '%s\n' "$P_DEPS" \
          | sed -e 's/#.*//' -e '/^[[:space:]]*$/d' \
          | wc -w)
      fi
      break
    fi
  done
  shopt -u nullglob

  if xbps-query "$pkg_name" > /dev/null 2>&1; then
    status="Active"
  else
    status="Unregistered"
  fi

  printf "%-20s %-14s %-10s %-6s %-40s\n" \
    "$pkg_name" "$status" "$version" "$dep_count" "$desc"
done < <(xbps-query -m)
