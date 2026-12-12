#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/ownership.sh - Ownership classification and cross-user safety helpers.
#
# Shared across frontends and backend drivers. Strictly backend-neutral.

[ -n "${_PNIX_OWNERSHIP_LOADED:-}" ] && return 0
_PNIX_OWNERSHIP_LOADED=1

# Read one KEY from a package .meta file without sourcing it, falling back from
# a "-rN" pre-requisite helper package to its parent package .meta when needed.
# Usage: pnix_pkg_meta_get_with_parent <pkg> <KEY>
pnix_pkg_meta_get_with_parent() {
  local pkg="${1:-}" key="${2:-}" val parent
  [ -n "$pkg" ] && [ -n "$key" ] || return 1
  val="$(pnix_pkg_meta_get "$pkg" "$key" 2> /dev/null || true)"
  if [ -n "$val" ]; then
    printf '%s\n' "$val"
    return 0
  fi
  if parent="$(pnix_stage_parent "$pkg" 2> /dev/null)" && [ -n "$parent" ]; then
    val="$(pnix_pkg_meta_get "$parent" "$key" 2> /dev/null || true)"
    if [ -n "$val" ]; then
      printf '%s\n' "$val"
      return 0
    fi
  fi
  return 1
}

# Return 0 when <uid> denotes another real user distinct from <cur_uid>.
# Empty or "-" means .meta/OWNER_UID is missing (Case E/F), not another user.
# Usage: pnix_uid_is_other_user <uid> [cur_uid]
pnix_uid_is_other_user() {
  local uid="${1:-}" cur_uid="${2:-}"
  [ -n "$uid" ] && [ "$uid" != "-" ] || return 1
  if [ -z "$cur_uid" ]; then
    cur_uid="$(pnix_current_uid 2> /dev/null || true)"
  fi
  [ -n "$cur_uid" ] && [ "$uid" != "$cur_uid" ]
}

# Return 0 when an installed package's .meta records a different OWNER_UID
# than the current user (Cases C and D). Falls back from "-rN" helpers.
# Usage: pnix_pkg_is_other_user <pkg> [cur_uid]
pnix_pkg_is_other_user() {
  local pkg="${1:-}" cur_uid="${2:-}" uid
  [ -n "$pkg" ] || return 1
  uid="$(pnix_pkg_meta_get_with_parent "$pkg" OWNER_UID 2> /dev/null || true)"
  pnix_uid_is_other_user "$uid" "$cur_uid"
}

# Format the read-only owner badge matching pnix-list: "other-user:<user>(<uid>)".
# Usage: pnix_pkg_owner_label <pkg>
pnix_pkg_owner_label() {
  local pkg="${1:-}" uid user
  uid="$(pnix_pkg_meta_get_with_parent "$pkg" OWNER_UID 2> /dev/null || true)"
  user="$(pnix_pkg_meta_get_with_parent "$pkg" OWNER_USER 2> /dev/null || true)"
  printf 'other-user:%s(%s)\n' "${user:-?}" "${uid:-?}"
}

# Classify a pnix package into ownership matrix case A, F, B, E, C, or D.
# Usage: pnix_pkg_classify_case <pkg> [cur_tok] [cur_uid]
pnix_pkg_classify_case() {
  local pkg="${1:-}" cur_tok="${2:-}" cur_uid="${3:-}" tok uid same_tok=0
  tok="$(pnix_pkg_token_from_name "$pkg" 2> /dev/null || true)"
  [ -n "$tok" ] || return 1
  if [ -z "$cur_tok" ] && [ "$#" -lt 2 ]; then
    cur_tok="$(pnix_token 2> /dev/null || true)"
  fi
  if [ -z "$cur_uid" ]; then
    cur_uid="$(pnix_current_uid 2> /dev/null || true)"
  fi
  if [ -n "$cur_tok" ] && [ "$tok" = "$cur_tok" ]; then
    same_tok=1
  fi
  uid="$(pnix_pkg_meta_get_with_parent "$pkg" OWNER_UID 2> /dev/null || true)"
  if pnix_uid_is_other_user "$uid" "$cur_uid"; then
    if [ "$same_tok" -eq 1 ]; then
      printf 'D\n'
    else
      printf 'C\n'
    fi
    return 0
  fi
  if [ "$same_tok" -eq 1 ]; then
    if [ -n "$uid" ] && [ "$uid" != "-" ]; then
      printf 'A\n'
    else
      printf 'F\n'
    fi
    return 0
  fi
  if [ -n "$uid" ] && [ "$uid" != "-" ]; then
    printf 'B\n'
  else
    printf 'E\n'
  fi
}

