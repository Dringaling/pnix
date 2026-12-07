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
. "${PNIX_ROOT}/utils/gc-common.sh"

pnix_detect_env
pnix_trap_errors
pnix_mark_backend_called "$(basename "$0" .sh)"

# ------------------------------------------------------------------------------
# 2. ARGUMENT PARSING
# ------------------------------------------------------------------------------
pnix_gc_driver_parse_args "$(basename "$0")" "$@"

if [ "$DRY_RUN" = true ]; then
  echo "======================================================================"
  pnix_msg msg.dry_run_backend_simulation "${PNIX_BACKEND}"
  echo "======================================================================"
fi

# ------------------------------------------------------------------------------
# 3. FIND & CLEAN STALE / TARGETED pnix METAPACKAGES
# ------------------------------------------------------------------------------
mapfile -t MANUAL_NAMES < <(pacman -Qeq 2> /dev/null || true)

_pacman_gc_remove() {
  elevate pacman -Rns --noconfirm "${BACKEND_FLAGS[@]}" "$@"
}

if [ ${#MANUAL_NAMES[@]} -gt 0 ]; then
  pnix_gc_driver_run _pacman_gc_remove "${MANUAL_NAMES[@]}"
else
  pnix_gc_driver_run _pacman_gc_remove
fi

# ------------------------------------------------------------------------------
# 4. CLEAN ORPHANS & CACHE
# ------------------------------------------------------------------------------
pnix_msg msg.2_2_checking_orphaned_packages_and
if [ "$DRY_RUN" = true ]; then
  mapfile -t CURRENT_ORPHANS < <(pacman -Qdtq 2> /dev/null || true)
  if [ ${#CURRENT_ORPHANS[@]} -gt 0 ]; then
    pnix_msg msg.dry_run_orphan_packages_that_pacman
    for orph in "${CURRENT_ORPHANS[@]}"; do
      echo "    - $orph"
    done
  else
    pnix_msg msg.dry_run_no_orphaned_packages_currently
  fi

  if [ "$PNIX_GC_REMOVED_COUNT" -gt 0 ]; then
    pnix_msg msg.dry_run_note_after_removing_metapackage "$PNIX_GC_REMOVED_COUNT"
    pnix_msg msg.dry_run_orphan_dependencies_note
  fi
  pnix_msg msg.dry_run_would_clean_the_pacman
else
  pnix_msg msg.removing_orphaned_packages_and_cleaning_cache
  mapfile -t ORPHANS < <(pacman -Qdtq 2> /dev/null || true)
  if [ ${#ORPHANS[@]} -gt 0 ]; then
    elevate pacman -Rns --noconfirm "${ORPHANS[@]}"
  fi
  elevate pacman -Sc --noconfirm
fi

echo ""
if [ "$DRY_RUN" = true ]; then
  pnix_msg msg.backend_ix_gc_simulation_complete "${PNIX_BACKEND}"
else
  pnix_msg msg.backend_ix_gc_complete "${PNIX_BACKEND}"
fi
