#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

# ------------------------------------------------------------------------------
# 1. LOCATE PROJECT ROOT (resolve symlinks)
# ------------------------------------------------------------------------------
PNIX_ROOT="$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

# ------------------------------------------------------------------------------
# 2. LOAD SHARED LIBRARIES
# ------------------------------------------------------------------------------
# shellcheck source=../utils/bootstrap.sh
. "${PNIX_ROOT}/utils/bootstrap.sh"
pnix_bootstrap_frontend
# shellcheck source=../utils/list.sh
. "${PNIX_ROOT}/utils/list.sh"
# shellcheck source=../utils/profile.sh
. "${PNIX_ROOT}/utils/profile.sh"
# shellcheck source=../utils/profile-picker.sh
. "${PNIX_ROOT}/utils/profile-picker.sh"
# shellcheck source=../utils/ownership.sh
. "${PNIX_ROOT}/utils/ownership.sh"
# shellcheck source=../utils/snapshot.sh
. "${PNIX_ROOT}/utils/snapshot.sh"
# shellcheck source=../utils/notify.sh
. "${PNIX_ROOT}/utils/notify.sh"

# ------------------------------------------------------------------------------
# 3. DETECT ENVIRONMENT
# ------------------------------------------------------------------------------
pnix_header_show "$@"
pnix_self_update_autocheck "$@"
pnix_require_nonroot || exit 1

# ------------------------------------------------------------------------------
# 4. ARGUMENT PARSING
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

PROFILES_DIR="$(pnix_local_profiles_dir)"
CACHED_DIR="$(pnix_local_cached_dir)"
UPSTREAM_CACHED_DIR="$(pnix_upstream_cached_dir)"
DRIVER="${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-install.sh"

mkdir -p "$PROFILES_DIR" "$CACHED_DIR"

pnix_workspace_ensure || exit 1
pnix_state_lock || exit 1

if [ "$DO_ALL" = false ] && [ ${#POSITIONAL[@]} -eq 0 ]; then
  if pnix_ui_enabled; then
    if PICKED="$(pnix_pick_profiles --source available --state enabled --frontend install --multi \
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

if pnix_is_interactive; then
  if [ -z "${PNIX_UPDATE:-}" ] && [ "$UPDATE_REQUESTED" != true ] \
    && [ "$ASSUME_YES" != true ] && [ "$ASSUME_NO" != true ]; then
    opt_update="$(pnix_msg msg.install_mode_update)"
    opt_only="$(pnix_msg msg.install_mode_only)"
    opt_skip="$(pnix_msg msg.install_mode_skip)"
    mode_choice="$(pnix_ui_menu --with-desc --header "$(pnix_msg msg.install_mode_header)" -- \
      "$opt_update"$'\t'"$(pnix_msg msg.install_mode_update_desc)" \
      "$opt_only"$'\t'"$(pnix_msg msg.install_mode_only_desc)" \
      "$opt_skip"$'\t'"$(pnix_msg msg.install_mode_skip_desc)" || true)"
    case "$mode_choice" in
      "$opt_update") export PNIX_UPDATE=1 ;;
      "$opt_only") export PNIX_UPDATE=0 ;;
      *)
        log_info_t msg.ui_cancelled
        exit 0
        ;;
    esac
  fi
  if [ "$ASSUME_YES" != true ] && [ "$ASSUME_NO" != true ]; then
    if pnix_ui_confirm --default no --prompt "$(pnix_msg msg.install_confirm_auto_yes)"; then
      ASSUME_YES=true
    fi
  fi
fi

PNIX_ASSUME_YES=0
PNIX_ASSUME_NO=0
[ "$ASSUME_YES" = true ] && PNIX_ASSUME_YES=1
[ "$ASSUME_NO" = true ] && PNIX_ASSUME_NO=1
export PNIX_ASSUME_YES PNIX_ASSUME_NO

