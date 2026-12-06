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
UPSTREAM_CACHED_DIR="$(pnix_upstream_cached_dir)"

# ------------------------------------------------------------------------------
# 3. PARSE ARGUMENTS
# ------------------------------------------------------------------------------
CLEAN_UNUSED=false
DRY_RUN=false
PRUNE=false
FORCE=false
TARGET_TOKEN=""
PASSTHRU_ARGS=()

while [ "$#" -gt 0 ]; do
  case "$1" in
    -n | --dry-run)
      DRY_RUN=true
      PASSTHRU_ARGS+=("$1")
      shift
      ;;
    -f | --force)
      FORCE=true
      PASSTHRU_ARGS+=("$1")
      shift
      ;;
    --token)
      [ "$#" -ge 2 ] || {
        log_err_t msg.gc_token_needs_value
        exit 1
      }
      TARGET_TOKEN="$2"
      shift 2
      ;;
    --token=*)
      TARGET_TOKEN="${1#--token=}"
      shift
      ;;
    -y | --yes | --assume-yes | --no-confirm | --assume-no)
      PASSTHRU_ARGS+=("$1")
      shift
      ;;
    -u | --unused)
      CLEAN_UNUSED=true
      shift
      ;;
    --prune)
      PRUNE=true
      shift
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
      log_err_t msg.unrecognized_option "$1"
      show_help "$(basename "$0")" "" "${PNIX_BACKEND}ix-gc"
      exit 1
      ;;
  esac
done

if [ -n "$TARGET_TOKEN" ]; then
  if [ "$FORCE" = true ]; then
    log_err_t msg.gc_force_token_conflict
    exit 1
  fi
  if ! pnix_token_is_valid "$TARGET_TOKEN"; then
    log_err_t msg.gc_invalid_token "$TARGET_TOKEN"
    exit 1
  fi
  PASSTHRU_ARGS+=("--token=${TARGET_TOKEN}")
fi

if [ "$DRY_RUN" = true ]; then
  echo "======================================================================"
  pnix_msg msg.dry_run_mode_banner
  echo "======================================================================"
fi

if [ "$DRY_RUN" = true ]; then
  pnix_workspace_ensure --best-effort --no-token
  pnix_state_prepare || exit 1
else
  pnix_workspace_ensure --no-token || exit 1
fi
pnix_state_lock || exit 1

# The ownership token determines every profile package name. Without a
# token the active list cannot be built safely, so stop instead of treating
# everything as garbage.
PNIX_TOKEN="$(pnix_token)" || {
  log_err_t msg.no_ownership_token_in_run_pnix "$(pnix_state_file)"
  exit 1
}
export PNIX_TOKEN

if [ -n "$TARGET_TOKEN" ] && [ "$TARGET_TOKEN" = "$PNIX_TOKEN" ]; then
  log_err_t msg.gc_token_is_current "$TARGET_TOKEN"
  exit 1
fi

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

