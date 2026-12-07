#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# uninstall.sh - Advisory per-user uninstaller for pnix.
#
# Never runs sudo and never invokes pnix-recover, pnix-remove, or pnix-gc.
# Performs a read-only check for installed packages and snapshots, prints
# tailored cleanup guidance when packages remain, and keeps fonts, config, and
# state safe by default.
set -Eeuo pipefail

REPO_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PNIX_ROOT="$REPO_DIR"
export PNIX_ROOT
PNIX_WORKSPACE_READONLY=1
export PNIX_WORKSPACE_READONLY
# shellcheck source=utils/detect.sh
. "${REPO_DIR}/utils/detect.sh"
# shellcheck source=utils/common.sh
. "${REPO_DIR}/utils/common.sh"
if [ -f "${REPO_DIR}/utils/list.sh" ]; then
  # shellcheck source=utils/list.sh
  . "${REPO_DIR}/utils/list.sh"
fi
pnix_trap_errors
pnix_header_show "$@"
# shellcheck source=scripts/rc-path.sh
. "${REPO_DIR}/scripts/rc-path.sh"

SCRIPTS=(init install remove gc list why edit search select create-profile update-profile add-profile update profile-sync contribute recommend flow cart recover)

NO_RC=0
FORCE=0
FONTS_MODE=""
PURGE_DATA=0
PURGE_GIVEN=0
ASSUME_YES=0

usage() {
  cat << 'EOF'
Usage: uninstall.sh [OPTIONS]

Remove the per-user pnix installation (~/.local/bin links, PATH block, and
~/.local/share/pnix). Fonts (~/.local/share/fonts/pnix), config
(~/.config/pnix), and state (~/.local/state/pnix) are kept by default.

When installed pnix packages remain for your token, uninstall.sh prints
recovery/removal instructions without running sudo or mutating packages.

Options:
  --user             Accepted for compatibility (user-space is the only scope).
  --remove-fonts     Remove ~/.local/share/fonts/pnix without asking.
  --keep-fonts       Keep ~/.local/share/fonts/pnix without asking (non-TTY default).
  --purge-data       Also remove ~/.config/pnix, ~/.local/state/pnix, ~/.cache/pnix
                     (requires -y in non-TTY mode when packages are still installed).
  --no-rc            Keep the PATH block in .bashrc, .zshrc and .profile.
  --force            Remove files at ~/.local/bin/pnix* that are not pnix symlinks.
  -y, --yes          Confirm explicit flags such as --purge-data in non-TTY mode.
  -n, --no-prompt    Never ask; use safe non-interactive defaults.
  -h, --help         Show this help.
EOF
}

_interactive() {
  if [ "${PNIX_NO_PROMPT:-0}" = "1" ]; then
    return 1
  fi
  if [ "${PNIX_ASSUME_TTY:-0}" = "1" ]; then
    return 0
  fi
  [ -t 0 ]
}

_confirm_default_no() {
  local prompt="$1" ans
  if pnix_ui_enabled; then
    pnix_ui_confirm --default no --prompt "$prompt"
    return $?
  fi
  printf '\n[?] %s [y/N] ' "$prompt"
  read -r ans || ans=""
  case "$ans" in
    y | Y | yes | YES) return 0 ;;
    *) return 1 ;;
  esac
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --user)
      shift
      ;;
    --system | --all | --prefix)
      log_err_t msg.install_system_removed
      exit 2
      ;;
    --remove-fonts)
      if [ "$FONTS_MODE" = "keep" ]; then
        log_err_t msg.uninstall_fonts_conflict
        exit 2
      fi
      FONTS_MODE="remove"
      shift
      ;;
    --keep-fonts)
      if [ "$FONTS_MODE" = "remove" ]; then
        log_err_t msg.uninstall_fonts_conflict
        exit 2
      fi
      FONTS_MODE="keep"
      shift
      ;;
    --purge-data)
      PURGE_DATA=1
      PURGE_GIVEN=1
      shift
      ;;
    --no-rc)
      NO_RC=1
      shift
      ;;
    --force)
      FORCE=1
      shift
      ;;
    -y | --yes | --assume-yes | --no-confirm)
      ASSUME_YES=1
      shift
      ;;
    -n | --no-prompt)
      PNIX_NO_PROMPT=1
      export PNIX_NO_PROMPT
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      log_err_t msg.uninstall_unknown_option "$1"
      usage >&2
      exit 2
      ;;
  esac
