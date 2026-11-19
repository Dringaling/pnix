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

PROFILES_DIR="${PNIX_PROFILES_ROOT}/profiles/${PNIX_DISTRO}"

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
  log_err_t msg.missing_package_name
  exit 1
fi

# ------------------------------------------------------------------------------
# 4. SEARCH PROFILES FOR EXACT TOKEN MATCH IN DEPS
# ------------------------------------------------------------------------------
pnix_msg msg.tracing_package "$TARGET"
echo ""

# One installed-package query for all matches below.
declare -A INSTALLED=()
while IFS= read -r name; do
  [ -n "$name" ] && INSTALLED["$name"]=1
done < <(pacman -Qq 2> /dev/null || true)

found=0
while IFS= read -r conf; do
  [ -n "$conf" ] || continue

  NAME=""
  VERSION=""
  DESC=""
  DEPS=""
  PRE_DEPS=""
  . "$conf" 2> /dev/null || true

  # Match TARGET as a whole token (optionally followed by a version operator).
  match=$(printf '%s\n' "${DEPS:-}" \
    | sed -e 's/#.*//' \
    | grep -E "(^|[[:space:]])${TARGET}([<>=~].*)?([[:space:]]|$)" || true)
  stage_match=""

  # Pre-requisite stages count too; report which stage declares the package.
  if [ -z "$match" ] && [ -n "${PRE_DEPS:-}" ]; then
    while IFS=$'\t' read -r st stage_deps; do
      [ -n "$st" ] || continue
      if printf '%s\n' "$stage_deps" \
        | grep -Eq "(^|[[:space:]])${TARGET}([<>=~].*)?([[:space:]]|$)"; then
        match="$TARGET"
        stage_match="$st"
        break
      fi
    done <<< "$(pnix_pre_deps_stages "$PRE_DEPS")"
  fi

  if [ -n "$match" ]; then
    found=1
    pkg_name="$(pnix_pkg_name "${NAME:-}" 2> /dev/null || true)"
    if [ -n "$pkg_name" ] && [[ -v INSTALLED["$pkg_name"] ]]; then
      status="Active"
    else
      status="Unregistered"
    fi
    echo "  * Profile : ${NAME:-$(basename "$conf")}"
    echo "    Package : ${pkg_name:-?}"
    if [ -n "$stage_match" ]; then
      echo "    Stage   : $stage_match"
    fi
    echo "    Version : ${VERSION:-1.0}"
    echo "    Status  : $status"
    echo "    Purpose : ${DESC:-no description}"
    echo "    Path    : $(readlink -f "$conf")"
    echo "    --------------------------------------------------"
  fi
done < <(pnix_profile_confs "$PROFILES_DIR")

if [ "$found" -eq 0 ]; then
  echo "  -> No profile declares package '$TARGET'."
  echo "     (It may be installed directly or be an indirect dependency.)"
fi
