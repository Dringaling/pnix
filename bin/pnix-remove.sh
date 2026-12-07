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
  show_help "$(basename "$0")" "" "${PNIX_BACKEND}ix-remove"
  exit 0
fi

PROFILES_DIR="$(pnix_local_profiles_dir)"
CACHED_DIR="$(pnix_local_cached_dir)"
UNUSED_DIR="$(pnix_local_unused_dir)"
UPSTREAM_CACHED_DIR="$(pnix_upstream_cached_dir)"
DRIVER="${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-remove.sh"

# ------------------------------------------------------------------------------
# 5. ARGUMENT PARSING
# ------------------------------------------------------------------------------
DO_UNUSED=false
DO_GC=false
ASSUME_YES=false
ASSUME_NO=false
NO_CLEANUP=false
FORCE_SNAPSHOT=false
OPT_TOKEN=""
PICKED_PROFILE=false
PICKED_ROWS=()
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
    -f | --force)
      FORCE_SNAPSHOT=true
      shift
      ;;
    --token)
      [ "$#" -ge 2 ] || {
        log_err_t msg.recover_token_needs_value
        exit 1
      }
      pnix_token_is_valid "$2" || {
        log_err_t msg.recover_bad_token "$2"
        exit 1
      }
      OPT_TOKEN="$2"
      shift 2
      ;;
    --token=*)
      OPT_TOKEN="${1#--token=}"
      pnix_token_is_valid "$OPT_TOKEN" || {
        log_err_t msg.recover_bad_token "$OPT_TOKEN"
        exit 1
      }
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

pnix_workspace_ensure --no-token || exit 1
pnix_state_lock || exit 1

pnix_cli_resolve_yes_no ASSUME_YES ASSUME_NO

