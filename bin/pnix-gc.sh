#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

# ------------------------------------------------------------------------------
# 1. LOCATE PROJECT DIRECTORY
# ------------------------------------------------------------------------------
PNIX_ROOT="$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

# ------------------------------------------------------------------------------
# 2. LOAD SHARED LIBRARIES
# ------------------------------------------------------------------------------
# shellcheck source=../utils/bootstrap.sh
. "${PNIX_ROOT}/utils/bootstrap.sh"
pnix_bootstrap_frontend
# shellcheck source=/dev/null
. "${PNIX_ROOT}/utils/list.sh"
# shellcheck source=../utils/ownership.sh
. "${PNIX_ROOT}/utils/ownership.sh"
# shellcheck source=../utils/snapshot.sh
. "${PNIX_ROOT}/utils/snapshot.sh"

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
ASSUME_YES=false
ASSUME_NO=false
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
    --token | --token=*)
      _token_shift=0
      pnix_cli_parse_token TARGET_TOKEN _token_shift msg.gc_token_needs_value msg.gc_invalid_token "$@" || exit 1
      shift "$_token_shift"
      ;;
    -y | --yes | --assume-yes | --no-confirm)
      ASSUME_YES=true
      PASSTHRU_ARGS+=("$1")
      shift
      ;;
    --assume-no)
      ASSUME_NO=true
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

pnix_cli_resolve_yes_no ASSUME_YES ASSUME_NO

if [ -n "$TARGET_TOKEN" ]; then
  if [ "$FORCE" = true ]; then
    log_err_t msg.gc_force_token_conflict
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
    if [ "$DRY_RUN" = true ]; then
      if [ -e "$dest" ] || [ -L "$dest" ]; then
        log_warn_t msg.skipping_already_present_in "${stem}" "${CACHED_DIR}" "${real}"
      else
        pnix_msg msg.dry_run_would_move_into_and "${stem}" "${dest}"
      fi
      continue
    fi
    rc=0
    dest="$(pnix_profile_normalize_entry "$real" "$CACHED_DIR")" || rc=$?
    if [ "$rc" -eq 2 ]; then
      log_warn_t msg.skipping_already_present_in "${stem}" "${CACHED_DIR}" "${real}"
      continue
    elif [ "$rc" -ne 0 ]; then
      continue
    fi
    pnix_profile_link "$stem" "$dest"
    pnix_msg msg.normalized_symlink "${stem}" "$dest"
  done
else
  pnix_msg msg.every_entry_in_profiles_is_a
fi

