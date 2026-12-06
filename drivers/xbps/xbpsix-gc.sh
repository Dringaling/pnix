#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

# ------------------------------------------------------------------------------
# 1. LOCATE PROJECT DIRECTORY & LOAD LIBRARIES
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

# Test hook: record the arguments this driver was invoked with so tests can
# assert on what pnix-gc forwarded (mirrors the xbps-remove mock behavior).
if [ -n "${BATS_TEST_TMPDIR:-}" ]; then
  printf 'xbpsix-gc %s\n' "$*" >> "${BATS_TEST_TMPDIR}/backend-args"
fi

# ------------------------------------------------------------------------------
# 2. PARSE ARGUMENTS
# ------------------------------------------------------------------------------
ACTIVE_LIST=""
DRY_RUN=false
FORCE=false
TARGET_TOKEN=""
ASSUME_YES=false
ASSUME_NO=false

for arg in "$@"; do
  case "$arg" in
    --active-list=*)
      ACTIVE_LIST="${arg#--active-list=}"
      ;;
    --token=*)
      TARGET_TOKEN="${arg#--token=}"
      ;;
    -n | --dry-run)
      DRY_RUN=true
      ;;
    -f | --force)
      FORCE=true
      ;;
    -y | --yes | --assume-yes | --no-confirm)
      ASSUME_YES=true
      ;;
    --assume-no)
      ASSUME_NO=true
      ;;
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    *)
      log_err_t msg.unrecognized_option "$arg"
      exit 1
      ;;
  esac
done

if [ "$ASSUME_YES" = true ] && [ "$ASSUME_NO" = true ]; then
  log_warn_t msg.y_yes_assume_yes_no_confirm_2
fi

TOKEN="$(pnix_token)" || {
  log_err_t msg.no_ownership_token_in_run_pnix "$(pnix_state_file)"
  exit 1
}

if [ -n "$TARGET_TOKEN" ]; then
  if [ "$FORCE" = true ]; then
    log_err_t msg.gc_force_token_conflict
    exit 1
  fi
  if ! pnix_token_is_valid "$TARGET_TOKEN"; then
    log_err_t msg.gc_invalid_token "$TARGET_TOKEN"
    exit 1
  fi
  if [ "$TARGET_TOKEN" = "$TOKEN" ]; then
    log_err_t msg.gc_token_is_current "$TARGET_TOKEN"
    exit 1
  fi
fi

CURRENT_UID="$(pnix_current_uid)"

# Returns 0 when the user agrees, 1 otherwise. Precedence:
#   --assume-no (always no) > -y/--yes/--assume-yes/--no-confirm (always yes)
#   > prompt (default no).
# PNIX_NO_PROMPT=1 skips the prompt and answers "no" (safe).
pnix_gc_confirm() {
  local prompt="$1"
  if [ "$ASSUME_NO" = true ]; then
    return 1
  fi
  if [ "$ASSUME_YES" = true ]; then
    return 0
  fi
  if [ "${PNIX_NO_PROMPT:-0}" = "1" ]; then
    return 1
  fi
  pnix_ui_confirm --default no --prompt "$prompt"
}

# Read a .meta key for <pkg>, falling back to its parent when <pkg> is a -rN helper.
_gc_pkg_meta_get() {
  local pkg="$1" key="$2" parent
  if pnix_pkg_meta_get "$pkg" "$key" 2> /dev/null; then
    return 0
  fi
  if parent="$(pnix_stage_parent "$pkg" 2> /dev/null)"; then
    pnix_pkg_meta_get "$parent" "$key" 2> /dev/null && return 0
  fi
  return 1
}

# Print a grouped summary of skipped foreign-token packages.
_gc_print_foreign_summary() {
  local ftok sample owner_uid owner_user created count
  while IFS= read -r ftok; do
    [ -n "$ftok" ] || continue
    count="${FOREIGN_COUNT[$ftok]}"
    sample="${FOREIGN_SAMPLE[$ftok]}"
    owner_uid="$(_gc_pkg_meta_get "$sample" OWNER_UID || true)"
    owner_user="$(_gc_pkg_meta_get "$sample" OWNER_USER || true)"
    created="$(_gc_pkg_meta_get "$sample" TOKEN_CREATED || true)"
    [ -n "$created" ] || created="?"
    if [ -n "$owner_uid" ] && [ "$owner_uid" = "$CURRENT_UID" ]; then
      pnix_msg msg.gc_foreign_same_user_item "$ftok" "$created" "$count"
    elif [ -n "$owner_uid" ]; then
      pnix_msg msg.gc_foreign_other_user_item "${owner_user:-?}" "$owner_uid" "$ftok" "$count"
    else
      pnix_msg msg.gc_foreign_unknown_item "$ftok" "$count"
    fi
  done < <(printf '%s\n' "${!FOREIGN_COUNT[@]}" | LC_ALL=C sort)
}