done

pnix_require_nonroot || exit 1

if [ "${PNIX_INSTALL_NO_RC:-0}" = "1" ]; then
  NO_RC=1
fi

TARGET_HOME="${HOME:-}"
if [ -z "$TARGET_HOME" ]; then
  log_err_t msg.install_user_needs_normal_user
  exit 1
fi

DATA_HOME="${XDG_DATA_HOME:-${TARGET_HOME}/.local/share}"
CONFIG_HOME="${XDG_CONFIG_HOME:-${TARGET_HOME}/.config}"
STATE_HOME="${XDG_STATE_HOME:-${TARGET_HOME}/.local/state}"
CACHE_HOME="${XDG_CACHE_HOME:-${TARGET_HOME}/.cache}"

INSTALL_ROOT="${PNIX_INSTALL_ROOT:-${DATA_HOME%/}/pnix}"
INSTALL_CORES="${INSTALL_ROOT}/cores"
INSTALL_PROFILES="${INSTALL_ROOT}/pnix-profiles"
BINDIR="${TARGET_HOME}/.local/bin"
FONT_DIR="${DATA_HOME%/}/fonts/pnix"

USER_CONFIG_DIR="${CONFIG_HOME%/}/pnix"
USER_CONFIG_FILE="$(pnix_config_file 2> /dev/null || printf '%s/config' "$USER_CONFIG_DIR")"
USER_LOCAL_DIR="$(pnix_local_profiles_root)"
USER_STATE_DIR="$(pnix_state_dir 2> /dev/null || printf '%s/pnix' "${STATE_HOME%/}")"
USER_CACHE_DIR="${CACHE_HOME%/}/pnix"

# ------------------------------------------------------------------------------
# 1. READ-ONLY CHECK OF INSTALLED PACKAGES & SNAPSHOTS (BACKEND-NEUTRAL)
# ------------------------------------------------------------------------------
STATE_STATUS="clean"
INSTALLED_PROFILES=()
MISSING_SNAPSHOTS=()
FOREIGN_BE_PACKAGES=()

_inspect_installed_state() {
  local tok prefix pkg name snap_dir distro_dir=""
  local _row_src _row_st _row_reg _row_name _row_tok _row_pkg _rest
  pnix_detect_env > /dev/null 2>&1 || return 0
  tok="$(pnix_token 2> /dev/null || true)"
  if [ -n "$tok" ] && [ -x "${REPO_DIR}/bin/pnix-list.sh" ]; then
    distro_dir="$(pnix_state_distro_dir 2> /dev/null || true)"
    prefix="pnix-${tok}-"
    while IFS= read -r pkg; do
      [ -n "$pkg" ] || continue
      case "$pkg" in
        "${prefix}"*)
          name="${pkg#"$prefix"}"
          [ -n "$name" ] || continue
          INSTALLED_PROFILES+=("$name")
          snap_dir="${distro_dir}/installed/${name}"
          if [ -z "$distro_dir" ] || [ ! -d "$snap_dir" ] \
            || ! pnix_snapshot_validate "$snap_dir" > /dev/null 2>&1; then
            MISSING_SNAPSHOTS+=("$name")
          fi
          ;;
      esac
    done < <("${REPO_DIR}/bin/pnix-list.sh" --installed --pkg-names 2> /dev/null || true)
  fi

  if declare -F pnix_list_unified_rows > /dev/null 2>&1; then
    while IFS=$'\t' read -r _row_src _row_st _row_reg _row_name _row_tok _ _ _ _ _row_pkg _rest; do
      case "$_row_st" in
        old-token | legacy-token)
          [ -n "${_row_pkg:-}" ] && [ "$_row_pkg" != "-" ] || continue
          FOREIGN_BE_PACKAGES+=("${_row_pkg} (${_row_st}, token ${_row_tok})")
          ;;
      esac
    done < <(pnix_list_unified_rows "${PNIX_DISTRO:-}" all 0 "" installed 2> /dev/null || true)
  fi

  if [ "${#INSTALLED_PROFILES[@]}" -gt 0 ]; then
    if [ "${#MISSING_SNAPSHOTS[@]}" -gt 0 ]; then
      STATE_STATUS="missing_snapshot"
    else
      STATE_STATUS="has_packages"
    fi
  elif [ "${#FOREIGN_BE_PACKAGES[@]}" -gt 0 ]; then
    STATE_STATUS="has_foreign_packages"
  fi
}