# Detect and optionally remove unused pre_dep profiles (refcount == 0) via pnix-core gc-scan.
pnix_gc_unused_pre_deps() {
  local core_bin state_dir cur_uid scan_out p_name
  local -a unused_pre_deps=()
  core_bin="$(pnix_core_bin 2> /dev/null || true)"
  [ -n "$core_bin" ] || return 0
  state_dir="$(pnix_state_dir 2> /dev/null || true)"
  [ -n "$state_dir" ] || return 0

  cur_uid="$(pnix_current_uid 2> /dev/null || true)"
  pnix_ownership_inventory "" "$PNIX_TOKEN" "$cur_uid"
  [ ${#PNIX_INV_AF_PROFS[@]} -gt 0 ] || return 0

  scan_out="$(
    printf '%s\n' "${PNIX_INV_AF_PROFS[@]}" \
      | "$core_bin" gc-scan --distro "$PNIX_DISTRO" --state-dir "$state_dir" \
        --installed-stdin --format tsv 2> /dev/null || true
  )"
  [ -n "$scan_out" ] || return 0

  while IFS=$'\t' read -r p_name _; do
    [ -n "$p_name" ] && unused_pre_deps+=("$p_name")
  done <<< "$scan_out"
  [ ${#unused_pre_deps[@]} -gt 0 ] || return 0

  pnix_msg msg.gc_pre_dep_unused_found "${#unused_pre_deps[@]}"
  for p_name in "${unused_pre_deps[@]}"; do
    printf '    - %s\n' "$p_name"
  done

  if [ "$DRY_RUN" = true ]; then
    pnix_msg msg.gc_pre_dep_dry_run_would_remove "${#unused_pre_deps[@]}"
    return 0
  fi

  if [ "$ASSUME_NO" = true ]; then
    log_info_t msg.gc_pre_dep_skipped
    return 0
  fi

  if [ "$ASSUME_YES" = true ] \
    || pnix_ui_confirm --default no \
      --prompt "$(pnix_msg msg.ui_gc_pre_dep_confirm "${#unused_pre_deps[@]}")"; then
    for p_name in "${unused_pre_deps[@]}"; do
      PNIX_STATE_LOCK_HELD=1 PNIX_SKIP_GC=1 PNIX_REMOVE_SKIP_GC=1 \
        "$PNIX_ROOT/bin/pnix-remove.sh" "$p_name" -y || true
    done
  else
    log_info_t msg.gc_pre_dep_skipped
  fi
}

pnix_gc_unused_pre_deps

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
      if pnix_pkg_is_other_user "$pkg"; then
        log_warn_t msg.gc_active_skipped_case_d "$pkg" "$(pnix_pkg_owner_label "$pkg")"
      else
        ACTIVE_PACKAGES["$pkg"]=1
      fi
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
    [ -n "$snapshot_pkg" ] || continue
    pnix_pkg_is_other_user "$snapshot_pkg" && continue
    ACTIVE_PACKAGES["$snapshot_pkg"]=1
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

# Collect managed B/E packages protected from --force / --token removal:
#   (a) snapshot exists in state for that token (or corrupted without A/F), OR
#   (b) profile desire symlink still exists and no A/F replacement is installed.
MANAGED_FOREIGN_LIST=""
if [ "$FORCE" = true ] || [ -n "$TARGET_TOKEN" ]; then
  CUR_UID_NOW="$(pnix_current_uid 2> /dev/null || true)"
  pnix_ownership_inventory "" "$PNIX_TOKEN" "$CUR_UID_NOW"
  declare -A _GC_CUR_AF_PROFILES=() _GC_MANAGED_MAP=()
  for _p_name in "${PNIX_INV_AF_PROFS[@]}"; do
    [ -n "$_p_name" ] && _GC_CUR_AF_PROFILES["$_p_name"]=1
  done

  for _i in "${!PNIX_INV_BE_PKGS[@]}"; do
    _bepkg="${PNIX_INV_BE_PKGS[$_i]}"
    _beprof="${PNIX_INV_BE_PROFS[$_i]}"
    _betok="${PNIX_INV_BE_TOKS[$_i]}"
    [ "$_betok" != "-" ] || continue
    [ -z "$TARGET_TOKEN" ] || [ "$_betok" = "$TARGET_TOKEN" ] || continue
    _has_af="${_GC_CUR_AF_PROFILES[$_beprof]:-}"
    _snap_st="$(pnix_snapshot_status "$_beprof" "$_betok")"
    if [ "$_snap_st" = "valid" ]; then
      _GC_MANAGED_MAP["$_bepkg"]=1
      continue
    elif [ -z "$_has_af" ] && [ "$_snap_st" != "missing" ] && [ "$_snap_st" != "token-mismatch" ]; then
      _GC_MANAGED_MAP["$_bepkg"]=1
      continue
    fi
    if [ -z "$_has_af" ] && { [ -e "${PROFILES_DIR}/${_beprof}" ] || [ -L "${PROFILES_DIR}/${_beprof}" ]; }; then
      _GC_MANAGED_MAP["$_bepkg"]=1
    fi
  done
  if [ ${#_GC_MANAGED_MAP[@]} -gt 0 ]; then
    MANAGED_FOREIGN_LIST="$(printf '%s\n' "${!_GC_MANAGED_MAP[@]}" | LC_ALL=C sort | tr '\n' ' ')"
    MANAGED_FOREIGN_LIST="${MANAGED_FOREIGN_LIST% }"
  fi
fi

# Clean up snapshots that no longer match an owned installed, enabled profile.
pnix_gc_snapshots() {
  local root installed_root staging_root broken_root name dir pkg token
  local enabled definition cur_uid _row_pkg
  local -A owned_installed=()
  local -a remove_args=()
  root="$(pnix_state_distro_dir)" || return 0
  installed_root="${root}/installed"
  staging_root="${root}/staging"
  broken_root="${root}/broken"
  cur_uid="$(pnix_current_uid 2> /dev/null || true)"
  pnix_ownership_inventory "" "" "$cur_uid"
  for _row_pkg in "${PNIX_INV_AF_PKGS[@]}" "${PNIX_INV_BE_PKGS[@]}"; do
    [ -n "$_row_pkg" ] && owned_installed["$_row_pkg"]=1
  done

  if [ -d "$installed_root" ]; then
    for dir in "$installed_root"/*; do
      [ -d "$dir" ] || continue
      name="$(basename "$dir")"
      if [ "$(pnix_snapshot_status "$name")" != "valid" ]; then
        pnix_msg msg.gc_snapshot_invalid "$name"
        if [ "$PRUNE" = true ] && [ "$DRY_RUN" != true ]; then
          pnix_snapshot_quarantine "$name" > /dev/null 2>&1 || true
        fi
        continue
      fi
      token="$(pnix_snapshot_meta "$dir" TOKEN || true)"
      pkg="$(pnix_snapshot_meta "$dir" PKG_NAME || true)"
      [ -n "$pkg" ] || continue
      enabled=false
      if [ -e "${PROFILES_DIR}/${name}" ] || [ -L "${PROFILES_DIR}/${name}" ]; then
        enabled=true
      fi
      definition="$(pnix_resolve_conf "$name" "" "$CACHED_DIR" \
        "$UPSTREAM_CACHED_DIR" 2> /dev/null || true)"
      if [ -z "${owned_installed[$pkg]:-}" ]; then
        pnix_msg msg.gc_snapshot_orphan_type1 "$name"
        if [ "$DRY_RUN" = true ]; then
          pnix_msg msg.gc_dry_run_would_remove_snapshot "$name"
        else
          remove_args=("$name" -y)
          if [ -n "$token" ] && pnix_token_is_valid "$token"; then
            remove_args+=(--token "$token")
          fi
          PNIX_GC_TYPE1_ORPHAN=1 PNIX_STATE_LOCK_HELD=1 PNIX_SKIP_GC=1 \
            "$PNIX_ROOT/bin/pnix-remove.sh" "${remove_args[@]}" || true
        fi
      elif [ -n "$token" ] && [ "$token" != "$PNIX_TOKEN" ]; then
        if [ "$PRUNE" = true ] || [ "$enabled" != true ] || [ -z "$definition" ]; then
          pnix_msg msg.gc_snapshot_be_type2_skipped "$name" "$token" "$name"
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
if [ -n "$MANAGED_FOREIGN_LIST" ]; then
  "$DRIVER" --active-list="$ACTIVE_LIST" --managed-foreign-list="$MANAGED_FOREIGN_LIST" "${PASSTHRU_ARGS[@]}" || BACKEND_RC=$?
else
  "$DRIVER" --active-list="$ACTIVE_LIST" "${PASSTHRU_ARGS[@]}" || BACKEND_RC=$?
fi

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
