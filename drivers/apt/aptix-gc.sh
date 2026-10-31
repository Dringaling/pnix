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

# ------------------------------------------------------------------------------
# 2. ARGUMENT PARSING
# ------------------------------------------------------------------------------
ACTIVE_LIST=""
DRY_RUN=false
FORCE=false

for arg in "$@"; do
  case "$arg" in
    --active-list=*)
      ACTIVE_LIST="${arg#--active-list=}"
      ;;
    -n | --dry-run)
      DRY_RUN=true
      ;;
    -f | --force)
      FORCE=true
      ;;
    -y | --yes | --assume-yes | --no-confirm | --assume-no)
      # Accepted for frontend compatibility; this backend has no prompts.
      ;;
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    *)
      log_err_t msg.unknown_option "$arg"
      exit 1
      ;;
  esac
done

pnix_token > /dev/null || {
  log_err_t msg.no_ownership_token_in_run_pnix "$(pnix_state_file)"
  exit 1
}

declare -A ACTIVE_PACKAGES=()
for pkg in $ACTIVE_LIST; do
  ACTIVE_PACKAGES["$pkg"]=1
done

if [ "$DRY_RUN" = true ]; then
  echo "======================================================================"
  pnix_msg msg.dry_run_backend_simulation "${PNIX_BACKEND}"
  echo "======================================================================"
fi

# ------------------------------------------------------------------------------
# 3. FIND STALE pnix METAPACKAGES
# ------------------------------------------------------------------------------
pnix_msg msg.1_2_comparing_pnix_metapackages_against
TO_REMOVE=()

# List manually-installed packages (apt-mark showmanual).
while IFS= read -r pkg; do
  [ -z "$pkg" ] && continue

  # Only packages carrying this checkout's token belong to pnix.
  if [ "$FORCE" = true ]; then
    pnix_pkg_name_matches "$pkg" any || continue
  elif ! pnix_pkg_name_matches "$pkg"; then
    case "$pkg" in
      pnix-*) log_warn_t msg.skipping_pnix_like_name_with_a "$pkg" ;;
    esac
    continue
  fi

  # Pre-requisite helpers (-rN) belong to the profile they were built for.
  active=0
  if [[ -v ACTIVE_PACKAGES["$pkg"] ]]; then
    active=1
  else
    parent="$(pnix_stage_parent "$pkg" || true)"
    if [ -n "$parent" ] && [[ -v ACTIVE_PACKAGES["$parent"] ]]; then
      active=1
    fi
  fi
  if [ "$active" -eq 0 ]; then
    TO_REMOVE+=("$pkg")
  fi
done < <(apt-mark showmanual 2> /dev/null || true)

if [ ${#TO_REMOVE[@]} -gt 0 ]; then
  if [ "$DRY_RUN" = true ]; then
    pnix_msg msg.dry_run_would_remove_stale_metapackage "${#TO_REMOVE[@]}"
    for pkg in "${TO_REMOVE[@]}"; do
      echo "    - $pkg"
    done
  else
    pnix_msg msg.removing_unmanaged_metapackage_s "${#TO_REMOVE[@]}"
    elevate apt-get purge -y "${TO_REMOVE[@]}"
    for pkg in "${TO_REMOVE[@]}"; do
      pnix_record_del "$pkg" || log_warn_t msg.cannot_drop_the_build_record_for "$pkg"
    done
  fi
else
  pnix_msg msg.system_is_in_sync_no_stale
fi

# ------------------------------------------------------------------------------
# 4. CLEAN ORPHANS & CACHE
# ------------------------------------------------------------------------------
pnix_msg msg.2_2_checking_orphaned_packages_and
if [ "$DRY_RUN" = true ]; then
  mapfile -t CURRENT_ORPHANS < <(apt-get -s autoremove 2> /dev/null \
    | awk '/^Remv /{print $2}' || true)
  if [ ${#CURRENT_ORPHANS[@]} -gt 0 ]; then
    pnix_msg msg.dry_run_orphan_packages_that_apt
    for orph in "${CURRENT_ORPHANS[@]}"; do
      echo "    - $orph"
    done
  else
    pnix_msg msg.dry_run_no_orphaned_packages_currently
  fi

  if [ ${#TO_REMOVE[@]} -gt 0 ]; then
    pnix_msg msg.dry_run_note_after_removing_metapackage "${#TO_REMOVE[@]}"
    echo "            their exclusive dependencies will appear as additional orphans."
  fi
  pnix_msg msg.dry_run_would_clean_the_apt
else
  pnix_msg msg.removing_orphaned_packages_and_cleaning_cache
  elevate apt-get autoremove --purge -y
  elevate apt-get clean
fi

echo ""
if [ "$DRY_RUN" = true ]; then
  pnix_msg msg.backend_ix_gc_simulation_complete "${PNIX_BACKEND}"
else
  pnix_msg msg.backend_ix_gc_complete "${PNIX_BACKEND}"
fi