_inspect_installed_state

_print_package_guidance() {
  local pkg_csv miss_csv foreign_csv
  if [ "${#INSTALLED_PROFILES[@]}" -gt 0 ]; then
    pkg_csv="$(
      IFS=', '
      printf '%s' "${INSTALLED_PROFILES[*]}"
    )"
    log_warn_t msg.uninstall_found_packages "${#INSTALLED_PROFILES[@]}" "$pkg_csv"
    if [ "$STATE_STATUS" = "missing_snapshot" ]; then
      miss_csv="$(
        IFS=', '
        printf '%s' "${MISSING_SNAPSHOTS[*]}"
      )"
      log_warn_t msg.uninstall_missing_snapshots "${#MISSING_SNAPSHOTS[@]}" "$miss_csv"
      pnix_msg msg.uninstall_guide_1a_header
      pnix_msg msg.uninstall_guide_1a_step1
      pnix_msg msg.uninstall_guide_1a_step2
      pnix_msg msg.uninstall_guide_1a_step3
      pnix_msg msg.uninstall_guide_1a_note "$USER_STATE_DIR" "$USER_CONFIG_DIR"
    else
      pnix_msg msg.uninstall_guide_1b_header
      pnix_msg msg.uninstall_guide_1b_step1
      pnix_msg msg.uninstall_guide_1b_step2
    fi
  fi
  if [ "${#FOREIGN_BE_PACKAGES[@]}" -gt 0 ]; then
    foreign_csv="$(
      IFS=', '
      printf '%s' "${FOREIGN_BE_PACKAGES[*]}"
    )"
    log_warn_t msg.uninstall_found_foreign_packages "${#FOREIGN_BE_PACKAGES[@]}" "$foreign_csv"
    pnix_msg msg.uninstall_guide_be_header
    pnix_msg msg.uninstall_guide_be_step1
    pnix_msg msg.uninstall_guide_be_step2
  fi
}

_prompt_package_action() {
  local opt1 opt2 opt3 choice selected=""
  opt1="$(pnix_msg msg.uninstall_menu_opt1)"
  opt2="$(pnix_msg msg.uninstall_menu_opt2)"
  opt3="$(pnix_msg msg.uninstall_menu_opt3)"

  if pnix_ui_enabled; then
    selected="$(pnix_ui_menu --header "$(pnix_msg msg.uninstall_menu_header)" -- "$opt1" "$opt2" "$opt3" || true)"
    case "$selected" in
      "$opt2") choice="2" ;;
      "$opt3") choice="3" ;;
      *) choice="1" ;;
    esac
  else
    printf '\n==> %s\n' "$(pnix_msg msg.uninstall_menu_header)"
    printf '  1) %s\n' "$opt1"
    printf '  2) %s\n' "$opt2"
    printf '  3) %s\n' "$opt3"
    printf '[Enter = 1, 1/2/3]: '
    read -r choice || choice=""
    case "$choice" in
      2 | 3) ;;
      *) choice="1" ;;
    esac
  fi

  case "$choice" in
    1)
      log_info_t msg.uninstall_paused
      exit 0
      ;;
    2)
      PURGE_DATA=0
      ;;
    3)
      log_warn_t msg.uninstall_purge_warn "$USER_STATE_DIR" "$USER_CONFIG_DIR"
      if _confirm_default_no "$(pnix_msg msg.uninstall_purge_confirm_again)"; then
        PURGE_DATA=1
      else
        log_info_t msg.uninstall_purge_downgraded
        PURGE_DATA=0
      fi
      ;;
  esac
}

