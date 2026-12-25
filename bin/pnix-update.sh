#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix-update - fast-forward pnix-cores and pnix-profiles.

set -Eeuo pipefail

# ------------------------------------------------------------------------------
# 1. LOCATE PROJECT ROOT (resolve symlinks)
# ------------------------------------------------------------------------------
PNIX_ROOT="$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

# ------------------------------------------------------------------------------
# 2. LOAD SHARED LIBRARIES
# ------------------------------------------------------------------------------
# shellcheck source=../utils/bootstrap.sh
. "${PNIX_ROOT}/utils/bootstrap.sh"
pnix_bootstrap_frontend
# shellcheck source=../utils/update-release.sh
. "${PNIX_ROOT}/utils/update-release.sh"

pnix_header_show "$@"
pnix_require_nonroot || exit 1

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help "$(basename "$0")"
  exit 0
fi

# ------------------------------------------------------------------------------
# 3. ARGUMENT PARSING
# ------------------------------------------------------------------------------
CHECK=0
DRY_RUN=0
ASSUME_YES=0
ASSUME_NO=0
DO_CORES=1
DO_PROFILES=1
DO_SYNC=1
QUIET=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --check) CHECK=1 ;;
    -n | --dry-run) DRY_RUN=1 ;;
    -y | --yes | --assume-yes | --no-confirm) ASSUME_YES=1 ;;
    --assume-no) ASSUME_NO=1 ;;
    --no-cores) DO_CORES=0 ;;
    --no-profiles) DO_PROFILES=0 ;;
    --no-sync) DO_SYNC=0 ;;
    -q | --quiet) QUIET=1 ;;
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    *)
      log_err_t msg.unknown_option "$1"
      exit 1
      ;;
  esac
  shift
done

pnix_cli_resolve_yes_no ASSUME_YES ASSUME_NO
if [ "$DO_CORES" -eq 0 ] && [ "$DO_PROFILES" -eq 0 ]; then
  log_err_t msg.self_update_no_repos
  exit 1
fi

if [ "$CHECK" -eq 1 ] || [ "$DRY_RUN" -eq 1 ]; then
  pnix_workspace_ensure --best-effort --no-token
else
  pnix_workspace_ensure || exit 1
fi

# ------------------------------------------------------------------------------
# 4. UPDATE ONE REPOSITORY (git checkout or release tarball)
# ------------------------------------------------------------------------------
ERRORS=0
UPDATES=0
PROFILES_CHANGED=0
RELEASE_TAG_CACHED=""
RELEASE_TAG_FETCHED=0

fetch_release_tag_once() {
  if [ "$RELEASE_TAG_FETCHED" -eq 1 ]; then
    [ -n "$RELEASE_TAG_CACHED" ]
    return
  fi
  RELEASE_TAG_FETCHED=1
  RELEASE_TAG_CACHED="$(pnix_release_latest_tag || true)"
  [ -n "$RELEASE_TAG_CACHED" ]
}

process_release_repo() {
  local key="$1" dir="$2" label="$3" cur_ver latest_ver rc=0
  cur_ver="$(pnix_release_manifest_get "$dir" version 2> /dev/null || true)"
  if ! fetch_release_tag_once; then
    log_err_t msg.self_update_release_check_failed
    ERRORS=1
    return 0
  fi
  latest_ver="${RELEASE_TAG_CACHED#v}"
  pnix_release_version_cmp "$cur_ver" "$latest_ver" || rc=$?
  if [ "$rc" -ne 0 ]; then
    [ "$QUIET" -eq 1 ] || log_info_t msg.self_update_up_to_date "$label"
    return 0
  fi
  UPDATES=1
  if [ "$CHECK" -eq 1 ] || [ "$DRY_RUN" -eq 1 ]; then
    log_info_t msg.self_update_release_available "$label" "$cur_ver" "$latest_ver"
    return 0
  fi
  if [ "$ASSUME_NO" -eq 1 ]; then
    log_info_t msg.self_update_skipped "$label"
    return 0
  fi
  if [ "$ASSUME_YES" -ne 1 ]; then
    log_info_t msg.self_update_release_available "$label" "$cur_ver" "$latest_ver"
    pnix_ui_confirm --default no --prompt "$(pnix_msg msg.self_update_confirm_repo "$label")" || {
      log_info_t msg.self_update_skipped "$label"
      return 0
    }
  fi
  log_info_t msg.self_update_pulling "$label"
  if ! _pnix_release_apply_target "$key" "$RELEASE_TAG_CACHED"; then
    log_err_t msg.self_update_pull_failed "$label"
    ERRORS=1
    return 0
  fi
  [ "$key" = "profiles" ] && PROFILES_CHANGED=1
  log_info_t msg.self_update_release_updated "$label" "$latest_ver"
  return 0
}