# Classify all installed pnix packages into ownership buckets A/F, B/E, and C/D.
# Reuses pnix_pkg_classify_case over pnix_list_installed_tsv.
# Usage: pnix_ownership_inventory [target_name] [cur_tok] [cur_uid]
# Populates PNIX_INV_{AF,BE,CD}_{PKGS,PROFS,TOKS}.
pnix_ownership_inventory() {
  local target_name="${1:-}" cur_tok="${2:-}" cur_uid="${3:-}"
  local ipkg iprof itok ist p_prof p_tok pkg_case
  PNIX_INV_AF_PKGS=()
  PNIX_INV_AF_PROFS=()
  PNIX_INV_AF_TOKS=()
  PNIX_INV_BE_PKGS=()
  PNIX_INV_BE_PROFS=()
  PNIX_INV_BE_TOKS=()
  PNIX_INV_CD_PKGS=()
  PNIX_INV_CD_PROFS=()
  PNIX_INV_CD_TOKS=()

  if ! declare -F pnix_list_installed_tsv > /dev/null 2>&1; then
    if [ -n "${PNIX_ROOT:-}" ] && [ -f "${PNIX_ROOT}/utils/list.sh" ]; then
      # shellcheck source=./list.sh
      . "${PNIX_ROOT}/utils/list.sh"
    else
      return 1
    fi
  fi

  if [ -z "$cur_tok" ] && [ "$#" -lt 2 ]; then
    cur_tok="$(pnix_token 2> /dev/null || true)"
  fi
  if [ -z "$cur_uid" ]; then
    cur_uid="$(pnix_current_uid 2> /dev/null || true)"
  fi

  while IFS=$'\t' read -r ipkg iprof itok _ _ ist; do
    [ -n "$ipkg" ] && [ -n "$ist" ] || continue
    p_prof="$iprof"
    if [ -z "$p_prof" ] || [ "$p_prof" = "-" ]; then
      p_prof="$(pnix_pkg_profile_from_name "$ipkg" 2> /dev/null || true)"
    fi
    [ -n "$p_prof" ] || continue
    if [ -n "$target_name" ] && [ "$p_prof" != "$target_name" ]; then
      continue
    fi
    p_tok="$itok"
    if [ -z "$p_tok" ] || [ "$p_tok" = "-" ]; then
      p_tok="$(pnix_pkg_token_from_name "$ipkg" 2> /dev/null || true)"
    fi
    [ -n "$p_tok" ] || p_tok="-"

    pkg_case="$(pnix_pkg_classify_case "$ipkg" "$cur_tok" "$cur_uid" 2> /dev/null || true)"
    case "$pkg_case" in
      A | F)
        PNIX_INV_AF_PKGS+=("$ipkg")
        PNIX_INV_AF_PROFS+=("$p_prof")
        PNIX_INV_AF_TOKS+=("$p_tok")
        ;;
      B | E)
        PNIX_INV_BE_PKGS+=("$ipkg")
        PNIX_INV_BE_PROFS+=("$p_prof")
        PNIX_INV_BE_TOKS+=("$p_tok")
        ;;
      C | D)
        PNIX_INV_CD_PKGS+=("$ipkg")
        PNIX_INV_CD_PROFS+=("$p_prof")
        PNIX_INV_CD_TOKS+=("$p_tok")
        ;;
    esac
  done < <(pnix_list_installed_tsv || true)
}

# Print installed stage helper packages ("<parent>-rN") of one profile that
# belong to the current user, highest stage first. An empty <token> matches
# every token. Used to clean up helpers orphaned by a failed install.
# Usage: pnix_owned_stage_helpers <profile_name> [token]
pnix_owned_stage_helpers() {
  local profile_name="${1:-}" token="${2:-}" cur_uid pkg prof ptok uid
  [ -n "$profile_name" ] || return 1
  if ! declare -F pnix_list_stage_tsv > /dev/null 2>&1; then
    if [ -n "${PNIX_ROOT:-}" ] && [ -f "${PNIX_ROOT}/utils/list.sh" ]; then
      # shellcheck source=./list.sh
      . "${PNIX_ROOT}/utils/list.sh"
    else
      return 1
    fi
  fi
  cur_uid="$(pnix_current_uid 2> /dev/null || true)"
  while IFS=$'\t' read -r pkg prof ptok uid _ _; do
    [ -n "$pkg" ] || continue
    [ "$prof" = "$profile_name" ] || continue
    if [ -n "$token" ] && [ "$ptok" != "$token" ]; then
      continue
    fi
    if pnix_uid_is_other_user "${uid:--}" "$cur_uid"; then
      continue
    fi
    printf '%s\n' "$pkg"
  done < <(pnix_list_stage_tsv 2> /dev/null || true)
}

# Log the localized backend-native root command hint (falling back to neutral).
_pnix_log_other_user_native_hint() {
  local pkg="${1:-}" key
  if [ -n "$pkg" ] && [ -n "${PNIX_BACKEND:-}" ]; then
    key="msg.${PNIX_BACKEND}_remove_other_user_native_hint"
    if pnix_msg "$key" "$pkg" > /dev/null 2>&1; then
      log_err_t "$key" "$pkg"
      return 0
    fi
  fi
  log_err_t msg.other_user_orphan_uid_hint_neutral
}

# Log the localized other-user refusal notice and native root command hint.
# Usage: pnix_log_other_user_refusal <pkg> [owner_label]
pnix_log_other_user_refusal() {
  local pkg="${1:-}" owner="${2:-}"
  [ -n "$pkg" ] || return 0
  if [ -z "$owner" ]; then
    owner="$(pnix_pkg_owner_label "$pkg")"
  fi
  log_err_t msg.pkg_owned_by_other_user_refusing "$pkg" "$owner"
  _pnix_log_other_user_native_hint "$pkg"
}

# Log Case D install refusal: same PNIX_TOKEN shared with another UID on host.
# Usage: pnix_log_case_d_conflict <profile_or_name> <pkg> <token>
pnix_log_case_d_conflict() {
  local label="${1:-}" pkg="${2:-}" token="${3:-}" owner state_file
  [ -n "$pkg" ] || return 1
  owner="$(pnix_pkg_owner_label "$pkg")"
  state_file="$(pnix_state_file 2> /dev/null || printf 'PNIX_STATE_FILE')"
  log_err_t msg.install_case_d_token_conflict "${label:-$pkg}" "$pkg" "$owner" "$token"
  log_err_t msg.install_case_d_reset_token_hint "$state_file"
  _pnix_log_other_user_native_hint "$pkg"
}
