#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

# ------------------------------------------------------------------------------
# 1. LOCATE PROJECT DIRECTORY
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
# shellcheck source=/dev/null
. "${PNIX_ROOT}/utils/detect.sh"
# shellcheck source=/dev/null
. "${PNIX_ROOT}/utils/common.sh"

pnix_detect_env
pnix_trap_errors
pnix_header_show "$@"
pnix_self_update_autocheck "$@"
pnix_require_nonroot || exit 1

PROFILES_DIR="$(pnix_local_profiles_dir)"
CACHED_DIR="$(pnix_local_cached_dir)"
UNUSED_DIR="$(pnix_local_unused_dir)"

mkdir -p "$PROFILES_DIR" "$CACHED_DIR" "$UNUSED_DIR"

# ------------------------------------------------------------------------------
# 3. PARSE ARGUMENTS
# ------------------------------------------------------------------------------
CLEAN_UNUSED=false
DRY_RUN=false
PASSTHRU_ARGS=()

for arg in "$@"; do
  case "$arg" in
    -n | --dry-run)
      DRY_RUN=true
      PASSTHRU_ARGS+=("$arg")
      ;;
    -f | --force)
      PASSTHRU_ARGS+=("$arg")
      ;;
    -y | --yes | --assume-yes | --no-confirm | --assume-no)
      PASSTHRU_ARGS+=("$arg")
      ;;
    -u | --unused)
      CLEAN_UNUSED=true
      ;;
    --)
      shift
      PASSTHRU_ARGS+=("$@")
      break
      ;;
    -h | --help)
      show_help "$(basename "$0")" "" "${PNIX_BACKEND}ix-gc"
      exit 0
      ;;
    *)
      log_err_t msg.unrecognized_option "$arg"
      show_help "$(basename "$0")" "" "${PNIX_BACKEND}ix-gc"
      exit 1
      ;;
  esac
done

if [ "$DRY_RUN" = true ]; then
  echo "======================================================================"
  pnix_msg msg.dry_run_mode_banner
  echo "======================================================================"
fi

pnix_state_prepare || exit 1
pnix_state_lock || exit 1

# The ownership token determines every profile package name. Without a
# token the active list cannot be built safely, so stop instead of treating
# everything as garbage.
PNIX_TOKEN="$(pnix_token)" || {
  log_err_t msg.no_ownership_token_in_run_pnix "$(pnix_state_file)"
  exit 1
}
export PNIX_TOKEN