# ------------------------------------------------------------------------------
# 6. HELPERS
# ------------------------------------------------------------------------------
# Import an external .conf into cached_profiles/<distro>/<stem>/.
# Copies the .conf and a sibling <stem>-hooks.sh (when present); the caller's
# files are never modified. Re-running with identical content reuses the cached
# copy; different content asks before replacing it (Enter = no).
IMPORTED_DIR=""
IMPORTED_CONF=""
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

# Stage a profile directory (.conf, optional -hooks.sh, optional text assets/)
# into <stage_root>/<stem> so callers can swap it atomically.
_pnix_stage_profile_dir() {
  local stage_root="$1" conf="$2" stem="$3" src_hooks="$4" src_assets="$5"
  local stage="${stage_root}/${stem}" asset_file
  mkdir -p "$stage" || return 1
  cp --preserve=mode,timestamps "$conf" "${stage}/${stem}.conf" || return 1
  if [ -f "$src_hooks" ]; then
    cp --preserve=mode,timestamps "$src_hooks" "${stage}/${stem}-hooks.sh" || return 1
  fi
  if [ -d "$src_assets" ]; then
    _pnix_profile_copy_unit "$src_assets" "${stage}/assets" || return 1
    while IFS= read -r -d '' asset_file; do
      pnix_file_is_text "$asset_file" || return 1
    done < <(find "${stage}/assets" -type f -print0)
  fi
  return 0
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
  local src_assets cached_assets stage_root stage backup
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
    local rc=0
    pnix_profile_normalize_entry "$src_dir" "$CACHED_DIR" > /dev/null || rc=$?
    if [ "$rc" -eq 2 ]; then
      log_err_t msg.cached_profile_already_exists_at_with "$stem" "$dir"
      return 1
    elif [ "$rc" -ne 0 ]; then
      return 1
    fi
    IMPORTED_DIR="$dir"
    IMPORTED_CONF="${dir}/${stem}.conf"
    IMPORTED_NEW=0
    log_info_t msg.imported_profile_into_moved_from "$dir" "$PROFILES_DIR"
    return 0
  fi

  local is_overwrite=0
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
    is_overwrite=1
  elif [ -e "${CACHED_DIR}/${stem}.conf" ] || [ -L "${CACHED_DIR}/${stem}.conf" ]; then
    log_err_t msg.a_flat_cached_profile_already_exists "${CACHED_DIR}" "${stem}"
    return 1
  fi

  stage_root="$(mktemp -d "${CACHED_DIR}/.${stem}.stage.XXXXXX")" || return 1
  stage="${stage_root}/${stem}"
  if ! _pnix_stage_profile_dir "$stage_root" "$conf" "$stem" "$src_hooks" "$src_assets"; then
    rm -rf "$stage_root"
    return 1
  fi

  if [ "$is_overwrite" -eq 1 ]; then
    backup="${CACHED_DIR}/.${stem}.old.$$"
    if ! mv "$dir" "$backup"; then
      rm -rf "$stage_root"
      return 1
    fi
    if ! mv "$stage" "$dir"; then
      local err=""
      if ! err="$(mv "$backup" "$dir" 2>&1)"; then
        log_warn_t msg.rollback_failed "$dir" "${err:-restore backup failed}"
      fi
      rm -rf "$stage_root"
      return 1
    fi
    rm -rf "$backup" "$stage_root"
    IMPORTED_NEW=0
  else
    if ! mv "$stage" "$dir"; then
      rm -rf "$stage_root"
      return 1
    fi
    rm -rf "$stage_root"
    IMPORTED_NEW=1
  fi

  IMPORTED_DIR="$dir"
  IMPORTED_CONF="${dir}/${stem}.conf"
  if [ -f "$src_hooks" ]; then
    if [ "$is_overwrite" -eq 1 ]; then
      log_info_t msg.overwrote_hooks_file_source_left_unchanged "$cached_hooks"
    else
      log_info_t msg.copied_hooks_file_hooks_sh_source "$dir" "$stem"
    fi
  fi

  if [ "$move_source" -eq 1 ]; then
    rm -f "$conf"
    [ ! -f "$src_hooks" ] || rm -f "$src_hooks"
  fi
  if [ "$is_overwrite" -eq 1 ]; then
    log_info_t msg.overwrote_cached_profile_at_source_left "$dir"
  elif [ "$move_source" -eq 1 ]; then
    log_info_t msg.imported_profile_into_moved_from "$dir" "$PROFILES_DIR"
  else
    log_info_t msg.imported_profile_into_source_left_unchanged "$dir"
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
  local entry="${REGISTERED_ENTRY:-}" cached_base="" rel="" err=""
  if [ "$CREATED_SYMLINK" -eq 1 ] && [ -L "$entry" ]; then
    rm -f "$entry"
    log_warn_t msg.rolled_back_symlink "$entry"
  fi
  # Only remove directories this run copied; a reused cached profile is left alone.
  if [ "$IMPORTED_NEW" -eq 1 ] && [ -n "$IMPORTED_DIR" ]; then
    cached_base="${CACHED_DIR:-}"
    cached_base="${cached_base%/}"
    if [ -z "$cached_base" ]; then
      log_warn_t msg.rollback_failed "$IMPORTED_DIR" "unsafe path: CACHED_DIR is empty"
      return 0
    fi
    case "$IMPORTED_DIR" in
      "${cached_base}/"*)
        rel="${IMPORTED_DIR#"${cached_base}/"}"
        ;;
      *)
        log_warn_t msg.rollback_failed "$IMPORTED_DIR" "unsafe path: outside CACHED_DIR"
        return 0
        ;;
    esac
    if [ -z "$rel" ] || [ "$rel" = "." ] || [ "$rel" = ".." ] \
      || [[ "$rel" == */* ]] || [[ "$IMPORTED_DIR" == *"/.."* ]]; then
      log_warn_t msg.rollback_failed "$IMPORTED_DIR" "unsafe path: not a direct child of CACHED_DIR"
      return 0
    fi
    if [ -L "$IMPORTED_DIR" ] || [ ! -d "$IMPORTED_DIR" ]; then
      log_warn_t msg.rollback_failed "$IMPORTED_DIR" "unsafe path: not a non-symlink directory"
      return 0
    fi
    if ! err="$(rm -rf -- "$IMPORTED_DIR" 2>&1)"; then
      log_warn_t msg.rollback_failed "$IMPORTED_DIR" "${err:-rm failed}"
    fi
  fi
  return 0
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

CUR_TOKEN="$(pnix_token 2> /dev/null || true)"
OWNERSHIP_INV_LOADED=0
export PNIX_INSTALL_ORIGIN="${PNIX_INSTALL_ORIGIN:-manual}"
PNIX_PROFILE_STACK="${PNIX_PROFILE_STACK:-}"
declare -A PRE_DEP_DONE=()

# Install all PRE_DEP_PROFILES (and xbps-src-tools / vup-tools when SRC_DEPS /
# VUP_DEPS is non-empty) declared by a profile, in DFS order, before registering
# or building the parent.
install_pre_deps() {
  local conf="$1" stem="$2" raw_deps src_deps vup_deps dep dep_conf dep_rc=0
  local prev_stack="${PNIX_PROFILE_STACK:-}"
  local saved_force="${PNIX_FORCE:-0}"
  local has_update=0 saved_update=""
  local saved_origin="${PNIX_INSTALL_ORIGIN:-manual}"
  local saved_lock="${PNIX_STATE_LOCK_HELD:-}"
  local saved_link="$DO_LINK"
  local -a deps=()
  local has_src_tools=0 has_vup_tools=0

  if ! raw_deps="$(pnix_conf_pre_dep_profiles "$conf")"; then
    return 1
  fi
  while IFS= read -r dep; do
    [ -n "$dep" ] || continue
    [ "$dep" = "xbps-src-tools" ] && has_src_tools=1
    [ "$dep" = "vup-tools" ] && has_vup_tools=1
    deps+=("$dep")
  done <<< "$raw_deps"

  src_deps="$(pnix_conf_field "$conf" SRC_DEPS || true)"
  src_deps="$(printf '%s\n' "$src_deps" | sed -e 's/#.*//' -e 's/[[:space:]]//g' | tr -d '\n')"
  if [ -n "$src_deps" ] && [ "$stem" != "xbps-src-tools" ] && [ "$has_src_tools" -eq 0 ]; then
    deps=("xbps-src-tools" "${deps[@]}")
  fi

  vup_deps="$(pnix_conf_field "$conf" VUP_DEPS || true)"
  vup_deps="$(printf '%s\n' "$vup_deps" | sed -e 's/#.*//' -e 's/[[:space:]]//g' | tr -d '\n')"
  if [ -n "$vup_deps" ] && [ "$stem" != "vup-tools" ] && [ "$has_vup_tools" -eq 0 ]; then
    deps=("vup-tools" "${deps[@]}")
  fi

  [ "${#deps[@]}" -gt 0 ] || return 0

  if [ -n "${PNIX_UPDATE+x}" ]; then
    has_update=1
    saved_update="$PNIX_UPDATE"
  fi
  PNIX_PROFILE_STACK="${prev_stack:+${prev_stack}:}${stem}"

  for dep in "${deps[@]}"; do
    case ":${PNIX_PROFILE_STACK}:" in
      *":${dep}:"*)
        log_err_t msg.pre_dep_cycle "${PNIX_PROFILE_STACK//:/ -> } -> ${dep}"
        PNIX_PROFILE_STACK="$prev_stack"
        return 1
        ;;
    esac
    [ -n "${PRE_DEP_DONE[$dep]:-}" ] && continue
    if ! dep_conf="$(pnix_resolve_conf "$dep" "$PROFILES_DIR" "$CACHED_DIR" "$UPSTREAM_CACHED_DIR")"; then
      log_err_t msg.pre_dep_not_found "$dep" "$stem"
      PNIX_PROFILE_STACK="$prev_stack"
      return 1
    fi
    log_info_t msg.pre_dep_installing "$dep" "$stem"
    export PNIX_FORCE=0
    export PNIX_UPDATE=0
    export PNIX_INSTALL_ORIGIN=pre_dep
    export PNIX_STATE_LOCK_HELD=1
    DO_LINK=false
    dep_rc=0
    install_one "$dep_conf" || dep_rc=$?
    export PNIX_FORCE="$saved_force"
    if [ "$has_update" -eq 1 ]; then
      export PNIX_UPDATE="$saved_update"
    else
      unset PNIX_UPDATE
    fi
    export PNIX_INSTALL_ORIGIN="$saved_origin"
    if [ -n "$saved_lock" ]; then
      export PNIX_STATE_LOCK_HELD="$saved_lock"
    else
      unset PNIX_STATE_LOCK_HELD
    fi
    DO_LINK="$saved_link"
    if [ "$dep_rc" -ne 0 ]; then
      PNIX_PROFILE_STACK="$prev_stack"
      return "$dep_rc"
    fi
    PRE_DEP_DONE["$dep"]=1
  done

  PNIX_PROFILE_STACK="$prev_stack"
  return 0
}

