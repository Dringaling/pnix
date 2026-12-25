#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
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
# shellcheck source=../utils/list.sh
. "${PNIX_ROOT}/utils/list.sh"
# shellcheck source=../utils/profile-picker.sh
. "${PNIX_ROOT}/utils/profile-picker.sh"
# shellcheck source=../utils/ownership.sh
. "${PNIX_ROOT}/utils/ownership.sh"
# shellcheck source=../utils/snapshot.sh
. "${PNIX_ROOT}/utils/snapshot.sh"

# ------------------------------------------------------------------------------
# 3. DETECT ENVIRONMENT
# ------------------------------------------------------------------------------
pnix_header_show "$@"
pnix_self_update_autocheck "$@"
pnix_require_nonroot || exit 1

# ------------------------------------------------------------------------------
# 4. ARGUMENT PARSING
# ------------------------------------------------------------------------------
ENV_TOKEN="${PNIX_TOKEN:-}"
OPT_TOKEN=""
OPT_FROM_TOKEN=""
ROTATE_TOKEN=false
MODE_SNAPSHOT=false
MODE_META=false
DO_ALL=false
DRY_RUN=false
ASSUME_YES=false
POSITIONAL=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h | --help)
      show_help "$(basename "$0")" ""
      exit 0
      ;;
    -a | --all)
      DO_ALL=true
      shift
      ;;
    -n | --dry-run)
      DRY_RUN=true
      shift
      ;;
    -y | --yes | --assume-yes | --no-confirm)
      ASSUME_YES=true
      shift
      ;;
    --token | --token=*)
      _token_shift=0
      pnix_cli_parse_token OPT_TOKEN _token_shift msg.recover_token_needs_value msg.recover_bad_token "$@" || exit 1
      shift "$_token_shift"
      ;;
    --rotate-token)
      ROTATE_TOKEN=true
      shift
      ;;
    --snapshot)
      MODE_SNAPSHOT=true
      shift
      ;;
    --meta)
      MODE_META=true
      shift
      ;;
    --from-token | --from-token=*)
      case "$1" in
        --from-token)
          if [ "$#" -lt 2 ]; then
            log_err_t msg.rotate_from_token_needs_value
            exit 1
          fi
          OPT_FROM_TOKEN="$2"
          shift 2
          ;;
        *)
          OPT_FROM_TOKEN="${1#--from-token=}"
          shift
          ;;
      esac
      if ! pnix_token_is_valid "$OPT_FROM_TOKEN"; then
        log_err_t msg.recover_bad_token "$OPT_FROM_TOKEN"
        exit 1
      fi
      ;;
    --)
      shift
      POSITIONAL+=("$@")
      break
      ;;
    -*)
      log_err_t msg.unknown_option "$1"
      exit 1
      ;;
    *)
      POSITIONAL+=("$1")
      shift
      ;;
  esac
done

EXPLICIT_TOKEN="${OPT_TOKEN:-${ENV_TOKEN:-}}"

if [ "$ROTATE_TOKEN" != true ] && [ -n "$OPT_FROM_TOKEN" ]; then
  log_err_t msg.rotate_from_token_requires_rotate
  exit 1
fi
if [ "$ROTATE_TOKEN" = true ] && [ -n "$OPT_TOKEN" ]; then
  log_err_t msg.rotate_token_conflict
  exit 1
fi
if [ "$MODE_SNAPSHOT" = true ] && [ "$MODE_META" = true ]; then
  log_err_t msg.recover_mode_conflict
  exit 1
fi
if [ "$ROTATE_TOKEN" = true ] && { [ "$MODE_SNAPSHOT" = true ] || [ "$MODE_META" = true ]; }; then
  log_err_t msg.recover_mode_rotate_conflict
  exit 1
fi

if [ "$DRY_RUN" = true ]; then
  pnix_workspace_ensure --best-effort --no-token
  if pnix_state_prepare > /dev/null 2>&1; then
    pnix_state_lock || exit 1
  fi
else
  pnix_workspace_ensure || exit 1
  pnix_state_lock || exit 1
fi

pnix_workspace_warn_flat_dirs

