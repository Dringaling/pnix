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
      log_err "Unknown option: $arg"
      exit 1
      ;;
  esac
done

pnix_token > /dev/null || {
  log_err "No ownership token in $(pnix_state_file); run 'pnix-init' first."
  exit 1
}

declare -A ACTIVE_PACKAGES=()
for pkg in $ACTIVE_LIST; do
  ACTIVE_PACKAGES["$pkg"]=1
done

if [ "$DRY_RUN" = true ]; then
  echo "======================================================================"
  echo " [DRY-RUN] Backend ${PNIX_BACKEND}ix-gc: simulation only"
  echo "======================================================================"
fi

# ------------------------------------------------------------------------------
# 3. FIND STALE pnix METAPACKAGES
# ------------------------------------------------------------------------------
echo "==> [1/2] Comparing pnix metapackages against active profiles..."
TO_REMOVE=()

# List manually-installed packages (apt-mark showmanual).
while IFS= read -r pkg; do
  [ -z "$pkg" ] && continue

  # Only packages carrying this checkout's token belong to pnix.
  if [ "$FORCE" = true ]; then
    pnix_pkg_name_matches "$pkg" any || continue
  elif ! pnix_pkg_name_matches "$pkg"; then
    case "$pkg" in
      pnix-*) log_warn "Skipping '$pkg': pnix-like name with a different ownership token." ;;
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
    echo "  [DRY-RUN] Would remove ${#TO_REMOVE[@]} stale metapackage(s):"
    for pkg in "${TO_REMOVE[@]}"; do
      echo "    - $pkg"
    done
  else
    echo "--> Removing ${#TO_REMOVE[@]} unmanaged metapackage(s)..."
    elevate apt-get purge -y "${TO_REMOVE[@]}"
    for pkg in "${TO_REMOVE[@]}"; do
      pnix_record_del "$pkg" || log_warn "Cannot drop the build record for $pkg."
    done
  fi
else
  echo "--> System is in sync; no stale metapackages."
fi

# ------------------------------------------------------------------------------
# 4. CLEAN ORPHANS & CACHE
# ------------------------------------------------------------------------------
echo "==> [2/2] Checking orphaned packages and cache..."
if [ "$DRY_RUN" = true ]; then
  mapfile -t CURRENT_ORPHANS < <(apt-get -s autoremove 2> /dev/null \
    | awk '/^Remv /{print $2}' || true)
  if [ ${#CURRENT_ORPHANS[@]} -gt 0 ]; then
    echo "  [DRY-RUN] Orphan packages that 'apt-get autoremove' would remove:"
    for orph in "${CURRENT_ORPHANS[@]}"; do
      echo "    - $orph"
    done
  else
    echo "  [DRY-RUN] No orphaned packages currently."
  fi

  if [ ${#TO_REMOVE[@]} -gt 0 ]; then
    echo "  [DRY-RUN] Note: after removing ${#TO_REMOVE[@]} metapackage(s) in step [1/2],"
    echo "            their exclusive dependencies will appear as additional orphans."
  fi
  echo "  [DRY-RUN] Would clean the apt cache (equivalent to 'apt-get clean')."
else
  echo "--> Removing orphaned packages and cleaning cache..."
  elevate apt-get autoremove --purge -y
  elevate apt-get clean
fi

echo ""
if [ "$DRY_RUN" = true ]; then
  echo "==> Backend ${PNIX_BACKEND}ix-gc: simulation complete."
else
  echo "==> Backend ${PNIX_BACKEND}ix-gc: complete."
fi
