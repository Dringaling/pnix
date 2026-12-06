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
TSV=0
for arg in "$@"; do
  case "$arg" in
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    --tsv) TSV=1 ;;
    --all-tokens) ;;
  esac
done

# ------------------------------------------------------------------------------
# 3. TABLE HEADER
# ------------------------------------------------------------------------------
[ "$TSV" -eq 1 ] || printf "%-20s %-14s %-10s %-6s %-40s\n" "NAME" "STATUS" "VERSION" "DEPS" "DESC"
[ "$TSV" -eq 1 ] || printf "%-20s %-14s %-10s %-6s %-40s\n" "----" "------" "-------" "----" "----"

# ------------------------------------------------------------------------------
# 4. INDEX PROFILES ONCE, THEN MATCH AGAINST THE INSTALLED DATABASE
# ------------------------------------------------------------------------------
declare -A PROFILE_VERSION=() PROFILE_DESC=() PROFILE_DEPS=()
while IFS= read -r conf; do
  [ -n "$conf" ] || continue
  [ -e "$conf" ] || continue
  NAME=""
  VERSION=""
  DESC=""
  DEPS=""
  . "$conf" 2> /dev/null || true
  [ -n "${NAME:-}" ] || continue
  pkg_name="$(pnix_pkg_name "$NAME" 2> /dev/null || true)"
  [ -n "$pkg_name" ] || continue
  PROFILE_VERSION["$pkg_name"]="${VERSION:-1.0}"
  PROFILE_DESC["$pkg_name"]="${DESC:-}"
  if [ -n "${DEPS:-}" ]; then
    PROFILE_DEPS["$pkg_name"]="$(printf '%s\n' "$DEPS" \
      | sed -e 's/#.*//' -e '/^[[:space:]]*$/d' \
      | wc -w)"
  else
    PROFILE_DEPS["$pkg_name"]=0
  fi
done < <(pnix_profile_confs "$PROFILES_DIR")

declare -A INSTALLED=()
while IFS=$'\t' read -r name state; do
  state="${state// /}"
  [ "$state" = "ii" ] && [ -n "$name" ] && INSTALLED["$name"]=1
done < <(dpkg-query -W -f='${Package}\t${db:Status-Abbrev}\n' 2> /dev/null || true)

while IFS= read -r pkg_name; do
  [ -n "$pkg_name" ] || continue
  pnix_pkg_name_matches "$pkg_name" || continue
  pnix_stage_parent "$pkg_name" > /dev/null && continue

  if [[ -v INSTALLED["$pkg_name"] ]]; then
    status="Active"
  else
    status="Unregistered"
  fi
  if [ "$TSV" -eq 1 ]; then
    tsv_status="installed"
    [ "$status" = "Active" ] || tsv_status="unregistered"
    tsv_prof="$(pnix_pkg_profile_from_name "$pkg_name" 2> /dev/null || true)"
    tsv_tok="$(pnix_pkg_token_from_name "$pkg_name" 2> /dev/null || true)"
    printf '%s\t%s\t%s\t-\t-\t%s\n' "$pkg_name" "${tsv_prof:--}" "${tsv_tok:--}" "$tsv_status"
    continue
  fi
  printf "%-20s %-14s %-10s %-6s %-40s\n" \
    "$pkg_name" "$status" "${PROFILE_VERSION[$pkg_name]:-?}" \
    "${PROFILE_DEPS[$pkg_name]:-0}" "${PROFILE_DESC[$pkg_name]:-}"
done < <(apt-mark showmanual 2> /dev/null || true)