LOCAL_PROFILES="$(pnix_local_profiles_dir)"
LOCAL_CACHED="$(pnix_local_cached_dir)"
LOCAL_UNUSED="$(pnix_local_unused_dir)"
UPSTREAM_CACHED="$(pnix_upstream_cached_dir)"

# Print "<profile>\t<token>" for current-user packages installed under <token>.
# Packages owned by another UID (Cases C and D) are never selected.
rotate_collect_rows() {
  local old_tok="$1" cur_uid pkg prof tok uid
  local -A seen=()
  cur_uid="$(pnix_current_uid)"
  while IFS=$'\t' read -r pkg prof tok uid _ _; do
    [ -n "$pkg" ] || continue
    pnix_stage_parent "$pkg" > /dev/null 2>&1 && continue
    [ "$tok" = "$old_tok" ] || continue
    pnix_uid_is_other_user "${uid:--}" "$cur_uid" && continue
    if [ -z "$prof" ] || [ "$prof" = "-" ]; then
      prof="$(pnix_pkg_profile_from_name "$pkg" 2> /dev/null || true)"
    fi
    [ -n "$prof" ] || continue
    [ -n "${seen[$prof]:-}" ] && continue
    seen["$prof"]=1
    printf '%s\t%s\n' "$prof" "$tok"
  done < <(pnix_list_installed_tsv || true)
}

# Print the conf to rebuild <name> from: the installed snapshot when it is
# valid for <token>, otherwise the current profile definition.
rotate_conf_for() {
  local name="$1" tok="$2" dir
  dir="$(pnix_snapshot_installed_dir "$name" 2> /dev/null || true)"
  if [ -n "$dir" ] && [ "$(pnix_snapshot_status "$name" "$tok")" = "valid" ] \
    && [ -f "${dir}/${name}.conf" ]; then
    printf '%s\n' "${dir}/${name}.conf"
    return 0
  fi
  pnix_resolve_conf "$name" "$LOCAL_PROFILES" "$LOCAL_CACHED" "$UPSTREAM_CACHED"
}

# Move one profile from <old_tok> to <new_tok> without running hooks.
rotate_one() {
  local name="$1" old_tok="$2" new_tok="$3" conf="$4"
  local old_pkg new_pkg
  old_pkg="$(pnix_pkg_name "$name" "$old_tok")" || return 1
  new_pkg="$(pnix_pkg_name "$name" "$new_tok")" || return 1
  if ! PNIX_TOKEN="$old_tok" PNIX_NO_HOOKS=1 PNIX_SKIP_GC=1 \
    PNIX_KEEP_PROFILE_STATE=1 PNIX_NO_PROMPT=1 PNIX_STATE_LOCK_HELD=1 \
    PNIX_SELF_UPDATE_CHECK=0 \
    "$PNIX_ROOT/bin/pnix-remove.sh" --no-hooks --no-cleanup -y "$name"; then
    log_err_t msg.rotate_remove_failed "$name" "$old_pkg"
    return 1
  fi
  if ! PNIX_TOKEN="$new_tok" PNIX_NO_HOOKS=1 PNIX_PRESERVE_SNAPSHOT=1 \
    PNIX_SKIP_PROFILE_STATE=1 PNIX_NO_PROMPT=1 PNIX_STATE_LOCK_HELD=1 \
    PNIX_SELF_UPDATE_CHECK=0 \
    "$PNIX_ROOT/bin/pnix-install.sh" --no-hooks -y -f "$conf"; then
    log_err_t msg.rotate_install_failed "$name" "$new_pkg" "$conf"
    return 1
  fi
  pnix_snapshot_retoken "$name" "$new_tok" "$new_pkg" \
    || log_warn_t msg.rotate_snapshot_meta_failed "$name"
  log_info_t msg.rotate_done "$name" "$old_pkg" "$new_pkg"
}

