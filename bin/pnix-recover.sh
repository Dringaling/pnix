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
    --)
      shift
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

pnix_state_prepare || exit 1
pnix_state_lock || exit 1

TOKEN="$(pnix_token)" || {
  log_err_t msg.no_ownership_token_in_run_pnix "$(pnix_state_file)"
  exit 1
}

LOCAL_CACHED="$(pnix_local_cached_dir)"
UPSTREAM_CACHED="$(pnix_upstream_cached_dir)"

INSTALLED_LIST="$(mktemp "${TMPDIR:-/tmp}/pnix-recover-XXXXXX")"
CAND_FILE=""
trap 'rm -f "$INSTALLED_LIST" "${CAND_FILE:-}"' EXIT

# Print the profile names of installed pnix metapackages.
installed_profile_names() {
  local pkg prefix="pnix-${TOKEN}-"
  "$PNIX_ROOT/bin/pnix-list.sh" --installed 2> /dev/null \
    | awk 'NR > 2 { print $1 }' \
    | while IFS= read -r pkg; do
      case "$pkg" in
        "$prefix"*) printf '%s\n' "${pkg#"$prefix"}" ;;
      esac
    done
}

# Print installed snapshot names that fail validation.
broken_snapshot_names() {
  local root dir
  root="$(pnix_state_distro_dir)/installed"
  [ -d "$root" ] || return 0
  for dir in "$root"/*; do
    [ -d "$dir" ] || continue
    pnix_snapshot_validate "$dir" > /dev/null 2>&1 || basename "$dir"
  done
}

installed_profile_names > "$INSTALLED_LIST"

CANDIDATES=()
if [ ${#POSITIONAL[@]} -gt 0 ]; then
  CANDIDATES=("${POSITIONAL[@]}")
elif [ "$DO_ALL" = true ]; then
  while IFS= read -r name; do
    [ -n "$name" ] && CANDIDATES+=("$name")
  done < <(
    {
      cat "$INSTALLED_LIST"
      broken_snapshot_names
    } | LC_ALL=C sort -u
  )
else
  if pnix_ui_enabled; then
    while IFS= read -r name; do
      [ -n "$name" ] && CANDIDATES+=("$name")
    done < <(broken_snapshot_names)
    if [ ${#CANDIDATES[@]} -eq 0 ]; then
      while IFS= read -r name; do
        [ -n "$name" ] && CANDIDATES+=("$name")
      done < <(cat "$INSTALLED_LIST")
    fi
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

# Rebuild one snapshot from the current profile definition.
recover_one() {
  local name="$1" conf installed broken_root pkg
  installed="$(pnix_snapshot_installed_dir "$name")" || return 1
  if [ -d "$installed" ] && pnix_snapshot_validate "$installed" > /dev/null 2>&1; then
    log_info_t msg.recover_skip_valid "$name"
    return 0
  fi
  if ! grep -Fxq -- "$name" "$INSTALLED_LIST"; then
    log_warn_t msg.recover_not_installed "$name"
    return 0
  fi
  conf="$(pnix_resolve_conf "$name" "" "$LOCAL_CACHED" "$UPSTREAM_CACHED" || true)"
  if [ -z "$conf" ]; then
    log_err_t msg.recover_no_definition "$name"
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
  if [ "$DRY_RUN" = true ]; then
    log_info_t msg.recover_would "$name" "$conf"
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
  pkg="$(pnix_pkg_name "$name" "$TOKEN")" || return 1
  pnix_snapshot_write "$conf" "$pkg" "$TOKEN" 1 || {
    log_err_t msg.snapshot_failed "$name"
    return 1
  }
  pnix_snapshot_commit "$name" || {
    log_err_t msg.snapshot_failed "$name"
    return 1
  }
  log_info_t msg.recover_done "$name"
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