# Snapshots are installed state: keep their packages active even when the
# profile is not enabled, so gc can decide based on the snapshot metadata.
SNAPSHOT_INSTALLED_ROOT="$(pnix_state_distro_dir 2> /dev/null || true)/installed"
if [ -d "$SNAPSHOT_INSTALLED_ROOT" ]; then
  for snapshot_dir in "$SNAPSHOT_INSTALLED_ROOT"/*; do
    [ -d "$snapshot_dir" ] || continue
    snapshot_token="$(pnix_snapshot_meta "$snapshot_dir" TOKEN || true)"
    [ -n "$snapshot_token" ] && [ "$snapshot_token" != "$PNIX_TOKEN" ] && continue
    snapshot_pkg="$(pnix_snapshot_meta "$snapshot_dir" PKG_NAME || true)"
    [ -n "$snapshot_pkg" ] && ACTIVE_PACKAGES["$snapshot_pkg"]=1
  done
fi

set +u
TOTAL_PROFILES=${#ACTIVE_PACKAGES[@]}
set -u
pnix_msg msg.found_valid_active_profiles "${TOTAL_PROFILES}"

ACTIVE_LIST=""
if [ "$TOTAL_PROFILES" -gt 0 ]; then
  ACTIVE_LIST="$(printf '%s\n' "${!ACTIVE_PACKAGES[@]}" | sort | tr '\n' ' ')"
  ACTIVE_LIST="${ACTIVE_LIST% }"
fi

# Clean up snapshots that no longer match an installed, enabled profile.
pnix_gc_snapshots() {
  local root installed_root staging_root broken_root name dir pkg token
  local enabled definition installed_list
  root="$(pnix_state_distro_dir)" || return 0
  installed_root="${root}/installed"
  staging_root="${root}/staging"
  broken_root="${root}/broken"
  installed_list="$("$PNIX_ROOT/bin/pnix-list.sh" --installed --pkg-names 2> /dev/null)"

  if [ -d "$installed_root" ]; then
    for dir in "$installed_root"/*; do
      [ -d "$dir" ] || continue
      name="$(basename "$dir")"
      token="$(pnix_snapshot_meta "$dir" TOKEN || true)"
      if [ -n "$token" ] && [ "$token" != "$PNIX_TOKEN" ]; then
        pnix_msg msg.gc_snapshot_skip_token "$name"
        continue
      fi
      if ! pnix_snapshot_validate "$dir"; then
        pnix_msg msg.gc_snapshot_invalid "$name"
        if [ "$PRUNE" = true ] && [ "$DRY_RUN" != true ]; then
          mkdir -p "$broken_root" || continue
          chmod -R u+w "$dir" 2> /dev/null || true
          mv "$dir" "${broken_root}/${name}.$(date +%s)" 2> /dev/null || true
        fi
        continue
      fi
      pkg="$(pnix_snapshot_meta "$dir" PKG_NAME || true)"
      [ -n "$pkg" ] || continue
      enabled=false
      if [ -e "${PROFILES_DIR}/${name}" ] || [ -L "${PROFILES_DIR}/${name}" ]; then
        enabled=true
      fi
      definition="$(pnix_resolve_conf "$name" "" "$CACHED_DIR" \
        "$UPSTREAM_CACHED_DIR" 2> /dev/null || true)"
      if ! printf '%s\n' "$installed_list" | grep -Fxq -- "$pkg"; then
        pnix_msg msg.gc_snapshot_orphan_type1 "$name"
        if [ "$DRY_RUN" = true ]; then
          pnix_msg msg.gc_dry_run_would_remove_snapshot "$name"
        else
          PNIX_STATE_LOCK_HELD=1 PNIX_SKIP_GC=1 \
            "$PNIX_ROOT/bin/pnix-remove.sh" "$name" -y || true
        fi
      elif [ "$enabled" != true ] || [ -z "$definition" ]; then
        pnix_msg msg.gc_snapshot_orphan_type2 "$name"
        if [ "$DRY_RUN" = true ]; then
          pnix_msg msg.gc_dry_run_would_remove_snapshot "$name"
        elif [ "$PRUNE" = true ] \
          || pnix_ui_confirm --default no \
            --prompt "$(pnix_msg msg.ui_gc_prune_profile "$name")"; then
          PNIX_STATE_LOCK_HELD=1 PNIX_SKIP_GC=1 \
            "$PNIX_ROOT/bin/pnix-remove.sh" "$name" -y || true
        else
          pnix_msg msg.gc_prune_hint "$name"
        fi
      fi
    done
  fi

  if [ -d "$staging_root" ]; then
    for dir in "$staging_root"/*; do
      [ -d "$dir" ] || continue
      name="$(basename "$dir")"
      pnix_msg msg.gc_staging_leftover "$name"
      if [ "$DRY_RUN" = true ]; then
        pnix_msg msg.gc_dry_run_would_remove_staging "$name"
      elif [ "$PRUNE" = true ]; then
        PNIX_STATE_LOCK_HELD=1 PNIX_SKIP_GC=1 \
          "$PNIX_ROOT/bin/pnix-remove.sh" "$name" --no-cleanup || true
        pnix_snapshot_rm "$dir" || true
      else
        pnix_msg msg.gc_prune_hint "$name"
      fi
    done
  fi

  if [ -d "$broken_root" ]; then
    for dir in "$broken_root"/*; do
      [ -d "$dir" ] || continue
      name="$(basename "$dir")"
      pnix_msg msg.gc_broken_snapshot "$name"
      if [ "$DRY_RUN" = true ]; then
        pnix_msg msg.gc_dry_run_would_remove_broken "$name"
      elif [ "$PRUNE" = true ]; then
        pnix_snapshot_rm "$dir" || true
      fi
    done
  fi
}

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

pnix_gc_snapshots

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
