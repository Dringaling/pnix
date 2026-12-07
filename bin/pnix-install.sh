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

# ------------------------------------------------------------------------------
# 4. HELP
# ------------------------------------------------------------------------------
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help "$(basename "$0")" "" "${PNIX_BACKEND}ix-install"
  exit 0
fi

PROFILES_DIR="$(pnix_local_profiles_dir)"
CACHED_DIR="$(pnix_local_cached_dir)"
UPSTREAM_CACHED_DIR="$(pnix_upstream_cached_dir)"
DRIVER="${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-install.sh"

mkdir -p "$PROFILES_DIR" "$CACHED_DIR"

# ------------------------------------------------------------------------------
# 5. ARGUMENT PARSING
# ------------------------------------------------------------------------------
DO_ALL=false
DO_LINK=false
DO_OVERWRITE=false
ASSUME_YES=false
ASSUME_NO=false
UPDATE_REQUESTED=false
FORCE_REINSTALL=false
POSITIONAL=()
BACKEND_FLAGS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h | --help)
      show_help "$(basename "$0")" "" "${PNIX_BACKEND}ix-install"
      exit 0
      ;;
    -a | --all)
      DO_ALL=true
      shift
      ;;
    -l | --link)
      DO_LINK=true
      shift
      ;;
    -o | --overwrite)
      DO_OVERWRITE=true
      shift
      ;;
    -y | --yes | --assume-yes | --no-confirm)
      ASSUME_YES=true
      shift
      ;;
    -u | --update)
      UPDATE_REQUESTED=true
      shift
      ;;
    -f | --force)
      FORCE_REINSTALL=true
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

pnix_workspace_ensure || exit 1
pnix_state_lock || exit 1

if [ "$DO_ALL" = false ] && [ ${#POSITIONAL[@]} -eq 0 ]; then
  if pnix_ui_enabled; then
    if PICKED="$(pnix_pick_profiles --source enabled --multi \
      --prompt "$(pnix_msg msg.ui_pick_profile)" \
      --header "$(pnix_msg msg.ui_profile_search)")"; then
      PICK_RC=0
    else
      PICK_RC=$?
    fi
    case "$PICK_RC" in
      0) mapfile -t POSITIONAL <<< "$PICKED" ;;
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
    show_help "$(basename "$0")" "" "${PNIX_BACKEND}ix-install"
    exit 1
  fi
fi

PNIX_ASSUME_YES=0
PNIX_ASSUME_NO=0
[ "$ASSUME_YES" = true ] && PNIX_ASSUME_YES=1
[ "$ASSUME_NO" = true ] && PNIX_ASSUME_NO=1
export PNIX_ASSUME_YES PNIX_ASSUME_NO

pnix_cli_resolve_yes_no ASSUME_YES ASSUME_NO

if [ "$FORCE_REINSTALL" = true ]; then
  export PNIX_FORCE=1
elif [ -n "${PNIX_FORCE:-}" ]; then
  export PNIX_FORCE
else
  export PNIX_FORCE=0
fi

if [ "$ASSUME_NO" = true ]; then
  export PNIX_UPDATE=0
elif [ "$UPDATE_REQUESTED" = true ] || [ "$ASSUME_YES" = true ]; then
  export PNIX_UPDATE=1
elif [ -n "${PNIX_UPDATE:-}" ]; then
  export PNIX_UPDATE
fi

# ------------------------------------------------------------------------------
# 6. HELPERS
# ------------------------------------------------------------------------------
# Validate that a .conf defines the required fields and a valid NAME.
# Returns 0 when valid, 1 when fields are missing/unreadable or the file is not
# valid bash, 2 when NAME is invalid (bad charset, reserved command name, or too
# long once prefixed).
conf_is_valid() {
  local file="$1" name stem
  [ -f "$file" ] || return 1
  pnix_file_is_text "$file" || return 1
  pnix_bash_syntax_ok "$file" || return 1
  name="$(
    . "$file" > /dev/null 2>&1 || exit 1
    for v in NAME VERSION DESC DEPS; do
      [ -n "${!v+x}" ] || exit 1
    done
    printf '%s\n' "$NAME"
  )" || return 1
  conf_name_is_valid "$name" || return 2
  stem="$(pnix_conf_stem "$file")"
  [ "$name" = "$stem" ] || return 3
  return 0
}

