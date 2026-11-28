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

# ------------------------------------------------------------------------------
# 3. DETECT ENVIRONMENT
# ------------------------------------------------------------------------------
pnix_detect_env
pnix_trap_errors
pnix_header_show "$@"
pnix_self_update_autocheck "$@"
pnix_require_nonroot || exit 1

# ------------------------------------------------------------------------------
# 4. HELP
# ------------------------------------------------------------------------------
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help "$(basename "$0")" "" "${PNIX_BACKEND}ix-remove"
  exit 0
fi

PROFILES_DIR="$(pnix_local_profiles_dir)"
CACHED_DIR="$(pnix_local_cached_dir)"
UNUSED_DIR="$(pnix_local_unused_dir)"
UPSTREAM_CACHED_DIR="$(pnix_upstream_cached_dir)"
DRIVER="${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-remove.sh"

mkdir -p "$PROFILES_DIR" "$CACHED_DIR" "$UNUSED_DIR"

# ------------------------------------------------------------------------------
# 5. ARGUMENT PARSING
# ------------------------------------------------------------------------------
DO_UNUSED=false
DO_GC=false
ASSUME_YES=false
ASSUME_NO=false
NO_CLEANUP=false
FORCE_SNAPSHOT=false
PICKED_PROFILE=false
POSITIONAL=()
BACKEND_FLAGS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h | --help)
      show_help "$(basename "$0")" "" "${PNIX_BACKEND}ix-remove"
      exit 0
      ;;
    -u | --unused)
      DO_UNUSED=true
      shift
      ;;
    --gc)
      DO_GC=true
      shift
      ;;
    -y | --yes | --assume-yes | --no-confirm)
      ASSUME_YES=true
      shift
      ;;
    --assume-no)
      ASSUME_NO=true
      shift
      ;;
    --no-hooks)
      export PNIX_NO_HOOKS=1
      shift
      ;;
    --no-cleanup)
      NO_CLEANUP=true
      shift
      ;;
    --force)
      FORCE_SNAPSHOT=true
      shift
      ;;
    --)
      shift
      BACKEND_FLAGS=("$@")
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

pnix_remove_choose_profiles() {
  local installed rows names name pkg selected
  installed="$("$PNIX_ROOT/bin/pnix-list.sh" --installed 2> /dev/null | awk 'NR > 2 { print $1 }')"
  [ -n "$installed" ] || return 1
  rows="$(pnix_list_entries "$PNIX_DISTRO" all 0 "" \
    | awk -F'\t' '$1 == "enabled" || $1 == "cached" { print $2 }')"
  [ -n "$rows" ] || return 1
  names=""
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    pkg="$(pnix_pkg_name "$name" 2> /dev/null)" || continue
    if printf '%s\n' "$installed" | grep -Fxq "$pkg"; then
      names+="${name}"$'\n'
    fi
  done <<< "$rows"
  [ -n "$names" ] || return 1
  if selected="$(printf '%s' "$names" \
    | pnix_ui_pick --multi \
      --prompt "$(pnix_msg msg.ui_pick_installed)" \
      --header "$(pnix_msg msg.ui_profile_search)" \
      --preview "\"$PNIX_ROOT/bin/pnix-list.sh\" --details {1}")"; then
    :
  else
    return 2
  fi
  [ -n "$selected" ] || return 2
  printf '%s\n' "$selected"
}

if [ ${#POSITIONAL[@]} -eq 0 ]; then
  if pnix_ui_enabled; then
    if PICKED="$(pnix_remove_choose_profiles)"; then
      PICK_RC=0
    else
      PICK_RC=$?
    fi
    case "$PICK_RC" in
      0)
        mapfile -t POSITIONAL <<< "$PICKED"
        PICKED_PROFILE=true
        ;;
      2)
        log_info_t msg.ui_cancelled
        exit 0
        ;;
      *)
        PICK_ANSWER="$(pnix_ui_ask --prompt "$(pnix_msg msg.ui_enter_profile)")" || {
          log_info_t msg.ui_cancelled
          exit 0
        }
        [ -n "$PICK_ANSWER" ] || {
          log_info_t msg.ui_cancelled
          exit 0
        }
        POSITIONAL=("$PICK_ANSWER")
        ;;
    esac
  else
    show_help "$(basename "$0")" "" "${PNIX_BACKEND}ix-remove"
    exit 1
  fi
fi

# ------------------------------------------------------------------------------
# 6. HELPERS
# ------------------------------------------------------------------------------
# Resolve a user-supplied profile argument to its real .conf path.
resolve_conf() {
  pnix_resolve_conf "${1:-}" "$PROFILES_DIR" "$CACHED_DIR" "$UPSTREAM_CACHED_DIR"
}