# Convert the active list into an associative array for fast lookup
declare -A ACTIVE_PACKAGES=()
for pkg in $ACTIVE_LIST; do
  ACTIVE_PACKAGES["$pkg"]=1
done

if [ "$DRY_RUN" = true ]; then
  echo "======================================================================"
  pnix_msg msg.dry_run_backend_simulation "${PNIX_BACKEND}"
  echo "======================================================================"
fi

# One database pass: list manual pkgvers once, strip every version once.
mapfile -t MANUAL_PKGVER < <(xbps-query -m 2> /dev/null || true)
MANUAL_NAMES=()
if [ ${#MANUAL_PKGVER[@]} -gt 0 ]; then
  mapfile -t MANUAL_NAMES < <(xbps-uhelper getpkgname "${MANUAL_PKGVER[@]}" 2> /dev/null || true)
fi

REMOVED_COUNT=0

# ------------------------------------------------------------------------------
# 3. COMPARE AND FIND STALE METAPACKAGES
# ------------------------------------------------------------------------------
if [ -n "$TARGET_TOKEN" ]; then
  pnix_msg msg.gc_token_target_header "$TARGET_TOKEN"
  TARGET_TO_REMOVE=()
  for pkg_name in "${MANUAL_NAMES[@]}"; do
    [ -n "$pkg_name" ] || continue
    ftok="$(pnix_pkg_token_from_name "$pkg_name" 2> /dev/null || true)"
    if [ "$ftok" = "$TARGET_TOKEN" ]; then
      TARGET_TO_REMOVE+=("$pkg_name")
    fi
  done

  if [ ${#TARGET_TO_REMOVE[@]} -eq 0 ]; then
    pnix_msg msg.gc_token_target_none "$TARGET_TOKEN"
  else
    sample="${TARGET_TO_REMOVE[0]}"
    owner_uid="$(_gc_pkg_meta_get "$sample" OWNER_UID || true)"
    owner_user="$(_gc_pkg_meta_get "$sample" OWNER_USER || true)"
    created="$(_gc_pkg_meta_get "$sample" TOKEN_CREATED || true)"
    [ -n "$created" ] || created="?"

    if [ -n "$owner_uid" ] && [ "$owner_uid" = "$CURRENT_UID" ]; then
      log_info_t msg.gc_token_target_same_user_info "$TARGET_TOKEN" "$created"
    elif [ -n "$owner_uid" ]; then
      log_warn_t msg.gc_token_target_other_user_warn "${owner_user:-?}" "$owner_uid" "$TARGET_TOKEN"
    else
      log_warn_t msg.gc_token_target_unknown_warn "$TARGET_TOKEN"
    fi

    if [ "$DRY_RUN" = true ]; then
      pnix_msg msg.gc_token_target_dry_run "${#TARGET_TO_REMOVE[@]}" "$TARGET_TOKEN"
      for pkg in "${TARGET_TO_REMOVE[@]}"; do
        echo "    - $pkg"
      done
      REMOVED_COUNT=${#TARGET_TO_REMOVE[@]}
    else
      for pkg in "${TARGET_TO_REMOVE[@]}"; do
        echo "    - $pkg"
      done
      if pnix_gc_confirm "$(pnix_msg msg.gc_token_target_confirm "${#TARGET_TO_REMOVE[@]}" "$TARGET_TOKEN")"; then
        pnix_msg msg.gc_token_target_removing "${#TARGET_TO_REMOVE[@]}" "$TARGET_TOKEN"
        elevate xbps-remove -y "${TARGET_TO_REMOVE[@]}"
        for pkg in "${TARGET_TO_REMOVE[@]}"; do
          pnix_record_del "$pkg" || log_warn_t msg.cannot_drop_the_build_record_for "$pkg"
        done
        REMOVED_COUNT=${#TARGET_TO_REMOVE[@]}
      else
        pnix_msg msg.gc_token_target_skipped "$TARGET_TOKEN"
      fi
    fi
  fi
else
  pnix_msg msg.1_2_comparing_metapackages_pnix_with "${TOKEN}"
  TO_REMOVE=()
  SAME_USER_FOREIGN=()
  declare -A FOREIGN_COUNT=()
  declare -A FOREIGN_SAMPLE=()
  FOREIGN_TOTAL=0

  for pkg_name in "${MANUAL_NAMES[@]}"; do
    [ -n "$pkg_name" ] || continue

    if pnix_pkg_name_matches "$pkg_name"; then
      # Pre-requisite helpers (-rN) belong to the profile they were built for.
      active=0
      if [[ -v ACTIVE_PACKAGES["$pkg_name"] ]]; then
        active=1
      else
        parent="$(pnix_stage_parent "$pkg_name" || true)"
        if [ -n "$parent" ] && [[ -v ACTIVE_PACKAGES["$parent"] ]]; then
          active=1
        fi
      fi
      if [ "$active" -eq 0 ]; then
        TO_REMOVE+=("$pkg_name")
      fi
      continue
    fi

    if pnix_pkg_name_matches "$pkg_name" any; then
      ftok="$(pnix_pkg_token_from_name "$pkg_name" 2> /dev/null || true)"
      [ -n "$ftok" ] || continue
      if [ "$FORCE" = true ]; then
        owner_uid="$(_gc_pkg_meta_get "$pkg_name" OWNER_UID || true)"
        if [ -n "$owner_uid" ] && [ "$owner_uid" = "$CURRENT_UID" ]; then
          SAME_USER_FOREIGN+=("$pkg_name")
          continue
        fi
      fi
      FOREIGN_COUNT["$ftok"]=$((${FOREIGN_COUNT[$ftok]:-0} + 1))
      if [ -z "${FOREIGN_SAMPLE[$ftok]:-}" ]; then
        FOREIGN_SAMPLE["$ftok"]="$pkg_name"
      fi
      FOREIGN_TOTAL=$((FOREIGN_TOTAL + 1))
      continue
    fi

    case "$pkg_name" in
      pnix-*) log_warn_t msg.skipping_pnix_like_name_with_a "$pkg_name" ;;
    esac
  done

  if [ ${#TO_REMOVE[@]} -gt 0 ]; then
    if [ "$DRY_RUN" = true ]; then
      pnix_msg msg.dry_run_would_remove_stale_metapackage_2 "${#TO_REMOVE[@]}"
      for pkg in "${TO_REMOVE[@]}"; do
        echo "    - $pkg"
      done
      REMOVED_COUNT=$((REMOVED_COUNT + ${#TO_REMOVE[@]}))
    else
      pnix_msg msg.removing_unmanaged_metapackage_s "${#TO_REMOVE[@]}"
      elevate xbps-remove -y "${TO_REMOVE[@]}"
      for pkg in "${TO_REMOVE[@]}"; do
        pnix_record_del "$pkg" || log_warn_t msg.cannot_drop_the_build_record_for "$pkg"
      done
      REMOVED_COUNT=$((REMOVED_COUNT + ${#TO_REMOVE[@]}))
    fi
  else
    pnix_msg msg.system_is_in_sync_no_stale
  fi

  if [ "$FORCE" = true ]; then
    if [ ${#SAME_USER_FOREIGN[@]} -gt 0 ]; then
      if [ "$DRY_RUN" = true ]; then
        pnix_msg msg.gc_force_same_user_dry_run "${#SAME_USER_FOREIGN[@]}"
        for pkg in "${SAME_USER_FOREIGN[@]}"; do
          echo "    - $pkg"
        done
        REMOVED_COUNT=$((REMOVED_COUNT + ${#SAME_USER_FOREIGN[@]}))
      else
        log_info_t msg.gc_force_same_user_header "${#SAME_USER_FOREIGN[@]}"
        for pkg in "${SAME_USER_FOREIGN[@]}"; do
          echo "    - $pkg"
        done
        if pnix_gc_confirm "$(pnix_msg msg.gc_force_same_user_confirm "${#SAME_USER_FOREIGN[@]}")"; then
          pnix_msg msg.removing_unmanaged_metapackage_s "${#SAME_USER_FOREIGN[@]}"
          elevate xbps-remove -y "${SAME_USER_FOREIGN[@]}"
          for pkg in "${SAME_USER_FOREIGN[@]}"; do
            pnix_record_del "$pkg" || log_warn_t msg.cannot_drop_the_build_record_for "$pkg"
          done
          REMOVED_COUNT=$((REMOVED_COUNT + ${#SAME_USER_FOREIGN[@]}))
        else
          pnix_msg msg.gc_force_same_user_skipped
        fi
      fi
    fi

    if [ "$FOREIGN_TOTAL" -gt 0 ]; then
      log_warn_t msg.gc_force_other_user_skipped "$FOREIGN_TOTAL"
      _gc_print_foreign_summary
    fi
  elif [ "$FOREIGN_TOTAL" -gt 0 ]; then
    log_warn_t msg.gc_foreign_summary_header "$FOREIGN_TOTAL"
    _gc_print_foreign_summary
    log_info_t msg.gc_foreign_clean_hint
  fi
fi

# ------------------------------------------------------------------------------
# 4. SCAN AND CLEAN ORPHAN LIBRARIES & CACHE
# ------------------------------------------------------------------------------
pnix_msg msg.2_2_checking_orphaned_packages_and_2
if [ "$DRY_RUN" = true ]; then
  mapfile -t CURRENT_ORPHANS < <(xbps-query -oO 2> /dev/null || true)
  if [ ${#CURRENT_ORPHANS[@]} -gt 0 ]; then
    pnix_msg msg.dry_run_current_orphan_packages_that
    for orph in "${CURRENT_ORPHANS[@]}"; do
      echo "    - $orph"
    done
  else
    pnix_msg msg.dry_run_no_orphaned_packages_currently
  fi

  if [ "$REMOVED_COUNT" -gt 0 ]; then
    pnix_msg msg.dry_run_note_after_the_metapackage "$REMOVED_COUNT"
    pnix_msg msg.dry_run_orphan_dependencies_note
  fi
  pnix_msg msg.dry_run_would_clean_the_download
else
  pnix_msg msg.cleaning_orphaned_packages_and_the_package
  elevate xbps-remove -yoO
fi

# ------------------------------------------------------------------------------
# 5. CLEAN THE XBPS-SRC WORKSPACE (ask unless -y/--assume-no)
# ------------------------------------------------------------------------------
SRC_DIR="$(pnix_setting PNIX_SRC_DIR "$HOME/void-packages")"
if [ -x "${SRC_DIR}/xbps-src" ]; then
  if [ "$DRY_RUN" = true ]; then
    pnix_msg msg.3_3_workspace_xbps_src "${SRC_DIR}" "$(du -sh "$SRC_DIR" 2> /dev/null | awk '{print $1}')"
    pnix_msg msg.dry_run_prompt_default_no_clean
    pnix_msg msg.dry_run_prompt_default_no_remove
  else
    do_clean=false
    do_purge=false
    if pnix_gc_confirm "$(pnix_msg msg.ui_gc_clean_src "$SRC_DIR")"; then
      do_clean=true
    fi
    if pnix_gc_confirm "$(pnix_msg msg.ui_gc_purge_src "$SRC_DIR")"; then
      do_purge=true
    fi
    if [ "$do_purge" = true ]; then
      "${PNIX_ROOT}/drivers/xbps/xbpsix-src.sh" purge --binpkgs || log_warn_t msg.xbps_src_purge_failed
    elif [ "$do_clean" = true ]; then
      "${PNIX_ROOT}/drivers/xbps/xbpsix-src.sh" clean || log_warn_t msg.xbps_src_clean_failed
    else
      pnix_msg msg.skipping_xbps_src_workspace_cleanup
    fi
  fi
else
  pnix_msg msg.no_xbps_src_at_skipping_workspace "${SRC_DIR}"
fi

echo ""
if [ "$DRY_RUN" = true ]; then
  pnix_msg msg.backend_ix_gc_simulation_complete "${PNIX_BACKEND}"
else
  pnix_msg msg.backend_ix_gc_complete "${PNIX_BACKEND}"
fi