# ------------------------------------------------------------------------------
# 4. CHECK FOR BROKEN SYMLINKS IN PROFILES/
# ------------------------------------------------------------------------------
pnix_msg msg.1_3_scanning_broken_symlinks_in "${PROFILES_DIR}"
BROKEN_LINKS=()
shopt -s nullglob
for link in "${PROFILES_DIR}"/*; do
  if [ -L "$link" ] && [ ! -e "$link" ]; then
    BROKEN_LINKS+=("$link")
  fi
done
shopt -u nullglob

if [ ${#BROKEN_LINKS[@]} -gt 0 ]; then
  for blink in "${BROKEN_LINKS[@]}"; do
    if [ "$DRY_RUN" = true ]; then
      pnix_msg msg.dry_run_would_remove_broken_symlink "$(basename "$blink")" "$(readlink "$blink" || true)"
    else
      pnix_msg msg.removed_broken_symlink "$(basename "$blink")"
      rm -f "$blink"
    fi
  done
else
  pnix_msg msg.no_broken_symlinks_found
fi

# profiles/ must only contain symlinks: real directories/files are moved into
# cached_profiles/<distro>/<name>/ and linked back. On a name collision, warn
# instead of deleting.
pnix_msg msg.1b_3_normalizing_non_symlink_entries "${PROFILES_DIR}"
REAL_ENTRIES=()
shopt -s nullglob
for entry in "${PROFILES_DIR}"/*; do
  if { [ -d "$entry" ] || [ -f "$entry" ]; } && [ ! -L "$entry" ]; then
    REAL_ENTRIES+=("$entry")
  fi
done
shopt -u nullglob

if [ ${#REAL_ENTRIES[@]} -gt 0 ]; then
  for real in "${REAL_ENTRIES[@]}"; do
    stem="$(pnix_conf_stem "$real")"
    dest="${CACHED_DIR}/${stem}"
    if [ -e "$dest" ] || [ -L "$dest" ]; then
      log_warn_t msg.skipping_already_present_in "${stem}" "${CACHED_DIR}" "${real}"
      continue
    fi
    if [ "$DRY_RUN" = true ]; then
      pnix_msg msg.dry_run_would_move_into_and "${stem}" "${dest}"
      continue
    fi
    mkdir -p "$dest"
    if [ -d "$real" ]; then
      # A real directory: merge its conf/hooks into the cached profile dir.
      cp -a "$real"/. "$dest"/
      rm -rf "$real"
    else
      mv "$real" "${dest}/${stem}.conf"
    fi
    pnix_profile_link "$stem" "$dest"
    pnix_msg msg.normalized_symlink "${stem}" "$dest"
  done
else
  pnix_msg msg.every_entry_in_profiles_is_a
fi

# ------------------------------------------------------------------------------
# 5. READ THE LIST OF VALID PACKAGES
# ------------------------------------------------------------------------------
pnix_msg msg.2_3_building_the_active_package
declare -A ACTIVE_PACKAGES=()
while IFS= read -r conf; do
  [ -n "$conf" ] || continue
  # Skip broken symlinks
  [ -e "$conf" ] || continue

  NAME=""
  # shellcheck source=/dev/null
  . "$conf"
  if [ -n "${NAME:-}" ]; then
    pkg="$(pnix_pkg_name "$NAME" 2> /dev/null || true)"
    if [ -n "$pkg" ]; then
      ACTIVE_PACKAGES["$pkg"]=1
    fi
  fi
done < <(pnix_profile_confs "$PROFILES_DIR")

set +u
TOTAL_PROFILES=${#ACTIVE_PACKAGES[@]}
set -u
pnix_msg msg.found_valid_active_profiles "${TOTAL_PROFILES}"

ACTIVE_LIST=""
if [ "$TOTAL_PROFILES" -gt 0 ]; then
  ACTIVE_LIST="$(printf '%s\n' "${!ACTIVE_PACKAGES[@]}" | sort | tr '\n' ' ')"
  ACTIVE_LIST="${ACTIVE_LIST% }"
fi

# ------------------------------------------------------------------------------
# 6. HAND OFF TO THE BACKEND DRIVER
# ------------------------------------------------------------------------------
pnix_msg msg.3_3_handing_off_to_backend "${PNIX_BACKEND}"
DRIVER="${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-gc.sh"
if [ ! -x "$DRIVER" ]; then
  log_err_t msg.backend_driver_not_found "$DRIVER"
  exit 1
fi

BACKEND_RC=0
"$DRIVER" --active-list="$ACTIVE_LIST" "${PASSTHRU_ARGS[@]}" || BACKEND_RC=$?

if [ "$BACKEND_RC" -ne 0 ]; then
  log_err_t msg.backend_ix_gc_exited_with_status "${PNIX_BACKEND}" "${BACKEND_RC}"
  exit "$BACKEND_RC"
fi

# ------------------------------------------------------------------------------
# 7. CLEAN THE unused/ DIRECTORY (WITH --unused)
# ------------------------------------------------------------------------------
if [ "$CLEAN_UNUSED" = true ]; then
  pnix_msg msg.extra_checking_directory "${UNUSED_DIR}"
  shopt -s nullglob
  unused_files=("${UNUSED_DIR}"/*)
  shopt -u nullglob

  if [ ${#unused_files[@]} -gt 0 ]; then
    if [ "$DRY_RUN" = true ]; then
      pnix_msg msg.dry_run_would_permanently_delete_archived "${#unused_files[@]}"
      for ufile in "${unused_files[@]}"; do
        echo "    - $(basename "$ufile")"
      done
    else
      rm -rf "${UNUSED_DIR:?}"/*
      pnix_msg msg.cleaned_directory "$UNUSED_DIR"
    fi
  else
    pnix_msg msg.unused_is_already_empty
  fi
fi

echo ""
if [ "$DRY_RUN" = true ]; then
  pnix_msg msg.simulation_complete_run_without_dry_run "$(basename "$0")"
else
  pnix_msg msg.garbage_collection_completed_successfully
fi