# Install a single profile. Returns the backend's exit code.
install_one() {
  local conf="$1" stem hooks warning rc=0 pkg="" inst_pkg=""
  local old_snapshot="" old_digest="" new_digest="" conflict="" preserve_snapshot=false
  stem="$(pnix_conf_stem "$conf")"
  unset PNIX_OLD_PROFILE_DIR PNIX_NEW_PROFILE_DIR

  CREATED_SYMLINK=0
  IMPORTED_DIR=""
  IMPORTED_CONF=""
  IMPORTED_NEW=0
  REGISTERED_CONF="$conf"
  REGISTERED_ENTRY=""

  pnix_conf_validate --require-fields "$conf" || rc=$?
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

  install_pre_deps "$conf" "$stem" || return 1

  # Reset parent rollback state after pre-deps so they never clobber the parent.
  CREATED_SYMLINK=0
  IMPORTED_DIR=""
  IMPORTED_CONF=""
  IMPORTED_NEW=0
  REGISTERED_CONF="$conf"
  REGISTERED_ENTRY=""

  if [ -n "$CUR_TOKEN" ]; then
    pkg="$(pnix_pkg_name "$stem" "$CUR_TOKEN" 2> /dev/null || true)"
    if [ -n "$pkg" ] && pnix_pkg_is_other_user "$pkg"; then
      if [ "$OWNERSHIP_INV_LOADED" -eq 0 ]; then
        pnix_ownership_inventory "" "$CUR_TOKEN"
        OWNERSHIP_INV_LOADED=1
      fi
      for inst_pkg in "${PNIX_INV_CD_PKGS[@]}"; do
        if [ "$inst_pkg" = "$pkg" ]; then
          pnix_log_case_d_conflict "$stem" "$pkg" "$CUR_TOKEN"
          return 1
        fi
      done
    fi
  fi

  warning="$(pnix_conf_field "$conf" WARNING || true)"
  pnix_confirm_profile_warning "$stem" "$warning" || return 1

  if [ "${PNIX_SKIP_PROFILE_STATE:-0}" = "1" ]; then
    REGISTERED_CONF="$conf"
    REGISTERED_ENTRY=""
  elif ! register_profile "$conf"; then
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

  if ! pnix_profile_has_tags "$REGISTERED_CONF"; then
    log_err_t msg.profile_empty_tags "${stem}"
    rollback_profile
    return 1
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

  if [ -n "$pkg" ] && [ -n "$CUR_TOKEN" ] \
    && [ "${PNIX_PRESERVE_SNAPSHOT:-0}" = "1" ] \
    && [ -d "$(pnix_snapshot_installed_dir "$stem" 2> /dev/null || true)" ]; then
    # Token rotation keeps the existing snapshot and updates its meta later.
    preserve_snapshot=true
  fi

  if [ -n "$pkg" ] && [ -n "$CUR_TOKEN" ] && [ "$preserve_snapshot" != true ]; then
    if ! pnix_snapshot_prepare "$REGISTERED_CONF" "$stem" "$pkg" "$CUR_TOKEN"; then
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

  if [ "$preserve_snapshot" != true ] && [ -n "${PNIX_OLD_PROFILE_DIR:-}" ] && [ -n "$pkg" ]; then
    pnix_snapshot_prune_paths "$PNIX_OLD_PROFILE_DIR" \
      "$(pnix_snapshot_staging_dir "$stem")/${stem}.conf" "$stem"
  fi
  unset PNIX_OLD_PROFILE_DIR PNIX_NEW_PROFILE_DIR

  if [ -n "$pkg" ] && [ -n "$CUR_TOKEN" ] && [ "$preserve_snapshot" != true ]; then
    pnix_snapshot_finalize "$stem" || log_warn_t msg.snapshot_failed "$stem"
  fi

  local summary_rec=""
  if [ -n "$pkg" ]; then
    summary_rec="$(pnix_record_get "$pkg" || true)"
  fi
  pnix_print_install_summary "$REGISTERED_CONF" "$pkg" "${summary_rec#* }"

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

pnix_manual_audit_begin "${BACKEND_FLAGS[@]}"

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
    if ! CONF_FILE="$(pnix_resolve_conf "$target_arg" "$PROFILES_DIR" "$CACHED_DIR" "$UPSTREAM_CACHED_DIR")"; then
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