# Find the entry in profiles/<distro>/ for a given conf (symlink, dir or file).
find_profile_entry() {
  local conf="$1" stem entry resolved
  stem="$(pnix_conf_stem "$conf")"

  for candidate in "${PROFILES_DIR}/${stem}" "${PROFILES_DIR}/${stem}.conf"; do
    if [ -e "$candidate" ] || [ -L "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done

  while IFS= read -r entry; do
    [ -n "$entry" ] || continue
    resolved="$(pnix_entry_conf "$entry" 2> /dev/null)" || continue
    if [ "$(readlink -f "$resolved")" = "$(readlink -f "$conf")" ]; then
      printf '%s\n' "$entry"
      return 0
    fi
  done < <(
    shopt -s nullglob
    printf '%s\n' "${PROFILES_DIR}"/*
  )

  return 1
}

# Move a real profile (directory or flat file) into unused/<distro>/, adding a
# unique suffix on collision.
archive_to_unused() {
  local src="$1" base stem ext dest suffix local_root
  local_root="$(pnix_local_profiles_root)"
  case "$src" in
    "${PNIX_PROFILES_ROOT}"/*)
      case "$src" in
        "${local_root}"/*) ;;
        *)
          log_err_t msg.refusing_to_archive_upstream "$src"
          return 1
          ;;
      esac
      ;;
  esac
  base="$(basename "$src")"
  stem="$base"
  ext=""
  case "$base" in
    *.conf)
      stem="${base%.conf}"
      ext=".conf"
      ;;
  esac
  dest="${UNUSED_DIR}/${base}"
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    suffix="$(date +%s)-$$"
    dest="${UNUSED_DIR}/${stem}.${suffix}${ext}"
    while [ -e "$dest" ] || [ -L "$dest" ]; do
      suffix="${suffix}-x"
      dest="${UNUSED_DIR}/${stem}.${suffix}${ext}"
    done
  fi
  mv "$src" "$dest"
  log_info_t msg.archived "$dest"
}

# Move a real profile entry from profiles/<distro>/ into cached_profiles/:
# a directory entry moves as a directory, a flat file becomes <stem>/<stem>.conf.
# On collision keep the existing cached profile and archive the incoming entry.
# Sets MOVED_TO_CACHED to the new conf path on success.
MOVED_TO_CACHED=""
move_to_cached() {
  local src="$1" stem dest
  stem="$(pnix_conf_stem "$src")"
  dest="${CACHED_DIR}/${stem}"
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    log_warn_t msg.already_has_archiving_the_profiles_entry "${CACHED_DIR}" "${stem}"
    archive_to_unused "$src"
    return 1
  fi
  if [ -d "$src" ]; then
    mv "$src" "$dest"
    MOVED_TO_CACHED="${dest}/${stem}.conf"
  else
    mkdir -p "$dest"
    mv "$src" "${dest}/${stem}.conf"
    MOVED_TO_CACHED="${dest}/${stem}.conf"
  fi
  return 0
}

# ------------------------------------------------------------------------------
# 7. RESOLVE PROFILE
# ------------------------------------------------------------------------------
TARGET_ARG="${POSITIONAL[0]}"
TARGET_NAME="$(basename "${TARGET_ARG%.conf}")"
EXPLICIT_CONF=false
[ -f "$TARGET_ARG" ] && EXPLICIT_CONF=true
SNAPSHOT_DIR="$(pnix_snapshot_installed_dir "$TARGET_NAME" 2> /dev/null || true)"
FROM_SNAPSHOT=false
TMP_REMOVE_DIR=""

# Return 0 when the metapackage for <name> is installed.
package_installed() {
  local name="$1" pkg
  pkg="$(pnix_pkg_name "$name" 2> /dev/null || true)"
  [ -n "$pkg" ] || return 1
  "$PNIX_ROOT/bin/pnix-list.sh" --installed 2> /dev/null \
    | awk 'NR > 2 { print $1 }' | grep -Fxq -- "$pkg"
}

# Find the enabled entry for a profile name in local/profiles.
find_entry_by_name() {
  local name="$1" cand
  for cand in "${PROFILES_DIR}/${name}" "${PROFILES_DIR}/${name}.conf"; do
    if [ -e "$cand" ] || [ -L "$cand" ]; then
      printf '%s\n' "$cand"
      return 0
    fi
  done
  return 1
}

if [ "$NO_CLEANUP" != true ] && [ -d "$SNAPSHOT_DIR" ]; then
  if pnix_snapshot_validate "$SNAPSHOT_DIR"; then
    FROM_SNAPSHOT=true
  elif [ "$FORCE_SNAPSHOT" = true ] \
    && pnix_snapshot_validate_structure "$SNAPSHOT_DIR"; then
    FROM_SNAPSHOT=true
  else
    log_err_t msg.snapshot_invalid_recover "$TARGET_NAME" "$TARGET_NAME"
    exit 1
  fi
fi

if [ "$FROM_SNAPSHOT" = true ]; then
  CONF_FILE="${SNAPSHOT_DIR}/${TARGET_NAME}.conf"
  PROFILE_STEM="$TARGET_NAME"
  PROFILE_ENTRY="$(find_entry_by_name "$TARGET_NAME" || true)"
elif [ "$NO_CLEANUP" = true ]; then
  package_installed "$TARGET_NAME" || {
    log_warn_t msg.metapackage_is_not_installed_skipping_removal "$TARGET_NAME"
    exit 0
  }
  TMP_REMOVE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/pnix-remove-XXXXXX")"
  trap 'rm -rf "${TMP_REMOVE_DIR:-}"' EXIT
  mkdir -p "${TMP_REMOVE_DIR}/${TARGET_NAME}"
  CONF_FILE="${TMP_REMOVE_DIR}/${TARGET_NAME}/${TARGET_NAME}.conf"
  cat > "$CONF_FILE" << EOF
NAME="$TARGET_NAME"
VERSION="0"
DESC="package-only removal"
DEPS=""
HOOKS=false
EOF
  PROFILE_STEM="$TARGET_NAME"
  PROFILE_ENTRY="$(find_entry_by_name "$TARGET_NAME" || true)"
  log_warn_t msg.remove_package_only "$TARGET_NAME"
else
  CONF_FILE="$(resolve_conf "$TARGET_ARG")" || {
    log_err_t msg.profile_not_found "$TARGET_ARG"
    exit 1
  }
  PROFILE_STEM="$(pnix_conf_stem "$CONF_FILE")"
  PROFILE_ENTRY="$(find_profile_entry "$CONF_FILE" || true)"
  if [ "$EXPLICIT_CONF" != true ] && package_installed "$PROFILE_STEM"; then
    if [ "$PICKED_PROFILE" = true ] \
      || pnix_ui_confirm --default no \
        --prompt "$(pnix_msg msg.ui_recover_before_remove "$PROFILE_STEM")"; then
      if ! PNIX_STATE_LOCK_HELD=1 \
        "$PNIX_ROOT/bin/pnix-recover.sh" "$PROFILE_STEM" --yes; then
        log_err_t msg.snapshot_missing_package_installed "$PROFILE_STEM" "$PROFILE_STEM"
        exit 1
      fi
      SNAPSHOT_DIR="$(pnix_snapshot_installed_dir "$PROFILE_STEM" 2> /dev/null || true)"
      if [ -d "$SNAPSHOT_DIR" ] && pnix_snapshot_validate "$SNAPSHOT_DIR"; then
        FROM_SNAPSHOT=true
        CONF_FILE="${SNAPSHOT_DIR}/${PROFILE_STEM}.conf"
      else
        log_err_t msg.snapshot_missing_package_installed "$PROFILE_STEM" "$PROFILE_STEM"
        exit 1
      fi
    else
      log_err_t msg.snapshot_missing_package_installed "$PROFILE_STEM" "$PROFILE_STEM"
      exit 1
    fi
  fi
fi

# ------------------------------------------------------------------------------
# 8. HAND OFF TO BACKEND DRIVER
# ------------------------------------------------------------------------------
if [ ! -x "$DRIVER" ]; then
  log_err_t msg.backend_driver_not_found_or_not "$DRIVER"
  exit 1
fi

# Hooks disabled by --no-hooks or HOOKS=false: skip validation; the driver
# warns when the profile defines hooks and does not run them.
if pnix_hooks_enabled "$(pnix_conf_field "$CONF_FILE" HOOKS || true)"; then
  HOOKS_FILE="$(pnix_conf_hooks "$CONF_FILE")"
  if [ -f "$HOOKS_FILE" ] && ! pnix_bash_syntax_ok "$HOOKS_FILE"; then
    log_err_t msg.hooks_file_has_a_syntax_error "$HOOKS_FILE"
    exit 1
  fi
fi

export PNIX_OWNED_CLEANUP=1
log_info_t msg.removing_profile "${PROFILE_STEM}"
if ! "$DRIVER" "$CONF_FILE" "${BACKEND_FLAGS[@]}"; then
  log_err_t msg.backend_failed_for_profile_state_left "${PROFILE_STEM}"
  exit 1
fi

if [ "$NO_CLEANUP" != true ]; then
  pnix_prompt_remove_config "$CONF_FILE" "$PROFILE_STEM"
  pnix_remove_owned_paths "$CONF_FILE" "$PROFILE_STEM"
fi

if [ "$FROM_SNAPSHOT" = true ]; then
  if [ "${PNIX_NO_HOOKS:-0}" = "1" ]; then
    if pnix_ui_confirm --default no \
      --prompt "$(pnix_msg msg.ui_delete_snapshot "$PROFILE_STEM")"; then
      pnix_snapshot_rm "$SNAPSHOT_DIR" && log_info_t msg.snapshot_deleted "$SNAPSHOT_DIR"
    else
      log_info_t msg.snapshot_kept "$SNAPSHOT_DIR"
    fi
  else
    pnix_snapshot_rm "$SNAPSHOT_DIR" && log_info_t msg.snapshot_deleted "$SNAPSHOT_DIR"
  fi
fi

# ------------------------------------------------------------------------------
# 9. UPDATE PROFILE STATE (only after backend success)
# ------------------------------------------------------------------------------
if [ -n "$PROFILE_ENTRY" ]; then
  if [ -L "$PROFILE_ENTRY" ]; then
    rm -f "$PROFILE_ENTRY"
    log_info_t msg.removed_symlink "$PROFILE_ENTRY"
  elif [ -e "$PROFILE_ENTRY" ]; then
    # profiles/ must only hold symlinks: park the real entry in cached_profiles/.
    # It is archived into unused/ only when -u is given (handled below).
    if move_to_cached "$PROFILE_ENTRY"; then
      log_info_t msg.moved_into_cached_profiles "$MOVED_TO_CACHED"
      CONF_FILE="$MOVED_TO_CACHED"
    fi
  fi
else
  log_warn_t msg.no_entry_found_in_for_this "${PROFILES_DIR}"
fi

# The profile unit is the local directory (or single-file .conf) that backs the
# conf. An explicit external file is archived too, but upstream definitions are
# read-only and must never be archived.
PROFILE_UNIT=""
if [ -d "${CACHED_DIR}/${PROFILE_STEM}" ]; then
  PROFILE_UNIT="${CACHED_DIR}/${PROFILE_STEM}"
elif [ -f "${CACHED_DIR}/${PROFILE_STEM}.conf" ]; then
  PROFILE_UNIT="${CACHED_DIR}/${PROFILE_STEM}.conf"
elif [ -f "$CONF_FILE" ] && [ ! -L "$CONF_FILE" ]; then
  case "$CONF_FILE" in
    "${UPSTREAM_CACHED_DIR}"/*) ;;
    *) PROFILE_UNIT="$CONF_FILE" ;;
  esac
fi

if [ "$DO_UNUSED" = true ]; then
  if [ -n "$PROFILE_UNIT" ]; then
    archive_to_unused "$PROFILE_UNIT"
  elif pnix_profile_is_upstream "$CONF_FILE"; then
    log_info_t msg.upstream_profile_not_archived "$PROFILE_STEM"
  fi
fi

# Drop a dangling single-file symlink left in cached_profiles/.
if [ -L "${CACHED_DIR}/${PROFILE_STEM}.conf" ]; then
  rm -f "${CACHED_DIR}/${PROFILE_STEM}.conf"
  log_info_t msg.removed_cached_symlink_conf "${CACHED_DIR}" "${PROFILE_STEM}"
fi

# ------------------------------------------------------------------------------
# 10. GC FOLLOW-UP
# ------------------------------------------------------------------------------
GC_BIN=""
if [ -n "${PNIX_GC_BIN:-}" ] && [ -x "${PNIX_GC_BIN}" ]; then
  GC_BIN="${PNIX_GC_BIN}"
elif [ -x "${PNIX_ROOT}/bin/pnix-gc.sh" ]; then
  GC_BIN="${PNIX_ROOT}/bin/pnix-gc.sh"
elif [ -x "${PNIX_ROOT}/bin/pnix-gc" ]; then
  GC_BIN="${PNIX_ROOT}/bin/pnix-gc"
elif command -v pnix-gc > /dev/null 2>&1; then
  GC_BIN="$(command -v pnix-gc)"
fi

run_gc() {
  if [ -n "$GC_BIN" ] && [ -x "$GC_BIN" ]; then
    "$GC_BIN"
  elif command -v pnix-gc > /dev/null 2>&1; then
    pnix-gc
  else
    log_warn_t msg.pnix_gc_not_found_skipping_garbage
  fi
}

if [ "${PNIX_SKIP_GC:-0}" = "1" ]; then
  log_info_t msg.skipped_pnix_gc
elif [ "$DO_GC" = true ]; then
  run_gc
elif [ "${ASSUME_NO:-false}" = "true" ]; then
  log_info_t msg.skipped_pnix_gc
elif [ "${ASSUME_YES:-false}" = "true" ]; then
  run_gc
elif [ "${PNIX_NO_PROMPT:-0}" = "1" ]; then
  log_info_t msg.skipped_pnix_gc_non_interactive
elif pnix_ui_confirm --default no --prompt "$(pnix_msg msg.ui_run_gc_now)"; then
  run_gc
else
  log_info_t msg.skipped_pnix_gc
fi

log_info_t msg.profile_removed "${PROFILE_STEM}"