if [ ${#POSITIONAL[@]} -eq 0 ]; then
  if pnix_ui_enabled; then
    if PICKED="$(pnix_pick_profiles --source installed --output remove-rows --multi \
      --prompt "$(pnix_msg msg.ui_pick_installed)" \
      --header "$(pnix_msg msg.ui_profile_search)")"; then
      PICK_RC=0
    else
      PICK_RC=$?
    fi
    case "$PICK_RC" in
      0)
        mapfile -t PICKED_ROWS <<< "$PICKED"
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
# 7. REMOVE ONE PROFILE
# ------------------------------------------------------------------------------
TMP_REMOVE_DIRS=()
# shellcheck disable=SC2329 # invoked indirectly via EXIT trap
cleanup_tmp_remove_dirs() {
  local d
  for d in "${TMP_REMOVE_DIRS[@]}"; do
    [ -n "$d" ] && rm -rf "$d"
  done
}
trap cleanup_tmp_remove_dirs EXIT

# Return 0 when the metapackage for <name> is installed.
package_installed() {
  local name="$1" pkg
  pkg="$(pnix_pkg_name "$name" 2> /dev/null || true)"
  [ -n "$pkg" ] || return 1
  "$PNIX_ROOT/bin/pnix-list.sh" --installed --pkg-names 2> /dev/null \
    | grep -Fxq -- "$pkg"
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

REMOVED_ANY=0

_INV_AF_PKGS=()
_INV_AF_TOKS=()
_INV_BE_PKGS=()
_INV_BE_TOKS=()
_INV_CD_PKGS=()
_INV_CD_TOKS=()

# Populate _INV_{AF,BE,CD}_{PKGS,TOKS} for installed packages matching <name>.
_collect_pkg_inventory_for_name() {
  local target_name="$1" cur_tok="$2" cur_uid="$3"
  local ipkg="" iprof="" itok="" iuid="" ist="" p_prof=""
  _INV_AF_PKGS=()
  _INV_AF_TOKS=()
  _INV_BE_PKGS=()
  _INV_BE_TOKS=()
  _INV_CD_PKGS=()
  _INV_CD_TOKS=()

  while IFS=$'\t' read -r ipkg iprof itok iuid _ ist; do
    [ -n "$ipkg" ] && [ -n "$ist" ] || continue
    p_prof="$iprof"
    if [ -z "$p_prof" ] || [ "$p_prof" = "-" ]; then
      p_prof="$(pnix_pkg_profile_from_name "$ipkg" 2> /dev/null || true)"
    fi
    [ "$p_prof" = "$target_name" ] || continue
    if pnix_uid_is_other_user "$iuid" "$cur_uid"; then
      _INV_CD_PKGS+=("$ipkg")
      _INV_CD_TOKS+=("${itok:--}")
    elif [ -n "$cur_tok" ] && [ "$itok" = "$cur_tok" ]; then
      _INV_AF_PKGS+=("$ipkg")
      _INV_AF_TOKS+=("$itok")
    else
      _INV_BE_PKGS+=("$ipkg")
      _INV_BE_TOKS+=("${itok:--}")
    fi
  done < <(pnix_list_installed_tsv || true)
}

# Print the comma-separated list of tokens from an array.
_join_csv() {
  local out="" item
  for item in "$@"; do
    out="${out:+$out, }$item"
  done
  printf '%s\n' "$out"
}

# Build a temporary minimal hookless conf for package-only (--no-cleanup) removal.
_make_pkg_only_conf() {
  local name="$1" dir conf
  dir="$(mktemp -d "${TMPDIR:-/tmp}/pnix-remove-XXXXXX")"
  TMP_REMOVE_DIRS+=("$dir")
  mkdir -p "${dir}/${name}"
  conf="${dir}/${name}/${name}.conf"
  cat > "$conf" << EOF
NAME="$name"
VERSION="0"
DESC="package-only removal"
DEPS=""
HOOKS=false
EOF
  printf '%s\t%s\n' "$dir" "$conf"
}

# Check whether any owned package for <profile_stem> with another token remains installed.
_collect_other_owned_pkgs() {
  local target_tok="$1" i
  local -a remaining=()
  for i in "${!_INV_AF_PKGS[@]}"; do
    [ "${_INV_AF_TOKS[$i]}" != "$target_tok" ] && remaining+=("${_INV_AF_PKGS[$i]}")
  done
  for i in "${!_INV_BE_PKGS[@]}"; do
    [ "${_INV_BE_TOKS[$i]}" != "$target_tok" ] && remaining+=("${_INV_BE_PKGS[$i]}")
  done
  if [ ${#remaining[@]} -gt 0 ]; then
    _join_csv "${remaining[@]}"
    return 0
  fi
  return 1
}

remove_one() {
  local target_arg="$1"
  local requested_tok="${2:-$OPT_TOKEN}"
  local force_pkg_only="${3:-false}"
  local target_name conf_name="" explicit_conf=false snapshot_dir=""
  local snap_exists=false snap_valid=false snap_struct_ok=false snap_meta_tok=""
  local cur_tok="" cur_uid="" target_tok="" target_pkg=""
  local from_snapshot=false pkg_only=false skip_driver=false
  local tmp_remove_dir="" conf_file="" profile_stem="" profile_entry="" hooks_file="" profile_unit=""
  local i tok_installed=false matched_cd="" remaining_csv=""

  [ "$NO_CLEANUP" = true ] && pkg_only=true
  [ "$force_pkg_only" = true ] && pkg_only=true

  target_name="$(basename "${target_arg%.conf}")"
  if [ -f "$target_arg" ]; then
    explicit_conf=true
    conf_name="$(pnix_conf_field "$target_arg" NAME 2> /dev/null || true)"
    [ -n "$conf_name" ] && target_name="$conf_name"
  fi

  cur_tok="$(pnix_token 2> /dev/null || true)"
  cur_uid="$(pnix_current_uid 2> /dev/null || true)"
  _collect_pkg_inventory_for_name "$target_name" "$cur_tok" "$cur_uid"

  snapshot_dir="$(pnix_snapshot_installed_dir "$target_name" 2> /dev/null || true)"
  if [ -n "$snapshot_dir" ] && [ -d "$snapshot_dir" ]; then
    snap_exists=true
    snap_meta_tok="$(pnix_snapshot_meta "$snapshot_dir" TOKEN 2> /dev/null || true)"
    if pnix_snapshot_validate "$snapshot_dir" > /dev/null 2>&1; then
      snap_valid=true
    elif [ "$FORCE_SNAPSHOT" = true ] \
      && pnix_snapshot_validate_structure "$snapshot_dir" > /dev/null 2>&1; then
      snap_struct_ok=true
    fi
  fi

  _snap_usable_for() {
    local check_tok="${1:-}"
    [ "$snap_exists" = true ] || return 1
    if [ "$snap_valid" != true ] && [ "$snap_struct_ok" != true ]; then
      return 1
    fi
    if [ -n "$check_tok" ] && [ -n "$snap_meta_tok" ] && [ "$snap_meta_tok" != "$check_tok" ]; then
      return 1
    fi
    return 0
  }

  _snap_corrupted_for() {
    local check_tok="${1:-}"
    [ "$snap_exists" = true ] || return 1
    [ "$snap_valid" != true ] && [ "$snap_struct_ok" != true ] || return 1
    if [ -n "$check_tok" ] && [ -n "$snap_meta_tok" ] && [ "$snap_meta_tok" != "$check_tok" ]; then
      return 1
    fi
    return 0
  }

  if [ "${PNIX_GC_TYPE1_ORPHAN:-0}" = "1" ]; then
    if ! _snap_usable_for ""; then
      log_err_t msg.snapshot_invalid_recover "$target_name" "$target_name"
      return 1
    fi
    from_snapshot=true
    pkg_only=false
    target_tok="${snap_meta_tok:-$cur_tok}"
    conf_file="${snapshot_dir}/${target_name}.conf"
    profile_stem="$target_name"
    profile_entry="$(find_entry_by_name "$target_name" || true)"
    for i in "${!_INV_CD_PKGS[@]}"; do
      if [ "${_INV_CD_TOKS[$i]}" = "$target_tok" ]; then
        matched_cd="${_INV_CD_PKGS[$i]}"
        break
      fi
    done
    if [ -n "$matched_cd" ]; then
      log_warn_t msg.remove_gc_type1_other_user_skip_backend "$matched_cd" "$(pnix_pkg_owner_label "$matched_cd")"
      skip_driver=true
    fi
  elif [ -n "$requested_tok" ]; then
    for i in "${!_INV_CD_PKGS[@]}"; do
      if [ "${_INV_CD_TOKS[$i]}" = "$requested_tok" ]; then
        pnix_log_other_user_refusal "${_INV_CD_PKGS[$i]}"
        return 1
      fi
    done
    for i in "${!_INV_AF_TOKS[@]}"; do
      if [ "${_INV_AF_TOKS[$i]}" = "$requested_tok" ]; then
        tok_installed=true
        target_pkg="${_INV_AF_PKGS[$i]}"
        break
      fi
    done
    if [ "$tok_installed" != true ]; then
      for i in "${!_INV_BE_TOKS[@]}"; do
        if [ "${_INV_BE_TOKS[$i]}" = "$requested_tok" ]; then
          tok_installed=true
          target_pkg="${_INV_BE_PKGS[$i]}"
          break
        fi
      done
    fi

    target_tok="$requested_tok"
    if [ "$pkg_only" != true ] && _snap_usable_for "$target_tok"; then
      from_snapshot=true
      conf_file="${snapshot_dir}/${target_name}.conf"
      profile_stem="$target_name"
      profile_entry="$(find_entry_by_name "$target_name" || true)"
    elif [ "$pkg_only" != true ] && _snap_corrupted_for "$target_tok"; then
      log_err_t msg.snapshot_invalid_recover "$target_name" "$target_name"
      return 1
    elif [ "$tok_installed" = true ]; then
      pkg_only=true
      profile_stem="$target_name"
      profile_entry="$(find_entry_by_name "$target_name" || true)"
    elif [ "$explicit_conf" = true ]; then
      conf_file="$target_arg"
      profile_stem="$target_name"
      profile_entry="$(find_profile_entry "$conf_file" || true)"
    elif [ "$NO_CLEANUP" = true ]; then
      log_warn_t msg.metapackage_is_not_installed_skipping_removal "$target_name"
      return 0
    else
      log_err_t msg.remove_token_not_installed "$target_name" "$target_tok"
      return 1
    fi
  else
    # No explicit --token: prioritize A/F, then single B/E with snapshot, refuse C/D.
    if [ ${#_INV_AF_PKGS[@]} -gt 0 ]; then
      target_tok="${_INV_AF_TOKS[0]}"
      target_pkg="${_INV_AF_PKGS[0]}"
      if [ "$pkg_only" = true ]; then
        profile_stem="$target_name"
        profile_entry="$(find_entry_by_name "$target_name" || true)"
      elif _snap_usable_for "$target_tok"; then
        from_snapshot=true
        conf_file="${snapshot_dir}/${target_name}.conf"
        profile_stem="$target_name"
        profile_entry="$(find_entry_by_name "$target_name" || true)"
      elif _snap_corrupted_for "$target_tok"; then
        log_err_t msg.snapshot_invalid_recover "$target_name" "$target_name"
        return 1
      elif [ "$explicit_conf" = true ]; then
        conf_file="$target_arg"
        profile_stem="$target_name"
        profile_entry="$(find_profile_entry "$conf_file" || true)"
      else
        conf_file="$(resolve_conf "$target_arg")" || {
          log_err_t msg.profile_not_found "$target_arg"
          return 1
        }
        profile_stem="$(pnix_conf_stem "$conf_file")"
        profile_entry="$(find_profile_entry "$conf_file" || true)"
        if [ "$PICKED_PROFILE" = true ] \
          || pnix_ui_confirm --default no \
            --prompt "$(pnix_msg msg.ui_recover_before_remove "$profile_stem")"; then
          if ! PNIX_STATE_LOCK_HELD=1 \
            "$PNIX_ROOT/bin/pnix-recover.sh" "$profile_stem" --yes; then
            log_err_t msg.snapshot_missing_package_installed "$profile_stem" "$profile_stem"
            return 1
          fi
          snapshot_dir="$(pnix_snapshot_installed_dir "$profile_stem" 2> /dev/null || true)"
          if [ -d "$snapshot_dir" ] && pnix_snapshot_validate "$snapshot_dir"; then
            from_snapshot=true
            conf_file="${snapshot_dir}/${profile_stem}.conf"
            snap_meta_tok="$(pnix_snapshot_meta "$snapshot_dir" TOKEN 2> /dev/null || true)"
            [ -n "$snap_meta_tok" ] && target_tok="$snap_meta_tok"
          else
            log_err_t msg.snapshot_missing_package_installed "$profile_stem" "$profile_stem"
            return 1
          fi
        else
          log_err_t msg.snapshot_missing_package_installed "$profile_stem" "$profile_stem"
          return 1
        fi
      fi
    elif [ ${#_INV_BE_PKGS[@]} -gt 1 ]; then
      log_err_t msg.remove_multi_be_token_ambiguous "$target_name" "$(_join_csv "${_INV_BE_TOKS[@]}")"
      return 1
    elif [ ${#_INV_BE_PKGS[@]} -eq 1 ]; then
      target_tok="${_INV_BE_TOKS[0]}"
      target_pkg="${_INV_BE_PKGS[0]}"
      if [ "$pkg_only" = true ]; then
        profile_stem="$target_name"
        profile_entry="$(find_entry_by_name "$target_name" || true)"
      elif _snap_usable_for "$target_tok"; then
        from_snapshot=true
        conf_file="${snapshot_dir}/${target_name}.conf"
        profile_stem="$target_name"
        profile_entry="$(find_entry_by_name "$target_name" || true)"
      elif _snap_corrupted_for "$target_tok"; then
        log_err_t msg.snapshot_invalid_recover "$target_name" "$target_name"
        return 1
      else
        log_err_t msg.remove_be_no_snapshot_blocked \
          "$target_pkg" "$target_tok" "$target_tok" "$target_name" "$target_tok" "$target_name"
        return 1
      fi
    elif [ ${#_INV_CD_PKGS[@]} -gt 0 ]; then
      matched_cd="${_INV_CD_PKGS[0]}"
      for i in "${!_INV_CD_TOKS[@]}"; do
        if [ -n "$cur_tok" ] && [ "${_INV_CD_TOKS[$i]}" = "$cur_tok" ]; then
          matched_cd="${_INV_CD_PKGS[$i]}"
          break
        fi
      done
      pnix_log_other_user_refusal "$matched_cd"
      return 1
    else
      target_tok="$cur_tok"
      if [ "$pkg_only" != true ] && _snap_usable_for ""; then
        from_snapshot=true
        conf_file="${snapshot_dir}/${target_name}.conf"
        profile_stem="$target_name"
        profile_entry="$(find_entry_by_name "$target_name" || true)"
        [ -n "$snap_meta_tok" ] && target_tok="$snap_meta_tok"
      elif [ "$pkg_only" != true ] && _snap_corrupted_for ""; then
        log_err_t msg.snapshot_invalid_recover "$target_name" "$target_name"
        return 1
      elif [ "$pkg_only" = true ]; then
        package_installed "$target_name" || {
          log_warn_t msg.metapackage_is_not_installed_skipping_removal "$target_name"
          return 0
        }
        profile_stem="$target_name"
        profile_entry="$(find_entry_by_name "$target_name" || true)"
      else
        conf_file="$(resolve_conf "$target_arg")" || {
          log_err_t msg.profile_not_found "$target_arg"
          return 1
        }
        profile_stem="$(pnix_conf_stem "$conf_file")"
        profile_entry="$(find_profile_entry "$conf_file" || true)"
        if [ "$explicit_conf" != true ] && package_installed "$profile_stem"; then
          if [ "$PICKED_PROFILE" = true ] \
            || pnix_ui_confirm --default no \
              --prompt "$(pnix_msg msg.ui_recover_before_remove "$profile_stem")"; then
            if ! PNIX_STATE_LOCK_HELD=1 \
              "$PNIX_ROOT/bin/pnix-recover.sh" "$profile_stem" --yes; then
              log_err_t msg.snapshot_missing_package_installed "$profile_stem" "$profile_stem"
              return 1
            fi
            snapshot_dir="$(pnix_snapshot_installed_dir "$profile_stem" 2> /dev/null || true)"
            if [ -d "$snapshot_dir" ] && pnix_snapshot_validate "$snapshot_dir"; then
              from_snapshot=true
              conf_file="${snapshot_dir}/${profile_stem}.conf"
              snap_meta_tok="$(pnix_snapshot_meta "$snapshot_dir" TOKEN 2> /dev/null || true)"
              [ -n "$snap_meta_tok" ] && target_tok="$snap_meta_tok"
            else
              log_err_t msg.snapshot_missing_package_installed "$profile_stem" "$profile_stem"
              return 1
            fi
          else
            log_err_t msg.snapshot_missing_package_installed "$profile_stem" "$profile_stem"
            return 1
          fi
        fi
      fi
    fi
  fi

  if [ "$pkg_only" = true ] && [ "$from_snapshot" != true ]; then
    IFS=$'\t' read -r tmp_remove_dir conf_file <<< "$(_make_pkg_only_conf "$target_name")"
    log_warn_t msg.remove_package_only "$profile_stem"
  fi

  # Hooks disabled by --no-hooks or HOOKS=false: skip validation; the driver
  # warns when the profile defines hooks and does not run them.
  if pnix_hooks_enabled "$(pnix_conf_field "$conf_file" HOOKS || true)"; then
    hooks_file="$(pnix_conf_hooks "$conf_file")"
    if [ -f "$hooks_file" ] && ! pnix_bash_syntax_ok "$hooks_file"; then
      log_err_t msg.hooks_file_has_a_syntax_error "$hooks_file"
      [ -n "$tmp_remove_dir" ] && rm -rf "$tmp_remove_dir"
      return 1
    fi
  fi

  export PNIX_OWNED_CLEANUP=1
  log_info_t msg.removing_profile "${profile_stem}"
  if [ "$skip_driver" != true ]; then
    local driver_rc=0
    if [ -n "$target_tok" ] && pnix_token_is_valid "$target_tok"; then
      PNIX_TOKEN="$target_tok" "$DRIVER" "$conf_file" "${BACKEND_FLAGS[@]}" || driver_rc=$?
    else
      "$DRIVER" "$conf_file" "${BACKEND_FLAGS[@]}" || driver_rc=$?
    fi
    if [ "$driver_rc" -ne 0 ]; then
      log_err_t msg.backend_failed_for_profile_state_left "${profile_stem}"
      [ -n "$tmp_remove_dir" ] && rm -rf "$tmp_remove_dir"
      return 1
    fi
  else
    # Run snapshot remove hooks locally without touching the colliding other-user system package.
    (
      unset -f pre_remove post_remove final_cleanup 2> /dev/null || true
      # shellcheck disable=SC2034 # consumed by utils/hook.sh after sourcing conf_file
      HOOKS="" HOOKS_DISABLE="" NAME=""
      # shellcheck source=/dev/null
      . "$conf_file"
      pnix_load_conf_hooks "$conf_file" || true
      export PKG_TOKEN="$target_tok"
      export PKG_NAME="pnix-${target_tok}-${NAME:-$profile_stem}"
      export PNIX_HOOK_RESULT=ok
      pnix_hook_run pre_remove remove remove || true
      pnix_hook_run post_remove remove remove || true
      pnix_hook_run final_cleanup cleanup ok || true
    )
  fi

  REMOVED_ANY=1

  if [ "$NO_CLEANUP" != true ] && [ "$pkg_only" != true ]; then
    pnix_prompt_remove_config "$conf_file" "$profile_stem"
    pnix_remove_owned_paths "$conf_file" "$profile_stem"
  fi

  if [ "$from_snapshot" = true ]; then
    if [ "${PNIX_NO_HOOKS:-0}" = "1" ]; then
      if pnix_ui_confirm --default no \
        --prompt "$(pnix_msg msg.ui_delete_snapshot "$profile_stem")"; then
        pnix_snapshot_rm "$snapshot_dir" && log_info_t msg.snapshot_deleted "$snapshot_dir"
      else
        log_info_t msg.snapshot_kept "$snapshot_dir"
      fi
    else
      pnix_snapshot_rm "$snapshot_dir" && log_info_t msg.snapshot_deleted "$snapshot_dir"
    fi
  fi

  # ----------------------------------------------------------------------------
  # UPDATE PROFILE STATE (only after backend success)
  # Preserve local symlink, cached definition, and archive when another owned
  # token for the same profile remains installed (e.g., removing B while A exists).
  # ----------------------------------------------------------------------------
  remaining_csv=""
  if [ -n "$target_tok" ] && [ "${PNIX_GC_TYPE1_ORPHAN:-0}" != "1" ]; then
    remaining_csv="$(_collect_other_owned_pkgs "$target_tok" || true)"
  fi
  if [ -n "$remaining_csv" ]; then
    log_info_t msg.remove_kept_other_token_state "$profile_stem" "$remaining_csv"
    [ -n "$tmp_remove_dir" ] && rm -rf "$tmp_remove_dir"
    log_info_t msg.profile_removed "${profile_stem}"
    return 0
  fi

  if [ -n "$profile_entry" ]; then
    if [ -L "$profile_entry" ]; then
      rm -f "$profile_entry"
      log_info_t msg.removed_symlink "$profile_entry"
    elif [ -e "$profile_entry" ]; then
      # profiles/ must only hold symlinks: park the real entry in cached_profiles/.
      # It is archived into unused/ only when -u is given (handled below).
      if move_to_cached "$profile_entry"; then
        log_info_t msg.moved_into_cached_profiles "$MOVED_TO_CACHED"
        conf_file="$MOVED_TO_CACHED"
      fi
    fi
  else
    log_warn_t msg.no_entry_found_in_for_this "${PROFILES_DIR}"
  fi

  # The profile unit is the local directory (or single-file .conf) that backs the
  # conf. An explicit external file is archived too, but upstream definitions are
  # read-only and must never be archived.
  profile_unit=""
  if [ -d "${CACHED_DIR}/${profile_stem}" ]; then
    profile_unit="${CACHED_DIR}/${profile_stem}"
  elif [ -f "${CACHED_DIR}/${profile_stem}.conf" ]; then
    profile_unit="${CACHED_DIR}/${profile_stem}.conf"
  elif [ -f "$conf_file" ] && [ ! -L "$conf_file" ]; then
    case "$conf_file" in
      "${UPSTREAM_CACHED_DIR}"/*) ;;
      *) profile_unit="$conf_file" ;;
    esac
  fi

  if [ "$DO_UNUSED" = true ]; then
    if [ -n "$profile_unit" ]; then
      archive_to_unused "$profile_unit"
    elif pnix_profile_is_upstream "$conf_file"; then
      log_info_t msg.upstream_profile_not_archived "$profile_stem"
    fi
  fi

  # Drop a dangling single-file symlink left in cached_profiles/.
  if [ -L "${CACHED_DIR}/${profile_stem}.conf" ]; then
    rm -f "${CACHED_DIR}/${profile_stem}.conf"
    log_info_t msg.removed_cached_symlink_conf "${CACHED_DIR}" "${profile_stem}"
  fi

  [ -n "$tmp_remove_dir" ] && rm -rf "$tmp_remove_dir"
  log_info_t msg.profile_removed "${profile_stem}"
  return 0
}

# Prompt once for all selected targets missing a valid snapshot (defaults to a = skip).
_prompt_missing_snapshot_choice() {
  local opt_a opt_b opt_c selected="" answer=""
  if [ "$ASSUME_NO" = true ] || [ "${PNIX_NO_PROMPT:-0}" = "1" ] || ! pnix_is_interactive; then
    printf 'a\n'
    return 0
  fi
  opt_a="$(pnix_msg msg.ui_remove_missing_snap_opt_a)"
  opt_b="$(pnix_msg msg.ui_remove_missing_snap_opt_b)"
  opt_c="$(pnix_msg msg.ui_remove_missing_snap_opt_c)"
  if pnix_ui_tool gum > /dev/null 2>&1; then
    selected="$(pnix_ui_menu --tool gum --header "$(pnix_msg msg.ui_remove_missing_snap_header)" -- "$opt_a" "$opt_b" "$opt_c" || true)"
    case "$selected" in
      "$opt_b") printf 'b\n' ;;
      "$opt_c") printf 'c\n' ;;
      *) printf 'a\n' ;;
    esac
    return 0
  fi
  printf '\n==> %s\n' "$(pnix_msg msg.ui_remove_missing_snap_header)" >&2
  printf '  a) %s\n' "$opt_a" >&2
  printf '  b) %s\n' "$opt_b" >&2
  printf '  c) %s\n' "$opt_c" >&2
  printf '[Enter = a, a/b/c]: ' >&2
  if ! IFS= read -r answer; then
    if [ -r /dev/tty ]; then
      IFS= read -r answer < /dev/tty || answer=""
    else
      answer=""
    fi
  fi
  case "${answer,,}" in
    b | 2) printf 'b\n' ;;
    c | 3) printf 'c\n' ;;
    *) printf 'a\n' ;;
  esac
}

# Process interactive picker selections in two groups:
# Group 1 (valid matching snapshot) runs first; Group 2 (no snapshot) prompts once.
_dispatch_picked_rows() {
  local row p_name p_tok p_badge snap_dir snap_tok cur_tok cur_uid item choice snap_ok
  local -a group1=() group2=() recover_failed=()
  cur_tok="$(pnix_token 2> /dev/null || true)"
  cur_uid="$(pnix_current_uid 2> /dev/null || true)"

  for row in "${PICKED_ROWS[@]}"; do
    [ -n "$row" ] || continue
    p_name=""
    p_tok=""
    p_badge=""
    IFS=$'\t' read -r p_name p_tok p_badge <<< "$row"
    [ -n "$p_name" ] || continue
    if [ -n "$OPT_TOKEN" ]; then
      p_tok="$OPT_TOKEN"
    fi

    # Backward-compatible resolution when stub fzf returns bare profile names.
    if [ -z "$p_tok" ] || [ "$p_tok" = "-" ]; then
      _collect_pkg_inventory_for_name "$p_name" "$cur_tok" "$cur_uid"
      if [ ${#_INV_AF_PKGS[@]} -gt 0 ]; then
        p_tok="${_INV_AF_TOKS[0]}"
        p_badge="[installed]"
      elif [ ${#_INV_BE_PKGS[@]} -eq 1 ]; then
        p_tok="${_INV_BE_TOKS[0]}"
        p_badge="[old-token]"
      else
        group1+=("${p_name}"$'\t')
        continue
      fi
    fi

    if [ "$NO_CLEANUP" = true ] || [ -n "$OPT_TOKEN" ]; then
      group1+=("${p_name}"$'\t'"${p_tok}")
      continue
    fi

    snap_ok=0
    snap_dir="$(pnix_snapshot_installed_dir "$p_name" 2> /dev/null || true)"
    if [ -n "$snap_dir" ] && [ -d "$snap_dir" ]; then
      snap_tok="$(pnix_snapshot_meta "$snap_dir" TOKEN 2> /dev/null || true)"
      if [ -z "$snap_tok" ] || [ "$snap_tok" = "$p_tok" ]; then
        if pnix_snapshot_validate "$snap_dir" > /dev/null 2>&1 \
          || { [ "$FORCE_SNAPSHOT" = true ] && pnix_snapshot_validate_structure "$snap_dir" > /dev/null 2>&1; }; then
          snap_ok=1
        fi
      fi
    fi
    if [ "$snap_ok" -eq 1 ]; then
      group1+=("${p_name}"$'\t'"${p_tok}")
    else
      group2+=("${p_name}"$'\t'"${p_tok}"$'\t'"${p_badge:-[no-snapshot]}")
    fi
  done

  for item in "${group1[@]}"; do
    IFS=$'\t' read -r p_name p_tok <<< "$item"
    if ! remove_one "$p_name" "$p_tok"; then
      EXIT_CODE=1
    fi
  done

  [ ${#group2[@]} -gt 0 ] || return 0

  log_warn_t msg.remove_missing_snap_header "${#group2[@]}"
  for item in "${group2[@]}"; do
    IFS=$'\t' read -r p_name p_tok p_badge <<< "$item"
    pnix_msg msg.remove_missing_snap_item "$p_name" "${p_tok:-unknown}" "$p_badge" >&2
  done

  choice="$(_prompt_missing_snapshot_choice)"
  case "$choice" in
    b)
      for item in "${group2[@]}"; do
        IFS=$'\t' read -r p_name p_tok p_badge <<< "$item"
        if PNIX_STATE_LOCK_HELD=1 PNIX_TOKEN="$p_tok" \
          "$PNIX_ROOT/bin/pnix-recover.sh" --yes --token "$p_tok" "$p_name"; then
          snap_dir="$(pnix_snapshot_installed_dir "$p_name" 2> /dev/null || true)"
          snap_tok="$(pnix_snapshot_meta "$snap_dir" TOKEN 2> /dev/null || true)"
          if [ -d "$snap_dir" ] && pnix_snapshot_validate "$snap_dir" > /dev/null 2>&1 \
            && { [ -z "$snap_tok" ] || [ "$snap_tok" = "$p_tok" ]; }; then
            if ! remove_one "$p_name" "$p_tok"; then
              EXIT_CODE=1
            fi
          else
            recover_failed+=("$item")
          fi
        else
          recover_failed+=("$item")
        fi
      done
      if [ ${#recover_failed[@]} -gt 0 ]; then
        log_warn_t msg.remove_recover_failed_header "${#recover_failed[@]}"
        for item in "${recover_failed[@]}"; do
          IFS=$'\t' read -r p_name p_tok p_badge <<< "$item"
          pnix_msg msg.remove_missing_snap_item "$p_name" "${p_tok:-unknown}" "$p_badge" >&2
        done
        if pnix_ui_confirm --default no --prompt "$(pnix_msg msg.ui_remove_recover_failed_confirm)"; then
          for item in "${recover_failed[@]}"; do
            IFS=$'\t' read -r p_name p_tok p_badge <<< "$item"
            if ! remove_one "$p_name" "$p_tok" "true"; then
              EXIT_CODE=1
            fi
          done
        else
          for item in "${recover_failed[@]}"; do
            IFS=$'\t' read -r p_name _ <<< "$item"
            log_info_t msg.skipped_profile "$p_name"
          done
        fi
      fi
      ;;
    c)
      for item in "${group2[@]}"; do
        IFS=$'\t' read -r p_name p_tok _ <<< "$item"
        if ! remove_one "$p_name" "$p_tok" "true"; then
          EXIT_CODE=1
        fi
      done
      ;;
    *)
      for item in "${group2[@]}"; do
        IFS=$'\t' read -r p_name _ <<< "$item"
        log_info_t msg.skipped_profile "$p_name"
      done
      ;;
  esac
}

# ------------------------------------------------------------------------------
# 8. DISPATCH
# ------------------------------------------------------------------------------
if [ ! -x "$DRIVER" ]; then
  log_err_t msg.backend_driver_not_found_or_not "$DRIVER"
  exit 1
fi

EXIT_CODE=0
if [ ${#PICKED_ROWS[@]} -gt 0 ]; then
  _dispatch_picked_rows
else
  for TARGET_ARG in "${POSITIONAL[@]}"; do
    if ! remove_one "$TARGET_ARG" "$OPT_TOKEN"; then
      EXIT_CODE=1
    fi
  done
fi

# ------------------------------------------------------------------------------
# 9. GC FOLLOW-UP (once after all removals)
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

if [ "$REMOVED_ANY" -eq 1 ]; then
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
fi

exit "$EXIT_CODE"
