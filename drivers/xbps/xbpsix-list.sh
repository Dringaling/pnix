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
# 2. ARGUMENT PARSING
# ------------------------------------------------------------------------------
ALL_TOKENS=0
TSV=0
for arg in "$@"; do
  case "$arg" in
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    --all-tokens)
      ALL_TOKENS=1
      ;;
    --tsv)
      # Machine-readable rows for pnix-list; always spans every token.
      TSV=1
      ALL_TOKENS=1
      ;;
    *)
      log_err_t msg.unknown_option "$arg"
      exit 1
      ;;
  esac
done

# ------------------------------------------------------------------------------
# 3. TOKEN CHECK
# ------------------------------------------------------------------------------
CUR_TOKEN=""
if [ "$ALL_TOKENS" -eq 1 ]; then
  CUR_TOKEN="$(pnix_token 2> /dev/null || true)"
else
  CUR_TOKEN="$(pnix_token)" || {
    log_err_t msg.no_ownership_token_in_run_pnix "$(pnix_state_file)"
    exit 1
  }
fi

# ------------------------------------------------------------------------------
# 4. INDEX PROFILES ONCE, THEN MATCH AGAINST THE INSTALLED DATABASE
# ------------------------------------------------------------------------------
declare -A PROFILE_VERSION=() PROFILE_DESC=() PROFILE_DEPS=()
if [ -n "$CUR_TOKEN" ]; then
  while IFS= read -r conf; do
    [ -n "$conf" ] || continue
    [ -e "$conf" ] || continue
    NAME=""
    VERSION=""
    DESC=""
    DEPS=""
    . "$conf" 2> /dev/null || true
    [ -n "${NAME:-}" ] || continue
    pkg_name="$(pnix_pkg_name "$NAME" "$CUR_TOKEN" 2> /dev/null || true)"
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
fi

