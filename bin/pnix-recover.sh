#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

# ------------------------------------------------------------------------------
# 1. LOCATE PROJECT ROOT (resolve symlinks)
# ------------------------------------------------------------------------------
SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
  DIR="$(cd -P "$(dirname "$SOURCE")" > /dev/null 2>&1 && pwd)"
  SOURCE="$(readlink "$SOURCE")"
  [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
PNIX_ROOT="$(cd -P "$(dirname "$SOURCE")/.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

# ------------------------------------------------------------------------------
# 2. LOAD SHARED LIBRARIES
# ------------------------------------------------------------------------------
# shellcheck source=../utils/detect.sh
. "${PNIX_ROOT}/utils/detect.sh"
# shellcheck source=../utils/common.sh
. "${PNIX_ROOT}/utils/common.sh"
# shellcheck source=../utils/list.sh
. "${PNIX_ROOT}/utils/list.sh"
# shellcheck source=../utils/profile-picker.sh
. "${PNIX_ROOT}/utils/profile-picker.sh"

# ------------------------------------------------------------------------------
# 3. DETECT ENVIRONMENT
# ------------------------------------------------------------------------------
pnix_detect_env
pnix_trap_errors
pnix_header_show "$@"
pnix_self_update_autocheck "$@"
pnix_require_nonroot || exit 1

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help "$(basename "$0")" ""
  exit 0
fi

# ------------------------------------------------------------------------------
# 4. ARGUMENT PARSING
# ------------------------------------------------------------------------------
ENV_TOKEN="${PNIX_TOKEN:-}"
OPT_TOKEN=""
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
    --token)
      [ "$#" -ge 2 ] || {
        log_err_t msg.recover_token_needs_value
        exit 1
      }
      OPT_TOKEN="$2"
      shift 2
      ;;
    --token=*)
      OPT_TOKEN="${1#--token=}"
      shift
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

if [ -n "$OPT_TOKEN" ] && ! pnix_token_is_valid "$OPT_TOKEN"; then
  log_err_t msg.recover_bad_token "$OPT_TOKEN"
  exit 1
fi
EXPLICIT_TOKEN="${OPT_TOKEN:-${ENV_TOKEN:-}}"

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

CAND_FILE=""
trap 'rm -f "${CAND_FILE:-}"' EXIT

declare -A INSTALLED_TOK=() INSTALLED_MULTI=() INSTALLED_ALL=()

# Collect installed own/legacy pnix packages (A, F, B, E; always excludes C/D).
collect_installed_profiles() {
  local cur_tok pkg name tok status
  cur_tok="${EXPLICIT_TOKEN:-$(pnix_token 2> /dev/null || true)}"

  if [ -n "$cur_tok" ]; then
    while IFS= read -r pkg; do
      [ -n "$pkg" ] || continue
      case "$pkg" in
        "pnix-${cur_tok}-"*)
          name="${pkg#"pnix-${cur_tok}-"}"
          [ -n "$name" ] || continue
          INSTALLED_TOK["$name"]="$cur_tok"
          INSTALLED_ALL["$name"]=1
          ;;
      esac
    done < <(PNIX_TOKEN="$cur_tok" "$PNIX_ROOT/bin/pnix-list.sh" --installed --pkg-names 2> /dev/null || true)
  fi

  [ -z "$EXPLICIT_TOKEN" ] || return 0

  while IFS=$'\t' read -r _ status _ name tok _ _ _ _ _ _ _; do
    [ -n "$name" ] || continue
    case "$status" in
      old-token | legacy-token) ;;
      *) continue ;;
    esac
    [ -n "$tok" ] && [ "$tok" != "-" ] || continue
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
  done < <(pnix_list_unified_rows "$PNIX_DISTRO" "available" "0" "" "installed" 2> /dev/null || true)
}

# Print installed snapshot names that fail validation.
broken_snapshot_names() {
  local root dir
  root="$(pnix_state_distro_dir 2> /dev/null || true)/installed"
  [ -d "$root" ] || return 0
  for dir in "$root"/*; do
    [ -d "$dir" ] || continue
    pnix_snapshot_validate "$dir" > /dev/null 2>&1 || basename "$dir"
  done
}

# Print installed profile names whose snapshot is missing or invalid.
invalid_installed_names() {
  local name installed
  for name in "${!INSTALLED_ALL[@]}"; do
    installed="$(pnix_snapshot_installed_dir "$name" 2> /dev/null || true)"
    if [ -z "$installed" ] || [ ! -d "$installed" ] \
      || ! pnix_snapshot_validate "$installed" > /dev/null 2>&1; then
      printf '%s\n' "$name"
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
      if PICKED="$(pnix_pick_profiles --candidates-file "$CAND_FILE" --multi \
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

# Rebuild one snapshot from the current profile definition.
recover_one() {
  local name="$1" conf installed broken_root pkg pkg_tok
  installed="$(pnix_snapshot_installed_dir "$name")" || return 1
  if [ -d "$installed" ] && pnix_snapshot_validate "$installed" > /dev/null 2>&1; then
    log_info_t msg.recover_skip_valid "$name"
    return 0
  fi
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
  conf="$(pnix_resolve_conf "$name" "$LOCAL_PROFILES" "$LOCAL_CACHED" "$UPSTREAM_CACHED" || true)"
  if [ -z "$conf" ]; then
    report_missing_definition "$name"
    return 1
  fi
  if ! pnix_conf_validate "$conf"; then
    log_err_t msg.recover_invalid_definition "$name"
    return 1
  fi
  if pnix_snapshot_duplicate_owned "$conf" "$name" > /dev/null; then
    log_err_t msg.recover_owned_conflict "$name"
    return 1
  fi
  pkg="$(pnix_pkg_name "$name" "$pkg_tok")" || return 1
  if [ "$DRY_RUN" = true ]; then
    log_info_t msg.recover_would "$name" "$pkg" "$pkg_tok" "$conf"
    return 0
  fi
  if [ "$ASSUME_YES" != true ]; then
    if ! pnix_ui_confirm --default no \
      --prompt "$(pnix_msg msg.ui_recover_profile "$name")"; then
      log_info_t msg.recover_skipped "$name"
      return 0
    fi
  fi
  if [ -d "$installed" ]; then
    broken_root="$(pnix_snapshot_broken_root)" || return 1
    mkdir -p "$broken_root" || return 1
    chmod -R u+w "$installed" 2> /dev/null || true
    mv "$installed" "${broken_root}/${name}.$(date +%s)" || return 1
    log_info_t msg.recover_quarantined "$name" "$broken_root"
  fi
  pnix_snapshot_write "$conf" "$pkg" "$pkg_tok" 1 || {
    log_err_t msg.snapshot_failed "$name"
    return 1
  }
  pnix_snapshot_commit "$name" || {
    log_err_t msg.snapshot_failed "$name"
    return 1
  }
  log_info_t msg.recover_done "$name" "$pkg" "$pkg_tok" "$conf"
  return 0
}

EXIT_CODE=0
for name in "${CANDIDATES[@]}"; do
  [ -n "$name" ] || continue
  if ! recover_one "$name"; then
    EXIT_CODE=1
  fi
done

exit "$EXIT_CODE"