# Resolve a user-supplied profile argument to its real .conf path.
resolve_conf() {
  pnix_resolve_conf "${1:-}" "$PROFILES_DIR" "$CACHED_DIR" "$UPSTREAM_CACHED_DIR"
}

# Import an external .conf into cached_profiles/<distro>/<stem>/.
# Copies the .conf and a sibling <stem>-hooks.sh (when present); the caller's
# files are never modified. Re-running with identical content reuses the cached
# copy; different content asks before replacing it (Enter = no).
IMPORTED_DIR=""
IMPORTED_CONF=""
IMPORTED_HOOKS=""
IMPORTED_NEW=0
# Ask before replacing an existing cached profile whose content differs.
# Enter (and any answer other than y/yes) keeps the cached copy.
# --overwrite skips the question; non-interactive runs default to "no".
pnix_import_overwrite_ok() {
  local dir="${1:-}"
  if [ "$DO_OVERWRITE" = true ]; then
    return 0
  fi
  if ! pnix_is_interactive; then
    return 1
  fi
  pnix_ui_confirm --default no --prompt "$(pnix_msg msg.ui_overwrite_cached "$dir")"
}

# Copy regular files from <src>/assets into <dest>, skipping symlinks.
pnix_copy_assets() {
  local src="${1:-}" dest="${2:-}" file rel
  [ -d "$src" ] || return 0
  mkdir -p "$dest" || return 1
  while IFS= read -r -d '' file; do
    rel="${file#"$src"/}"
    pnix_file_is_text "$file" || return 1
    mkdir -p "${dest}/$(dirname "$rel")" || return 1
    cp --preserve=mode,timestamps -- "$file" "${dest}/${rel}" || return 1
  done < <(find "$src" -type f -print0 | LC_ALL=C sort -z)
}

# Return 0 when both asset directories hold the same regular files.
pnix_assets_match() {
  local src="${1:-}" dest="${2:-}" src_digest dest_digest
  if [ ! -d "$src" ] && [ ! -d "$dest" ]; then
    return 0
  fi
  [ -d "$src" ] && [ -d "$dest" ] || return 1
  src_digest="$(pnix_assets_digest "$src")" || return 1
  dest_digest="$(pnix_assets_digest "$dest")" || return 1
  [ "$src_digest" = "$dest_digest" ]
}

