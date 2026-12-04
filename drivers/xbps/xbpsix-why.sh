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

PROFILES_DIR="$(pnix_local_profiles_dir)"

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
mapfile -t INSTALLED_PKGVER < <(xbps-query -l 2> /dev/null | awk '$1 == "ii" { print $2 }' || true)
if [ ${#INSTALLED_PKGVER[@]} -gt 0 ]; then
  while IFS= read -r pkg_name; do
    [ -n "$pkg_name" ] && INSTALLED["$pkg_name"]=1
  done < <(xbps-uhelper getpkgname "${INSTALLED_PKGVER[@]}" 2> /dev/null || true)
fi

found=0
while IFS= read -r conf; do
  [ -n "$conf" ] || continue

  NAME=""
  VERSION=""
  DESC=""
  DEPS=""
  PRE_DEPS=""
  SRC_DEPS=""
  . "$conf" 2> /dev/null || true

  # Match TARGET as a whole token (optionally followed by a version operator).
  match=$(printf '%s\n' "${DEPS:-}" \
    | sed -e 's/#.*//' \
    | grep -E "(^|[[:space:]])${TARGET}([<>=~].*)?([[:space:]]|$)" || true)
  stage_match=""
  src_match=""

  # Source-built packages (SRC_DEPS) are declared separately.
  if [ -z "$match" ] && [ -n "${SRC_DEPS:-}" ]; then
    if printf '%s\n' "$SRC_DEPS" \
      | sed -e 's/#.*//' \
      | grep -Eq "(^|[[:space:]])${TARGET}([[:space:]]|$)"; then
      match="$TARGET"
      src_match=1
    fi
  fi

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
      status="$(pnix_msg msg.why_status_active)"
    else
      status="$(pnix_msg msg.why_status_unregistered)"
    fi
    pnix_msg msg.why_profile "${NAME:-$(basename "$conf")}"
    pnix_msg msg.why_package "${pkg_name:-?}"
    if [ -n "$stage_match" ]; then
      pnix_msg msg.why_stage "$stage_match"
    fi
    if [ -n "$src_match" ]; then
      pnix_msg msg.why_source "xbps-src ($(pnix_src_record_get "$TARGET" 2> /dev/null | awk '{print $1}' || true))"
    fi
    pnix_msg msg.why_version "${VERSION:-1.0}"
    pnix_msg msg.why_status "$status"
    pnix_msg msg.why_purpose "${DESC:-$(pnix_msg msg.why_no_desc)}"
    pnix_msg msg.why_path "$(readlink -f "$conf")"
    echo "    --------------------------------------------------"
  fi
done < <(pnix_profile_confs "$PROFILES_DIR")

if [ "$found" -eq 0 ]; then
  pnix_msg msg.why_not_found "$TARGET"
  pnix_msg msg.why_not_found_hint
fi