# Rotate the ownership token: plan, confirm, store the new token, then move
# every current-user package from the old token to the new one.
run_token_rotation() {
  local old_tok new_tok name conf rc=0
  local -a names=()
  old_tok="${OPT_FROM_TOKEN:-$(pnix_token 2> /dev/null || true)}"
  if [ -z "$old_tok" ]; then
    log_err_t msg.rotate_no_token
    return 1
  fi
  if ! pnix_token_is_valid "$old_tok"; then
    log_err_t msg.recover_bad_token "$old_tok"
    return 1
  fi
  while IFS=$'\t' read -r name _; do
    [ -n "$name" ] && names+=("$name")
  done < <(rotate_collect_rows "$old_tok")
  new_tok="$(pnix_token_generate_unique)" || {
    log_err_t msg.token_generate_failed
    return 1
  }

  if [ ${#names[@]} -eq 0 ]; then
    log_warn_t msg.rotate_no_packages "$old_tok"
  else
    log_info_t msg.rotate_plan_header "$old_tok" "$new_tok" "${#names[@]}"
    for name in "${names[@]}"; do
      conf="$(rotate_conf_for "$name" "$old_tok" || true)"
      if [ -z "$conf" ]; then
        log_err_t msg.recover_no_definition "$name"
        return 1
      fi
      if [ "$DRY_RUN" = true ]; then
        log_info_t msg.rotate_would "$name" \
          "$(pnix_pkg_name "$name" "$old_tok")" \
          "$(pnix_pkg_name "$name" "$new_tok")" "$conf"
      fi
    done
  fi

  if [ "$DRY_RUN" = true ]; then
    return 0
  fi
  if [ "$ASSUME_YES" != true ]; then
    if ! pnix_is_interactive; then
      log_err_t msg.rotate_needs_yes
      return 1
    fi
    if ! pnix_ui_confirm --default no \
      --prompt "$(pnix_msg msg.ui_rotate_confirm "$old_tok" "$new_tok" "${#names[@]}")"; then
      log_info_t msg.rotate_cancelled
      return 0
    fi
  fi

  pnix_token_write "$new_tok" "$(pnix_iso_now)" || return 1
  log_info_t msg.rotate_token_updated "$new_tok" "$(pnix_state_file)"
  if [ ${#names[@]} -eq 0 ]; then
    return 0
  fi
  for name in "${names[@]}"; do
    conf="$(rotate_conf_for "$name" "$old_tok" || true)"
    if [ -z "$conf" ] || ! rotate_one "$name" "$old_tok" "$new_tok" "$conf"; then
      rc=1
      log_err_t msg.rotate_partial_hint "$old_tok" "$new_tok"
      break
    fi
  done
  if [ "$rc" -eq 0 ]; then
    log_info_t msg.rotate_gc_hint
  fi
  return "$rc"
}

if [ "$ROTATE_TOKEN" = true ]; then
  run_token_rotation
  exit $?
fi

CAND_FILE=""
trap 'rm -f "${CAND_FILE:-}"' EXIT

declare -A INSTALLED_TOK=() INSTALLED_MULTI=() INSTALLED_ALL=() INSTALLED_META_MISSING=()

# Mark "<profile>:<token>" entries whose main package or any installed -rN
# stage helper is missing its package-owned .meta descriptor.
collect_missing_meta() {
  local cur_uid pkg prof tok uid meta_file key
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
      key="${prof}:${tok}"
      INSTALLED_META_MISSING["$key"]=1
    fi
  done < <(pnix_list_installed_tsv || true)
}

pkg_needs_meta() {
  local name="$1" tok="$2" key
  key="${name}:${tok}"
  [ -n "${INSTALLED_META_MISSING[$key]:-}" ]
}

# Collect installed own/legacy pnix packages (A, F, B, E; always excludes C/D).
collect_installed_profiles() {
  local cur_tok i name tok
  cur_tok="${EXPLICIT_TOKEN:-$(pnix_token 2> /dev/null || true)}"
  pnix_ownership_inventory "" "$cur_tok"

  for i in "${!PNIX_INV_AF_PROFS[@]}"; do
    name="${PNIX_INV_AF_PROFS[$i]}"
    tok="${PNIX_INV_AF_TOKS[$i]}"
    [ -n "$name" ] && [ -n "$tok" ] && [ "$tok" != "-" ] || continue
    INSTALLED_TOK["$name"]="$tok"
    INSTALLED_ALL["$name"]=1
  done

  [ -z "$EXPLICIT_TOKEN" ] || {
    collect_missing_meta
    return 0
  }

  for i in "${!PNIX_INV_BE_PROFS[@]}"; do
    name="${PNIX_INV_BE_PROFS[$i]}"
    tok="${PNIX_INV_BE_TOKS[$i]}"
    [ -n "$name" ] && [ -n "$tok" ] && [ "$tok" != "-" ] || continue
    # Current-token packages (A/F) take priority over B/E sharing the same name.
    if [ -n "${INSTALLED_TOK[$name]:-}" ] && [ "${INSTALLED_TOK[$name]}" = "$cur_tok" ]; then
      continue
    fi
    if [ -z "${INSTALLED_TOK[$name]:-}" ]; then
      INSTALLED_TOK["$name"]="$tok"
      INSTALLED_ALL["$name"]=1
    elif [ "${INSTALLED_TOK[$name]}" != "$tok" ]; then
      case " ${INSTALLED_MULTI[$name]:-${INSTALLED_TOK[$name]}} " in
        *" $tok "*) ;;
        *) INSTALLED_MULTI["$name"]="${INSTALLED_MULTI[$name]:-${INSTALLED_TOK[$name]}} $tok" ;;
      esac
    fi
  done
  collect_missing_meta
}

# Print installed snapshot names that fail validation.
broken_snapshot_names() {
  local root dir name
  root="$(pnix_state_distro_dir 2> /dev/null || true)/installed"
  [ -d "$root" ] || return 0
  for dir in "$root"/*; do
    [ -d "$dir" ] || continue
    name="$(basename "$dir")"
    [ "$(pnix_snapshot_status "$name")" = "valid" ] || printf '%s\n' "$name"
  done
}

# Print installed profile names that need recovery for the active mode.
invalid_installed_names() {
  local name tok snap_ok=0 meta_missing=0
  for name in "${!INSTALLED_ALL[@]}"; do
    tok="${INSTALLED_TOK[$name]:-}"
    snap_ok=0
    [ "$(pnix_snapshot_status "$name" "$tok")" = "valid" ] && snap_ok=1
    meta_missing=0
    pkg_needs_meta "$name" "$tok" && meta_missing=1
    if [ "$MODE_META" = true ]; then
      [ "$meta_missing" -eq 1 ] && printf '%s\n' "$name"
    elif [ "$MODE_SNAPSHOT" = true ]; then
      [ "$snap_ok" -eq 0 ] && printf '%s\n' "$name"
    else
      if [ "$snap_ok" -eq 0 ] || [ "$meta_missing" -eq 1 ]; then
        printf '%s\n' "$name"
      fi
    fi
  done
}

collect_installed_profiles

CANDIDATES=()
if [ ${#POSITIONAL[@]} -gt 0 ]; then
  CANDIDATES=("${POSITIONAL[@]}")
elif [ "$DO_ALL" = true ]; then
  while IFS= read -r name; do
    [ -n "$name" ] && CANDIDATES+=("$name")
  done < <(
    {
      for name in "${!INSTALLED_ALL[@]}"; do
        printf '%s\n' "$name"
      done
      broken_snapshot_names
    } | LC_ALL=C sort -u
  )
else
  if pnix_ui_enabled; then
    while IFS= read -r name; do
      [ -n "$name" ] && CANDIDATES+=("$name")
    done < <(
      {
        broken_snapshot_names
        invalid_installed_names
      } | LC_ALL=C sort -u
    )
    if [ ${#CANDIDATES[@]} -gt 0 ]; then
      CAND_FILE="$(mktemp "${TMPDIR:-/tmp}/pnix-recover-cands.XXXXXX")"
      printf '%s\n' "${CANDIDATES[@]}" > "$CAND_FILE"
      if PICKED="$(pnix_pick_profiles --candidates-file "$CAND_FILE" --frontend recover --multi \
        --prompt "$(pnix_msg msg.ui_recover_pick)")"; then
        mapfile -t CANDIDATES <<< "$PICKED"
      else
        CANDIDATES=()
      fi
      rm -f "$CAND_FILE"
      CAND_FILE=""
    fi
  fi
fi

if [ ${#CANDIDATES[@]} -eq 0 ]; then
  log_info_t msg.recover_no_candidates
  exit 0
fi

if [ "$DRY_RUN" != true ] && [ "$ASSUME_YES" != true ]; then
  if ! pnix_is_interactive; then
    log_err_t msg.recover_needs_yes
    exit 1
  fi
fi

# Explain every directory/file checked when a profile definition cannot be found.
report_missing_definition() {
  local name="$1" local_root dir cand
  local -A seen_dir=()
  local_root="$(pnix_local_profiles_root)"
  log_err_t msg.recover_no_definition "$name"
  log_err_t msg.recover_searched_header "$name"
  for dir in "$LOCAL_PROFILES" "$LOCAL_CACHED" "$UPSTREAM_CACHED"; do
    [ -n "$dir" ] && [ -z "${seen_dir[$dir]:-}" ] || continue
    seen_dir["$dir"]=1
    log_err_t msg.recover_searched_path "${dir}/${name}/${name}.conf"
    log_err_t msg.recover_searched_path "${dir}/${name}.conf"
  done
  for dir in "${local_root}/cached_profiles" "${local_root}/profiles"; do
    if [ -d "${dir}/${name}" ]; then
      log_warn_t msg.recover_hint_flat_path "${dir}/${name}" "${dir}/${PNIX_DISTRO}/${name}"
    elif [ -f "${dir}/${name}.conf" ]; then
      log_warn_t msg.recover_hint_flat_path "${dir}/${name}.conf" "${dir}/${PNIX_DISTRO}/${name}.conf"
    fi
  done
  for cand in "${LOCAL_UNUSED}/${name}/${name}.conf" "${LOCAL_UNUSED}/${name}.conf"; do
    if [ -f "$cand" ]; then
      log_warn_t msg.recover_hint_unused "$cand" "$LOCAL_CACHED"
      break
    fi
  done
}

# Rebuild and reinstall package-owned .meta strictly from a valid snapshot.
recover_meta_only() {
  local name="$1" pkg="$2" pkg_tok="$3" snap_dir snap_conf driver
  snap_dir="$(pnix_snapshot_installed_dir "$name" 2> /dev/null || true)"
  snap_conf="${snap_dir}/${name}.conf"
  if [ -z "$snap_dir" ] \
    || [ "$(pnix_snapshot_status "$name" "$pkg_tok")" != "valid" ] \
    || [ ! -f "$snap_conf" ]; then
    log_err_t msg.recover_meta_needs_snapshot "$name"
    return 1
  fi
  if [ "$DRY_RUN" = true ]; then
    log_info_t msg.recover_meta_would "$name" "$pkg" "$pkg_tok" "$snap_conf"
    return 0
  fi
  driver="${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-install.sh"
  if ! PNIX_META_ONLY=1 PNIX_TOKEN="$pkg_tok" PNIX_NO_HOOKS=1 \
    PNIX_PRESERVE_SNAPSHOT=1 PNIX_STATE_LOCK_HELD=1 \
    PNIX_SELF_UPDATE_CHECK=0 \
    "$driver" "$snap_conf"; then
    log_err_t msg.recover_meta_failed "$name" "$pkg"
    return 1
  fi
  log_info_t msg.recover_meta_done "$name" "$pkg" "$pkg_tok" "$snap_conf"
  return 0
}

# Rebuild one snapshot from the current profile definition and/or recover its
# package-owned .meta from the valid snapshot.
recover_one() {
  local name="$1" conf installed pkg pkg_tok hooks staging
  local snap_valid=false needs_meta=false
  installed="$(pnix_snapshot_installed_dir "$name")" || return 1
  if [ -n "${INSTALLED_MULTI[$name]:-}" ]; then
    log_err_t msg.recover_multi_token "$name" "${INSTALLED_MULTI[$name]}"
    return 1
  fi
  pkg_tok="${INSTALLED_TOK[$name]:-}"
  if [ -z "$pkg_tok" ]; then
    if [ -n "$EXPLICIT_TOKEN" ]; then
      log_warn_t msg.recover_not_installed_token "$name" "$EXPLICIT_TOKEN"
    else
      log_warn_t msg.recover_not_installed "$name"
    fi
    return 0
  fi
  pkg="$(pnix_pkg_name "$name" "$pkg_tok")" || return 1
  [ "$(pnix_snapshot_status "$name" "$pkg_tok")" = "valid" ] && snap_valid=true
  pkg_needs_meta "$name" "$pkg_tok" && needs_meta=true

  # --meta strictly requires an already-valid snapshot; never fall back.
  if [ "$MODE_META" = true ]; then
    if [ "$needs_meta" != true ]; then
      log_info_t msg.recover_meta_skip_valid "$name"
      return 0
    fi
    recover_meta_only "$name" "$pkg" "$pkg_tok"
    return $?
  fi

  if [ "$MODE_SNAPSHOT" = true ]; then
    if [ "$snap_valid" = true ]; then
      log_info_t msg.recover_skip_valid "$name"
      return 0
    fi
  elif [ "$snap_valid" = true ] && [ "$needs_meta" != true ]; then
    log_info_t msg.recover_skip_valid "$name"
    return 0
  fi

  if [ "$snap_valid" != true ]; then
    conf="$(pnix_resolve_conf "$name" "$LOCAL_PROFILES" "$LOCAL_CACHED" "$UPSTREAM_CACHED" || true)"
    if [ -z "$conf" ]; then
      report_missing_definition "$name"
      return 1
    fi
    if ! pnix_conf_validate --require-fields "$conf"; then
      log_err_t msg.recover_invalid_definition "$name"
      return 1
    fi
    if [ "$(basename "$(dirname "$conf")")" = "$(pnix_conf_stem "$conf")" ] \
      && ! pnix_profile_validate "$(dirname "$conf")"; then
      log_err_t msg.recover_invalid_definition "$name"
      return 1
    fi
    hooks="$(pnix_conf_hooks "$conf")" || return 1
    if [ -f "$hooks" ] && { ! pnix_file_is_text "$hooks" || ! pnix_bash_syntax_ok "$hooks"; }; then
      log_err_t msg.recover_invalid_definition "$name"
      return 1
    fi
    if pnix_snapshot_duplicate_owned "$conf" "$name" > /dev/null; then
      log_err_t msg.recover_owned_conflict "$name"
      return 1
    fi
    if [ "$DRY_RUN" = true ]; then
      log_info_t msg.recover_would "$name" "$pkg" "$pkg_tok" "$conf"
      if [ "$MODE_SNAPSHOT" != true ] && [ "$needs_meta" = true ]; then
        log_info_t msg.recover_meta_would_after_snap "$name" "$pkg" "$pkg_tok"
      fi
      return 0
    fi
    staging="$(pnix_snapshot_staging_dir "$name")" || return 1
    # Build the replacement before touching the old snapshot, so a failed write
    # leaves the installed snapshot in place.
    if ! pnix_snapshot_write "$conf" "$pkg" "$pkg_tok" 1; then
      pnix_snapshot_rm "$staging" || true
      log_err_t msg.snapshot_failed "$name"
      return 1
    fi
    if [ -d "$installed" ]; then
      if ! pnix_snapshot_quarantine "$name" > /dev/null; then
        pnix_snapshot_rm "$staging" || true
        return 1
      fi
      log_info_t msg.recover_quarantined "$name" "$(pnix_snapshot_broken_root)"
    fi
    if ! pnix_snapshot_commit "$name"; then
      pnix_snapshot_rm "$staging" || true
      log_err_t msg.snapshot_failed "$name"
      return 1
    fi
    log_info_t msg.recover_done "$name" "$pkg" "$pkg_tok" "$conf"
  fi

  if [ "$MODE_SNAPSHOT" != true ] && [ "$needs_meta" = true ]; then
    recover_meta_only "$name" "$pkg" "$pkg_tok"
    return $?
  fi
  return 0
}

if [ "$DRY_RUN" != true ] && [ "$ASSUME_YES" != true ]; then
  for name in "${CANDIDATES[@]}"; do
    [ -n "$name" ] || continue
    printf '  - %s\n' "$name"
  done
  if ! pnix_ui_confirm --default no \
    --prompt "$(pnix_msg msg.ui_recover_batch_confirm "${#CANDIDATES[@]}")"; then
    log_info_t msg.ui_cancelled
    exit 0
  fi
fi

EXIT_CODE=0
for name in "${CANDIDATES[@]}"; do
  [ -n "$name" ] || continue
  if ! recover_one "$name"; then
    EXIT_CODE=1
  fi
done

exit "$EXIT_CODE"