process_repo() {
  local key="$1" dir label remote branch counts ahead behind old new
  dir="$(pnix_self_update_repo_path "$key")"
  label="$(pnix_self_update_repo_label "$key")"
  if [ ! -e "${dir}/.git" ] && pnix_release_is_tarball "$dir"; then
    process_release_repo "$key" "$dir" "$label"
    return 0
  fi
  if ! command -v "$(pnix_self_update_git)" > /dev/null 2>&1; then
    log_err_t msg.self_update_git_missing
    ERRORS=1
    return 0
  fi
  if ! pnix_self_update_is_git_repo "$dir"; then
    if [ ! -e "${dir}/.git" ]; then
      log_warn_t msg.self_update_source_copy_hint "$dir"
    else
      log_warn_t msg.self_update_not_git "$dir"
    fi
    ERRORS=1
    return 0
  fi
  remote="$(pnix_self_update_remote)"
  branch="$(pnix_self_update_branch "$dir" || true)"
  if [ -z "$branch" ]; then
    log_err_t msg.self_update_no_branch "$label"
    ERRORS=1
    return 0
  fi
  if ! pnix_self_update_fetch "$dir" "$remote" "$branch"; then
    log_err_t msg.self_update_fetch_failed "$label" "$remote"
    ERRORS=1
    return 0
  fi
  counts="$(pnix_self_update_counts "$dir" || true)"
  if [ -z "$counts" ]; then
    log_err_t msg.self_update_fetch_failed "$label" "$remote"
    ERRORS=1
    return 0
  fi
  read -r ahead behind <<< "$counts"
  if [ "${behind:-0}" -eq 0 ]; then
    [ "$QUIET" -eq 1 ] || log_info_t msg.self_update_up_to_date "$label"
    return 0
  fi
  UPDATES=1
  if pnix_self_update_dirty "$dir"; then
    log_err_t msg.self_update_dirty "$label"
    "$(pnix_self_update_git)" -C "$dir" status --short >&2 || true
    ERRORS=1
    return 0
  fi
  if [ "${ahead:-0}" -gt 0 ]; then
    log_err_t msg.self_update_diverged "$label"
    ERRORS=1
    return 0
  fi
  if [ "$CHECK" -eq 1 ]; then
    log_info_t msg.self_update_check_behind "$label" "$behind"
    return 0
  fi
  old="$("$(pnix_self_update_git)" -C "$dir" rev-parse HEAD 2> /dev/null || true)"
  if [ "$DRY_RUN" -eq 1 ]; then
    log_info_t msg.self_update_updates_available "$label" "$behind"
    [ "$QUIET" -eq 1 ] || pnix_self_update_report "$dir" "$old" FETCH_HEAD
    return 0
  fi
  if [ "$ASSUME_NO" -eq 1 ]; then
    log_info_t msg.self_update_skipped "$label"
    return 0
  fi
  if [ "$ASSUME_YES" -ne 1 ]; then
    pnix_ui_confirm --default no --prompt "$(pnix_msg msg.self_update_confirm_repo "$label")" || {
      log_info_t msg.self_update_skipped "$label"
      return 0
    }
  fi
  log_info_t msg.self_update_pulling "$label"
  if ! pnix_self_update_pull "$dir"; then
    log_err_t msg.self_update_pull_failed "$label"
    ERRORS=1
    return 0
  fi
  new="$("$(pnix_self_update_git)" -C "$dir" rev-parse HEAD 2> /dev/null || true)"
  log_info_t msg.self_update_pulled "$label"
  [ "$QUIET" -eq 1 ] || pnix_self_update_report "$dir" "$old" "$new"
  [ "$key" = "profiles" ] && PROFILES_CHANGED=1
  return 0
}