# One query for every installed package, then one for the manual subset.
declare -A INSTALLED=()
mapfile -t INSTALLED_PKGVER < <(xbps-query -l 2> /dev/null | awk '$1 == "ii" { print $2 }' || true)
if [ ${#INSTALLED_PKGVER[@]} -gt 0 ]; then
  while IFS= read -r pkg_name; do
    [ -n "$pkg_name" ] && INSTALLED["$pkg_name"]=1
  done < <(xbps-uhelper getpkgname "${INSTALLED_PKGVER[@]}" 2> /dev/null || true)
fi

mapfile -t MANUAL_PKGVER < <(xbps-query -m 2> /dev/null || true)
MANUAL_NAMES=()
if [ ${#MANUAL_PKGVER[@]} -gt 0 ]; then
  mapfile -t MANUAL_NAMES < <(xbps-uhelper getpkgname "${MANUAL_PKGVER[@]}" 2> /dev/null || true)
fi

OTHER_TOKEN_COUNT=0
ROW_NAMES=()
ROW_PROFILES=()
ROW_OWNER_UIDS=()
ROW_OWNER_USERS=()
ROW_OWNERS=()
ROW_TOKENS=()
ROW_STATUS=()
ROW_VER=()
ROW_DEPS=()
ROW_DESC=()

if [ "$ALL_TOKENS" -eq 1 ]; then
  MAX_NAME_W=24
  MAX_OWNER_W=12
else
  MAX_NAME_W=20
  MAX_OWNER_W=12
fi

for pkg_name in "${MANUAL_NAMES[@]}"; do
  [ -n "$pkg_name" ] || continue
  pnix_stage_parent "$pkg_name" > /dev/null && continue

  if [ "$ALL_TOKENS" -eq 1 ]; then
    pnix_pkg_name_matches "$pkg_name" any || continue
    tok="$(pnix_pkg_token_from_name "$pkg_name" 2> /dev/null || printf '?')"
    owner_uid="$(pnix_pkg_meta_get "$pkg_name" OWNER_UID 2> /dev/null || true)"
    owner_user="$(pnix_pkg_meta_get "$pkg_name" OWNER_USER 2> /dev/null || true)"
    if [ -n "$owner_uid" ]; then
      owner_label="${owner_user:-?}(${owner_uid})"
    else
      owner_label="?"
    fi
    if [[ -v INSTALLED["$pkg_name"] ]]; then
      status="Active"
    else
      status="Unregistered"
    fi
    ROW_NAMES+=("$pkg_name")
    ROW_PROFILES+=("$(pnix_pkg_meta_get "$pkg_name" PROFILE 2> /dev/null || pnix_pkg_profile_from_name "$pkg_name" 2> /dev/null || true)")
    ROW_OWNER_UIDS+=("$owner_uid")
    ROW_OWNER_USERS+=("$owner_user")
    ROW_OWNERS+=("$owner_label")
    ROW_TOKENS+=("$tok")
    ROW_STATUS+=("$status")
    ROW_VER+=("${PROFILE_VERSION[$pkg_name]:-?}")
    ROW_DEPS+=("${PROFILE_DEPS[$pkg_name]:--}")
    ROW_DESC+=("${PROFILE_DESC[$pkg_name]:-}")
    [ "${#pkg_name}" -gt "$MAX_NAME_W" ] && MAX_NAME_W="${#pkg_name}"
    [ "${#owner_label}" -gt "$MAX_OWNER_W" ] && MAX_OWNER_W="${#owner_label}"
  else
    if pnix_pkg_name_matches "$pkg_name"; then
      if [[ -v INSTALLED["$pkg_name"] ]]; then
        status="Active"
      else
        status="Unregistered"
      fi
      ROW_NAMES+=("$pkg_name")
      ROW_STATUS+=("$status")
      ROW_VER+=("${PROFILE_VERSION[$pkg_name]:-?}")
      ROW_DEPS+=("${PROFILE_DEPS[$pkg_name]:-0}")
      ROW_DESC+=("${PROFILE_DESC[$pkg_name]:-}")
      [ "${#pkg_name}" -gt "$MAX_NAME_W" ] && MAX_NAME_W="${#pkg_name}"
    elif pnix_pkg_name_matches "$pkg_name" any; then
      OTHER_TOKEN_COUNT=$((OTHER_TOKEN_COUNT + 1))
    fi
  fi
done

# ------------------------------------------------------------------------------
# 5. PRINT ALIGNED TABLE (EXACT 2-LINE HEADER CONTRACT)
# ------------------------------------------------------------------------------
if [ "$TSV" -eq 1 ]; then
  # pkg<TAB>profile<TAB>token<TAB>owner_uid<TAB>owner_user<TAB>status
  for i in "${!ROW_NAMES[@]}"; do
    if [ "${ROW_STATUS[$i]}" = "Active" ]; then
      tsv_status="installed"
    else
      tsv_status="unregistered"
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
      "${ROW_NAMES[$i]}" "${ROW_PROFILES[$i]:--}" "${ROW_TOKENS[$i]:--}" \
      "${ROW_OWNER_UIDS[$i]:--}" "${ROW_OWNER_USERS[$i]:--}" "$tsv_status"
  done
  exit 0
fi

if [ "$ALL_TOKENS" -eq 1 ]; then
  printf "%-${MAX_NAME_W}s  %-${MAX_OWNER_W}s  %-10s  %-12s  %-10s  %-4s  %s\n" \
    "NAME" "OWNER" "TOKEN" "STATUS" "VERSION" "DEPS" "DESC"
  printf "%-${MAX_NAME_W}s  %-${MAX_OWNER_W}s  %-10s  %-12s  %-10s  %-4s  %s\n" \
    "----" "-----" "-----" "------" "-------" "----" "----"
  for i in "${!ROW_NAMES[@]}"; do
    printf "%-${MAX_NAME_W}s  %-${MAX_OWNER_W}s  %-10s  %-12s  %-10s  %-4s  %s\n" \
      "${ROW_NAMES[$i]}" "${ROW_OWNERS[$i]}" "${ROW_TOKENS[$i]}" \
      "${ROW_STATUS[$i]}" "${ROW_VER[$i]}" "${ROW_DEPS[$i]}" "${ROW_DESC[$i]}"
  done
else
  printf "%-${MAX_NAME_W}s  %-12s  %-10s  %-6s  %s\n" "NAME" "STATUS" "VERSION" "DEPS" "DESC"
  printf "%-${MAX_NAME_W}s  %-12s  %-10s  %-6s  %s\n" "----" "------" "-------" "----" "----"
  for i in "${!ROW_NAMES[@]}"; do
    printf "%-${MAX_NAME_W}s  %-12s  %-10s  %-6s  %s\n" \
      "${ROW_NAMES[$i]}" "${ROW_STATUS[$i]}" "${ROW_VER[$i]}" "${ROW_DEPS[$i]}" "${ROW_DESC[$i]}"
  done
fi

if [ "$ALL_TOKENS" -eq 0 ] && [ "$OTHER_TOKEN_COUNT" -gt 0 ]; then
  pnix_msg msg.list_other_tokens_note "$OTHER_TOKEN_COUNT" >&2
fi