# ------------------------------------------------------------------------------
# 2. ADVISORY PROMPTS / NON-TTY SAFETY DECISIONS
# ------------------------------------------------------------------------------
if [ "$STATE_STATUS" != "clean" ]; then
  _print_package_guidance
  if _interactive && [ "$PURGE_GIVEN" -eq 0 ]; then
    _prompt_package_action
  elif [ "$PURGE_DATA" -eq 1 ] && [ "$ASSUME_YES" -ne 1 ]; then
    log_err_t msg.uninstall_purge_needs_yes
    exit 1
  elif [ "$PURGE_DATA" -eq 1 ]; then
    log_warn_t msg.uninstall_purge_warn "$USER_STATE_DIR" "$USER_CONFIG_DIR"
  fi
fi

REMOVE_FONTS=0
if [ -d "$FONT_DIR" ]; then
  case "$FONTS_MODE" in
    remove) REMOVE_FONTS=1 ;;
    keep) REMOVE_FONTS=0 ;;
    *)
      if _interactive; then
        if _confirm_default_no "$(pnix_msg msg.uninstall_fonts_prompt "$FONT_DIR")"; then
          REMOVE_FONTS=1
        fi
      fi
      ;;
  esac
fi

_list_custom_local_profiles() {
  local root="$USER_LOCAL_DIR" found=() entry
  [ -d "${root}/cached_profiles" ] || return 0
  while IFS= read -r entry; do
    [ -n "$entry" ] && found+=("$entry")
  done < <(find "${root}/cached_profiles" -mindepth 2 -maxdepth 2 -type d -printf '%f\n' 2> /dev/null | LC_ALL=C sort)
  if [ "${#found[@]}" -gt 0 ]; then
    local csv
    csv="$(
      IFS=', '
      printf '%s' "${found[*]}"
    )"
    log_warn_t msg.uninstall_custom_profiles_warn "${root}/cached_profiles" "$csv"
  fi
}

if [ "$STATE_STATUS" = "clean" ] && [ "$PURGE_GIVEN" -eq 0 ] && _interactive; then
  if [ -e "$USER_CONFIG_DIR" ] || [ -L "$USER_LOCAL_DIR" ] \
    || [ -e "$USER_STATE_DIR" ] || [ -e "$USER_CACHE_DIR" ]; then
    _list_custom_local_profiles
    if [ -L "$USER_LOCAL_DIR" ]; then
      log_info_t msg.uninstall_local_symlink_note "$USER_LOCAL_DIR"
    fi
    if _confirm_default_no "$(pnix_msg msg.uninstall_purge_data_prompt "$USER_CONFIG_DIR" "$USER_STATE_DIR" "$USER_CACHE_DIR")"; then
      PURGE_DATA=1
    fi
  fi
fi