[ "$DO_CORES" -eq 1 ] && process_repo cores
[ "$DO_PROFILES" -eq 1 ] && process_repo profiles

# ------------------------------------------------------------------------------
# 5. OFFER PROFILE SYNC AFTER A PROFILE UPDATE
# ------------------------------------------------------------------------------
if [ "$PROFILES_CHANGED" -eq 1 ] && [ "$DO_SYNC" -eq 1 ]; then
  local_cached="$(pnix_local_cached_dir)"
  if [ -d "$local_cached" ] \
    && [ -n "$(find "$local_cached" -mindepth 1 -maxdepth 1 -print -quit 2> /dev/null || true)" ]; then
    sync_bin="${PNIX_SYNC_BIN:-${PNIX_ROOT}/bin/pnix-profile-sync.sh}"
    if ! pnix_is_interactive || [ "$ASSUME_NO" -eq 1 ] || [ ! -x "$sync_bin" ]; then
      log_info_t msg.self_update_sync_hint
    else
      sync_check_rc=0
      sync_check_out="$("$sync_bin" --check 2>&1)" || sync_check_rc=$?
      if [ "$sync_check_rc" -eq 0 ]; then
        [ "$QUIET" -eq 1 ] || log_info_t msg.self_update_sync_up_to_date
      else
        [ -n "$sync_check_out" ] && printf '%s\n' "$sync_check_out"
        if pnix_ui_confirm --default no --prompt "$(pnix_msg msg.self_update_sync_confirm)"; then
          "$sync_bin" || true
        else
          log_info_t msg.self_update_sync_hint
        fi
      fi
    fi
  fi
fi

# ------------------------------------------------------------------------------
# 6. HINT ABOUT INSTALLED PACKAGES MISSING .meta
# ------------------------------------------------------------------------------
hint_no_meta_packages() {
  local cur_uid pkg prof tok uid meta_file key count=0
  local -A seen=()
  # shellcheck source=../utils/list.sh
  . "${PNIX_ROOT}/utils/list.sh"
  cur_uid="$(pnix_current_uid)"
  while IFS=$'\t' read -r pkg prof tok uid _ _; do
    [ -n "$pkg" ] || continue
    pnix_uid_is_other_user "${uid:--}" "$cur_uid" && continue
    [ -n "$tok" ] && [ "$tok" != "-" ] || tok="$(pnix_pkg_token_from_name "$pkg" 2> /dev/null || true)"
    [ -n "$tok" ] || continue
    if [ -z "$prof" ] || [ "$prof" = "-" ]; then
      prof="$(pnix_pkg_profile_from_name "$pkg" 2> /dev/null || true)"
    fi
    [ -n "$prof" ] || continue
    meta_file="$(pnix_pkg_meta_file "$pkg" 2> /dev/null || true)"
    if [ -z "$meta_file" ] || [ ! -f "$meta_file" ]; then
      [ "$(pnix_list_snapshot_state "$prof" "$tok")" = "valid" ] || continue
      key="${prof}:${tok}"
      if [ -z "${seen[$key]:-}" ]; then
        seen["$key"]=1
        count=$((count + 1))
      fi
    fi
  done < <(pnix_list_installed_tsv 2> /dev/null || true)
  if [ "$count" -gt 0 ]; then
    log_warn_t msg.self_update_no_meta_hint "$count"
  fi
}

if [ "$CHECK" -eq 0 ] && [ "$QUIET" -eq 0 ]; then
  hint_no_meta_packages
fi

if [ "$CHECK" -eq 1 ] && [ "$UPDATES" -eq 1 ]; then
  exit 1
fi
[ "$ERRORS" -eq 0 ] || exit 1
exit 0
