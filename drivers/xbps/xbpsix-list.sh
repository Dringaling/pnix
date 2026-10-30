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
# 4. ITERATE MANUALLY-INSTALLED PACKAGES, FILTER BY OWNERSHIP TOKEN
# ------------------------------------------------------------------------------
pnix_token > /dev/null || {
  log_err "No ownership token in $(pnix_state_file); run 'pnix-init' first."
  exit 1
}
while IFS= read -r pkg; do
  [ -z "$pkg" ] && continue

  pkg_name="$(xbps-uhelper getpkgname "$pkg" 2> /dev/null || echo "${pkg%%-[0-9]*}")"

  # Only packages carrying this checkout's token belong to pnix.
  pnix_pkg_name_matches "$pkg_name" || continue

  # Pre-requisite helpers are implementation details; hide them.
  if pnix_stage_parent "$pkg_name" > /dev/null; then continue; fi

  # Look up the matching profile for VERSION / DESC / DEPS count.
  version="?"
  desc=""
  dep_count=0
  shopt -s nullglob
  for conf in "${PROFILES_DIR}"/*.conf; do
    [ -e "$conf" ] || continue
    NAME=""
    VERSION=""
    DESC=""
    DEPS=""
    . "$conf" 2> /dev/null || true
    conf_pkg="$(pnix_pkg_name "${NAME:-}" 2> /dev/null || true)"
    if [ "$conf_pkg" = "$pkg_name" ]; then
      version="${VERSION:-1.0}"
      desc="${DESC:-}"
      if [ -n "${DEPS:-}" ]; then
        dep_count=$(printf '%s\n' "$DEPS" \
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