# ------------------------------------------------------------------------------
# 3. EXECUTE UNINSTALL (SAFE SELF-DELETION ORDER & SYMLINK PROTECTION)
# ------------------------------------------------------------------------------
_remove_links() {
  local bindir="${1%/}" s target resolved removed=0 real_install_cores=""
  local -a targets=()
  if [ ! -d "$bindir" ]; then
    log_info_t msg.uninstall_nothing_at "$bindir"
    return 0
  fi
  real_install_cores="$(readlink -f "$INSTALL_CORES" 2> /dev/null || true)"
  log_info_t msg.uninstall_bindir "$bindir"
  targets=("${bindir}/pnix")
  for s in "${SCRIPTS[@]}"; do
    targets+=("${bindir}/pnix-${s}")
  done
  for target in "${targets[@]}"; do
    if [ -L "$target" ]; then
      resolved="$(readlink -f "$target" 2> /dev/null || true)"
      case "$resolved" in
        "$REPO_DIR"/bin/pnix-*.sh | "$REPO_DIR"/bin/pnix.sh | \
          "$INSTALL_CORES"/bin/pnix-*.sh | "$INSTALL_CORES"/bin/pnix.sh)
          rm -f "$target"
          log_info_t msg.uninstall_removed "$target"
          removed=1
          ;;
        *)
          if [ -n "$real_install_cores" ] \
            && { [ "$resolved" = "${real_install_cores}/bin/pnix.sh" ] \
              || [[ "$resolved" == "${real_install_cores}"/bin/pnix-*.sh ]]; }; then
            rm -f "$target"
            log_info_t msg.uninstall_removed "$target"
            removed=1
          elif [ "$FORCE" -eq 1 ]; then
            rm -f "$target"
            log_info_t msg.uninstall_removed "$target"
            removed=1
          else
            log_warn_t msg.uninstall_skipped_foreign "$target"
          fi
          ;;
      esac
    elif [ -e "$target" ]; then
      if [ "$FORCE" -eq 1 ]; then
        rm -f "$target"
        log_info_t msg.uninstall_removed "$target"
        removed=1
      else
        log_warn_t msg.uninstall_skipped_foreign "$target"
      fi
    fi
  done
  if [ "$removed" -eq 0 ]; then
    log_info_t msg.uninstall_nothing_at "$bindir"
  fi
  return 0
}

_remove_path_safe() {
  local path="$1"
  if [ -L "$path" ]; then
    rm -f "$path"
    log_info_t msg.uninstall_unlinked "$path"
  elif [ -d "$path" ]; then
    chmod -R u+w "$path" 2> /dev/null || true
    rm -rf "$path"
    log_info_t msg.uninstall_removed "$path"
  elif [ -f "$path" ]; then
    rm -f "$path"
    log_info_t msg.uninstall_removed "$path"
  fi
}

_remove_links "$BINDIR"

if [ "$NO_RC" -eq 0 ]; then
  pnix_rc_remove_path "$TARGET_HOME"
fi

if [ -d "$FONT_DIR" ]; then
  if [ "$REMOVE_FONTS" -eq 1 ] && [ -f "${REPO_DIR}/scripts/install-fonts.sh" ]; then
    PNIX_ROOT="$REPO_DIR" bash "${REPO_DIR}/scripts/install-fonts.sh" --user --target-home "$TARGET_HOME" --uninstall
  elif [ "$REMOVE_FONTS" -eq 0 ]; then
    log_info_t msg.uninstall_fonts_kept "$FONT_DIR"
  fi
fi

if [ "$PURGE_DATA" -eq 1 ]; then
  _remove_path_safe "$USER_LOCAL_DIR"
  _remove_path_safe "$USER_CONFIG_FILE"
  rmdir "$USER_CONFIG_DIR" 2> /dev/null || true
  _remove_path_safe "$USER_STATE_DIR"
  _remove_path_safe "$USER_CACHE_DIR"
  log_info_t msg.uninstall_purged_data
else
  log_info_t msg.uninstall_kept_data "$USER_CONFIG_DIR" "$USER_STATE_DIR"
  if ! _interactive; then
    log_info_t msg.uninstall_non_tty_hints
  fi
fi

# Remove the installed app last so self-invocation from ~/.local/share/pnix/cores/uninstall.sh succeeds.
_remove_path_safe "$INSTALL_PROFILES"
_remove_path_safe "$INSTALL_CORES"
rmdir "$INSTALL_ROOT" 2> /dev/null || true

log_info_t msg.uninstall_done "$BINDIR"