import_profile() {
  local conf="$1" stem dir src_dir src_hooks cached_hooks move_source=0
  local tmp_conf tmp_hooks src_assets cached_assets tmp_assets old_assets
  # Files already inside profiles/ are pnix-managed entries: move them.
  # External caller files are only copied and must stay untouched.
  case "$conf" in
    "${PROFILES_DIR}"/*) move_source=1 ;;
  esac
  stem="$(pnix_conf_stem "$conf")"
  dir="${CACHED_DIR}/${stem}"
  src_dir="$(dirname "$conf")"
  src_hooks="${src_dir}/${stem}-hooks.sh"
  cached_hooks="${dir}/${stem}-hooks.sh"
  src_assets="${src_dir}/assets"
  cached_assets="${dir}/assets"
  # A real profile directory in profiles/ is moved as a whole so its hooks and
  # any extra files survive and profiles/ keeps only symlinks. A name collision
  # with cached_profiles/ is reported instead of overwritten.
  if [ "$move_source" -eq 1 ] && [ "$src_dir" = "${PROFILES_DIR}/${stem}" ] && [ ! -L "$src_dir" ]; then
    if [ -e "$dir" ] || [ -L "$dir" ]; then
      log_err_t msg.cached_profile_already_exists_at_with "$stem" "$dir"
      return 1
    fi
    mv "$src_dir" "$dir" || return 1
    IMPORTED_DIR="$dir"
    IMPORTED_CONF="${dir}/${stem}.conf"
    IMPORTED_HOOKS=""
    [ ! -f "${dir}/${stem}-hooks.sh" ] || IMPORTED_HOOKS="${dir}/${stem}-hooks.sh"
    IMPORTED_NEW=0
    log_info_t msg.imported_profile_into_moved_from "$dir" "$PROFILES_DIR"
    return 0
  fi
  if [ -e "$dir" ] || [ -L "$dir" ]; then
    if [ -f "${dir}/${stem}.conf" ] && cmp -s "$conf" "${dir}/${stem}.conf" \
      && { [ ! -f "$src_hooks" ] || { [ -f "$cached_hooks" ] && cmp -s "$src_hooks" "$cached_hooks"; }; } \
      && pnix_assets_match "$src_assets" "$cached_assets"; then
      IMPORTED_DIR="$dir"
      IMPORTED_CONF="${dir}/${stem}.conf"
      IMPORTED_NEW=0
      log_info_t msg.profile_already_imported_at_source_left "${dir}"
      return 0
    fi
    if ! pnix_import_overwrite_ok "$dir"; then
      log_err_t msg.cached_profile_already_exists_at_with "${stem}" "$dir"
      log_err_t msg.source_left_unchanged_answer_y_or
      return 1
    fi
    tmp_conf="${dir}/.${stem}.conf.new.$$"
    tmp_hooks="${dir}/.${stem}-hooks.sh.new.$$"
    if ! cp --preserve=mode,timestamps "$conf" "$tmp_conf"; then
      rm -f "$tmp_conf"
      return 1
    fi
    if [ -f "$src_hooks" ] && ! cp --preserve=mode,timestamps "$src_hooks" "$tmp_hooks"; then
      rm -f "$tmp_conf" "$tmp_hooks"
      return 1
    fi
    if ! mv -f "$tmp_conf" "${dir}/${stem}.conf"; then
      rm -f "$tmp_conf" "$tmp_hooks"
      return 1
    fi
    if [ -f "$src_hooks" ]; then
      if ! mv -f "$tmp_hooks" "$cached_hooks"; then
        return 1
      fi
      IMPORTED_HOOKS="$cached_hooks"
      log_info_t msg.overwrote_hooks_file_source_left_unchanged "${cached_hooks}"
    else
      rm -f "$cached_hooks"
      IMPORTED_HOOKS=""
    fi
    old_assets=""
    if [ -d "$cached_assets" ]; then
      old_assets="${dir}/.assets.old.$$"
      if ! mv "$cached_assets" "$old_assets"; then
        return 1
      fi
    fi
    if [ -d "$src_assets" ]; then
      tmp_assets="${dir}/.assets.new.$$"
      if ! pnix_copy_assets "$src_assets" "$tmp_assets"; then
        rm -rf "$tmp_assets"
        [ -z "$old_assets" ] || mv "$old_assets" "$cached_assets" || true
        return 1
      fi
      if ! mv "$tmp_assets" "$cached_assets"; then
        rm -rf "$tmp_assets"
        [ -z "$old_assets" ] || mv "$old_assets" "$cached_assets" || true
        return 1
      fi
    fi
    [ -z "$old_assets" ] || rm -rf "$old_assets"
    if [ "$move_source" -eq 1 ]; then
      rm -f "$conf"
      [ ! -f "$src_hooks" ] || rm -f "$src_hooks"
    fi
    IMPORTED_DIR="$dir"
    IMPORTED_CONF="${dir}/${stem}.conf"
    IMPORTED_NEW=0
    log_info_t msg.overwrote_cached_profile_at_source_left "${dir}"
    return 0
  fi
  if [ -e "${CACHED_DIR}/${stem}.conf" ] || [ -L "${CACHED_DIR}/${stem}.conf" ]; then
    log_err_t msg.a_flat_cached_profile_already_exists "${CACHED_DIR}" "${stem}"
    return 1
  fi
  mkdir -p "$dir" || return 1
  if ! cp --preserve=mode,timestamps "$conf" "${dir}/${stem}.conf"; then
    rm -f "${dir}/${stem}.conf"
    rmdir "$dir" 2> /dev/null || true
    return 1
  fi
  IMPORTED_DIR="$dir"
  IMPORTED_CONF="${dir}/${stem}.conf"
  IMPORTED_NEW=1
  if [ -f "$src_hooks" ]; then
    if ! cp --preserve=mode,timestamps "$src_hooks" "${dir}/${stem}-hooks.sh"; then
      rm -f "${dir}/${stem}-hooks.sh" "${dir}/${stem}.conf"
      rmdir "$dir" 2> /dev/null || true
      IMPORTED_DIR=""
      IMPORTED_CONF=""
      IMPORTED_NEW=0
      return 1
    fi
    IMPORTED_HOOKS="${dir}/${stem}-hooks.sh"
    log_info_t msg.copied_hooks_file_hooks_sh_source "${dir}" "${stem}"
  fi
  if [ -d "$src_assets" ] && ! pnix_copy_assets "$src_assets" "${dir}/assets"; then
    rm -rf "${dir}/assets" "${dir}/${stem}-hooks.sh" "${dir}/${stem}.conf"
    rmdir "$dir" 2> /dev/null || true
    IMPORTED_DIR=""
    IMPORTED_CONF=""
    IMPORTED_HOOKS=""
    IMPORTED_NEW=0
    return 1
  fi
  if [ "$move_source" -eq 1 ]; then
    rm -f "$conf"
    [ ! -f "$src_hooks" ] || rm -f "$src_hooks"
    log_info_t msg.imported_profile_into_moved_from "${dir}" "${PROFILES_DIR}"
  else
    log_info_t msg.imported_profile_into_source_left_unchanged "${dir}"
  fi
  return 0
}

# Ensure the profile is registered under profiles/<distro>/.
# Sets REGISTERED_CONF/REGISTERED_ENTRY for the build and cleanup steps.
# CREATED_SYMLINK=1 marks a new symlink so a failed build can roll it back.
CREATED_SYMLINK=0
REGISTERED_CONF=""
REGISTERED_ENTRY=""
register_profile() {
  local conf="$1" stem target entry flat_entry
  stem="$(pnix_conf_stem "$conf")"
  entry="${PROFILES_DIR}/${stem}"
  flat_entry="${PROFILES_DIR}/${stem}.conf"

  case "$conf" in
    "${CACHED_DIR}/${stem}/"*)
      target="$(dirname "$conf")"
      ;;
    "${CACHED_DIR}"/*)
      # Single-file cached profile: keep the entry pointed at the file.
      target="$conf"
      entry="$flat_entry"
      ;;
    "${UPSTREAM_CACHED_DIR}/${stem}/"*)
      target="$(dirname "$conf")"
      ;;
    "${UPSTREAM_CACHED_DIR}"/*)
      target="$conf"
      entry="$flat_entry"
      ;;
    *)
      import_profile "$conf" || return 1
      conf="$IMPORTED_CONF"
      target="$IMPORTED_DIR"
      ;;
  esac

  # Directory layout: drop a stale flat symlink left by an older install.
  if [ "$target" = "$IMPORTED_DIR" ] && [ -L "$flat_entry" ]; then
    rm -f "$flat_entry"
    log_info_t msg.replaced_single_file_entry_with_the "$flat_entry"
  fi

  if [ -L "$entry" ]; then
    if [ "$(readlink -f "$entry")" != "$(readlink -f "$target")" ]; then
      ln -sfn "$(pnix_profile_symlink_rel "$target")" "$entry"
    fi
  elif [ -e "$entry" ]; then
    log_err_t msg.cannot_register_already_exists_and_is "${stem}" "$entry"
    return 1
  else
    ln -sfn "$(pnix_profile_symlink_rel "$target")" "$entry"
    CREATED_SYMLINK=1
  fi

  REGISTERED_CONF="$conf"
  REGISTERED_ENTRY="$entry"
  return 0
}

rollback_profile() {
  local entry="${REGISTERED_ENTRY:-}"
  if [ "$CREATED_SYMLINK" -eq 1 ] && [ -L "$entry" ]; then
    rm -f "$entry"
    log_warn_t msg.rolled_back_symlink "$entry"
  fi
  # Only remove files this run copied; a reused cached profile is left alone.
  if [ "$IMPORTED_NEW" -eq 1 ] && [ -n "$IMPORTED_DIR" ]; then
    if [ -n "$IMPORTED_HOOKS" ]; then
      rm -f "$IMPORTED_HOOKS"
    fi
    [ -z "$IMPORTED_CONF" ] || rm -f "$IMPORTED_CONF"
    rmdir "$IMPORTED_DIR" 2> /dev/null || true
  fi
}

# Print a profile WARNING and ask before installing. Enter keeps the default
# "no". PNIX_NO_PROMPT/non-TTY also uses that default, so unattended runs must
# pass -y/--yes to accept a warning.
pnix_confirm_profile_warning() {
  local stem="$1" warning="$2"
  [ -n "${warning//[[:space:]]/}" ] || return 0
  pnix_print_warning "$warning"
  if [ "$ASSUME_NO" = true ]; then
    log_err_t msg.profile_declares_a_warning_refusing_to "${stem}"
    return 1
  fi
  if [ "$ASSUME_YES" = true ]; then
    return 0
  fi
  if ! pnix_is_interactive; then
    log_err_t msg.profile_declares_a_warning_not_installing "${stem}"
    log_err_t msg.review_it_and_re_run_with
    return 1
  fi
  if pnix_ui_confirm --default no --prompt "$(pnix_msg msg.ui_continue_installing "$stem")"; then
    return 0
  fi
  log_info_t msg.skipped_profile "${stem}"
  return 1
}

# Install a single profile. Returns the backend's exit code.
install_one() {
  local conf="$1" stem hooks warning rc=0 snap_pkg="" snap_token=""
  local old_snapshot="" old_digest="" new_digest="" conflict=""
  stem="$(pnix_conf_stem "$conf")"
  unset PNIX_OLD_PROFILE_DIR PNIX_NEW_PROFILE_DIR

  CREATED_SYMLINK=0
  IMPORTED_DIR=""
  IMPORTED_CONF=""
  IMPORTED_HOOKS=""
  IMPORTED_NEW=0
  REGISTERED_CONF="$conf"
  REGISTERED_ENTRY=""

  conf_is_valid "$conf" || rc=$?
  if [ "$rc" -ne 0 ]; then
    if [ "$rc" -eq 2 ]; then
      log_err_t msg.conf_has_an_invalid_name_use "${stem}"
    elif [ "$rc" -eq 3 ]; then
      log_err_t msg.profile_name_must_match_directory_and_file "${stem}"
    else
      log_err_t msg.conf_is_missing_required_fields_name "${stem}"
    fi
    return 1
  fi

  local cur_tok="" check_name="" check_pkg="" inst_pkg=""
  cur_tok="$(pnix_token 2> /dev/null || true)"
  if [ -n "$cur_tok" ]; then
    check_name="$(pnix_conf_field "$conf" NAME || true)"
    [ -n "$check_name" ] || check_name="$stem"
    check_pkg="$(pnix_pkg_name "$check_name" "$cur_tok" 2> /dev/null || true)"
    if [ -n "$check_pkg" ] && pnix_pkg_is_other_user "$check_pkg"; then
      while IFS=$'\t' read -r inst_pkg _; do
        if [ "$inst_pkg" = "$check_pkg" ]; then
          pnix_log_case_d_conflict "$check_name" "$check_pkg" "$cur_tok"
          return 1
        fi
      done < <(pnix_list_installed_tsv || true)
    fi
  fi

  warning="$(pnix_conf_field "$conf" WARNING || true)"
  pnix_confirm_profile_warning "$stem" "$warning" || return 1

  if ! register_profile "$conf"; then
    return 1
  fi

  if [ -d "$(dirname "$REGISTERED_CONF")" ] \
    && [ "$(basename "$(dirname "$REGISTERED_CONF")")" = "$stem" ]; then
    if ! pnix_profile_validate "$(dirname "$REGISTERED_CONF")"; then
      log_err_t msg.profile_invalid_text_or_layout "${stem}"
      rollback_profile
      return 1
    fi
  fi

  # Hooks disabled by --no-hooks or HOOKS=false: skip validation and tips.
  # The driver still warns when the profile actually defines hooks.
  if pnix_hooks_enabled "$(pnix_conf_field "$conf" HOOKS || true)"; then
    hooks="$(pnix_conf_hooks "$REGISTERED_CONF")"
    if [ -f "$hooks" ] && { ! pnix_file_is_text "$hooks" || ! pnix_bash_syntax_ok "$hooks"; }; then
      log_err_t msg.hooks_file_has_a_syntax_error "$hooks"
      rollback_profile
      return 1
    fi

    # Both layouts are valid; nudge towards the directory layout and split hooks.
    if [ "$(dirname "$REGISTERED_CONF")" = "$CACHED_DIR" ]; then
      log_info_t msg.tip_store_this_profile_as_conf "${CACHED_DIR}" "${stem}" "${stem}" "${stem}"
    fi
    if [ ! -f "$hooks" ] && pnix_conf_has_inline_hooks "$REGISTERED_CONF"; then
      log_info_t msg.tip_move_post_install_post_remove "${hooks}"
    fi
  fi

  if conflict="$(pnix_snapshot_duplicate_owned "$REGISTERED_CONF" "$stem")"; then
    log_err_t msg.snapshot_owned_conflict "$stem" "$conflict"
    rollback_profile
    return 1
  fi

  snap_pkg="$(pnix_pkg_name "$stem" 2> /dev/null || true)"
  snap_token="$(pnix_token 2> /dev/null || true)"
  if [ -n "$snap_pkg" ] && [ -n "$snap_token" ]; then
    if ! pnix_snapshot_prepare "$REGISTERED_CONF" "$stem" "$snap_pkg" "$snap_token"; then
      rollback_profile
      return 1
    fi
    old_snapshot="$(pnix_snapshot_installed_dir "$stem")"
    if [ -d "$old_snapshot" ]; then
      old_digest="$(pnix_snapshot_meta "$old_snapshot" DIGEST || true)"
      new_digest="$(pnix_snapshot_meta "$(pnix_snapshot_staging_dir "$stem")" DIGEST || true)"
      if [ -n "$old_digest" ] && [ "$old_digest" != "$new_digest" ]; then
        PNIX_OLD_PROFILE_DIR="$old_snapshot"
        PNIX_NEW_PROFILE_DIR="$(pnix_snapshot_staging_dir "$stem")"
        export PNIX_OLD_PROFILE_DIR PNIX_NEW_PROFILE_DIR
      fi
    fi
  fi

  log_info_t msg.installing_profile "${stem}"
  if ! "$DRIVER" "$REGISTERED_CONF" "${BACKEND_FLAGS[@]}"; then
    log_err_t msg.backend_failed_for "${stem}"
    if [ -d "$(pnix_snapshot_staging_dir "$stem" 2> /dev/null || true)" ]; then
      log_info_t msg.snapshot_left "$(pnix_snapshot_staging_dir "$stem")"
    fi
    unset PNIX_OLD_PROFILE_DIR PNIX_NEW_PROFILE_DIR
    rollback_profile
    return 1
  fi

  if [ -n "${PNIX_OLD_PROFILE_DIR:-}" ] && [ -n "$snap_pkg" ]; then
    pnix_snapshot_prune_paths "$PNIX_OLD_PROFILE_DIR" \
      "$(pnix_snapshot_staging_dir "$stem")/${stem}.conf" "$stem"
  fi
  unset PNIX_OLD_PROFILE_DIR PNIX_NEW_PROFILE_DIR

  if [ -n "$snap_pkg" ] && [ -n "$snap_token" ]; then
    pnix_snapshot_finalize "$stem" || log_warn_t msg.snapshot_failed "$stem"
  fi

  local summary_pkg summary_rec
  summary_pkg="$(pnix_pkg_name "$stem" 2> /dev/null || true)"
  summary_rec=""
  if [ -n "$summary_pkg" ]; then
    summary_rec="$(pnix_record_get "$summary_pkg" || true)"
  fi
  pnix_print_install_summary "$REGISTERED_CONF" "$summary_pkg" "${summary_rec#* }"

  if [ "$DO_ALL" != true ] && [ "${#POSITIONAL[@]}" -eq 1 ] && pnix_ui_enabled; then
    log_info_t msg.recommend_hint "$stem"
  fi

  if [ "$DO_LINK" = true ]; then
    local link_name target
    link_name="$(basename "$REGISTERED_ENTRY")"
    target="${PWD}/${link_name}"
    if [ -e "$target" ] || [ -L "$target" ]; then
      log_warn_t msg.skipping_link_already_exists "$target"
    else
      ln -sfn "$(readlink -f "$REGISTERED_ENTRY")" "$target"
      log_info_t msg.linked "$target" "$(readlink -f "$REGISTERED_ENTRY")"
    fi
  fi

  return 0
}

# ------------------------------------------------------------------------------
# 7. DISPATCH
# ------------------------------------------------------------------------------
if [ ! -x "$DRIVER" ]; then
  log_err_t msg.backend_driver_not_found_or_not "$DRIVER"
  exit 1
fi

EXIT_CODE=0

if [ "$DO_ALL" = true ]; then
  profiles=()
  while IFS= read -r prof; do
    profiles+=("$(readlink -f "$prof" 2> /dev/null || printf '%s\n' "$prof")")
  done < <(pnix_profile_confs "$PROFILES_DIR")

  if [ ${#profiles[@]} -eq 0 ]; then
    log_warn_t msg.no_profiles_found_in "${PROFILES_DIR}"
    exit 0
  fi

  for prof in "${profiles[@]}"; do
    if ! install_one "$prof"; then
      EXIT_CODE=1
    fi
  done
else
  for target_arg in "${POSITIONAL[@]}"; do
    if ! CONF_FILE="$(resolve_conf "$target_arg")"; then
      log_err_t msg.profile_not_found "$target_arg"
      EXIT_CODE=1
      continue
    fi
    if ! install_one "$CONF_FILE"; then
      EXIT_CODE=1
    fi
  done
fi

exit "$EXIT_CODE"
