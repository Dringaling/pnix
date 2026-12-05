#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# uninstall.sh - Remove the pnix command symlinks for the current user or the
# system, and drop the PATH block install.sh added.
#
# The Makefile only routes here. Only symlinks that point into this checkout are
# removed, so a file someone placed at the same path is never deleted unless
# --force is given.
set -Eeuo pipefail

REPO_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SELF="${REPO_DIR}/$(basename "${BASH_SOURCE[0]}")"
PNIX_ROOT="$REPO_DIR"
export PNIX_ROOT
# shellcheck source=utils/common.sh
. "${REPO_DIR}/utils/common.sh"
pnix_trap_errors
pnix_header_show "$@"
# shellcheck source=scripts/rc-path.sh
. "${REPO_DIR}/scripts/rc-path.sh"

SCRIPTS=(init install remove gc list why edit search select create-profile update-profile add-profile update profile-sync contribute recommend flow cart recover)

SCOPE=""
SCOPE_GIVEN=0
PREFIX="${PREFIX:-/usr/local}"
DESTDIR="${DESTDIR:-}"
NO_RC=0
FORCE=0

usage() {
  cat << 'EOF'
Usage: uninstall.sh [OPTIONS]

Remove the pnix command symlinks. Without a scope option the script asks on a
terminal (1 = user, 2 = system, 3 = both) and defaults to the scope it finds.

Options:
  --user             Remove ~/.local/bin links and the PATH block.
  --system           Remove ${DESTDIR}${PREFIX}/bin links.
  --all              Remove both scopes.
  --prefix DIR       System prefix (default /usr/local).
  --no-rc            Keep the PATH block in .bashrc, .zshrc and .profile.
  --force            Remove files that are not pnix symlinks too.
  -n, --no-prompt    Never ask; use the non-interactive defaults.
  -h, --help         Show this help.
EOF
}

_current_uid() {
  printf '%s\n' "${PNIX_FAKE_UID:-$(id -u)}"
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

_target_home() {
  if [ "$(_current_uid)" -ne 0 ]; then
    printf '%s\n' "${HOME:?HOME is not set}"
    return 0
  fi
  if [ -n "${SUDO_USER:-}" ]; then
    getent passwd "$SUDO_USER" | awk -F: '{ print $6; exit }'
    return 0
  fi
  return 1
}

_link_exists() {
  [ -L "${1}/pnix-list" ] || [ -e "${1}/pnix-list" ] \
    || [ -L "${1}/pnix" ] || [ -e "${1}/pnix" ]
}

_detect_scope() {
  local home
  home="$(_target_home 2> /dev/null || true)"
  if [ -n "$home" ] && _link_exists "${home}/.local/bin"; then
    printf 'user\n'
    return 0
  fi
  if _link_exists "${DESTDIR}${PREFIX}/bin"; then
    printf 'system\n'
    return 0
  fi
  printf 'user\n'
}

_prompt_scope() {
  local choice default home system_dir user_state system_state
  home="$(_target_home 2> /dev/null || true)"
  [ -n "$home" ] || home="$HOME"
  system_dir="${DESTDIR}${PREFIX}/bin"
  default="$(_detect_scope)"
  user_state="absent"
  system_state="absent"
  _link_exists "${home}/.local/bin" && user_state="present"
  _link_exists "$system_dir" && system_state="present"
  printf '\n==> Uninstall scope / Phạm vi gỡ bỏ\n'
  printf '  1) user    %s  (%s)\n' "${home}/.local/bin" "$user_state"
  printf '  2) system  %s  (%s)\n' "$system_dir" "$system_state"
  printf '  3) both\n'
  printf 'Choice / Lựa chọn [Enter = %s, 1 = user, 2 = system, 3 = both]: ' "$default"
  read -r choice || choice=""
  [ -n "$choice" ] || choice="$default"
  case "$choice" in
    1 | user) SCOPE="user" ;;
    2 | system) SCOPE="system" ;;
    3 | all | both) SCOPE="all" ;;
    *)
      log_warn_t msg.uninstall_invalid_scope_using_user "$choice"
      SCOPE="user"
      ;;
  esac
}

_remove_links() {
  local bindir="${1%/}" s target resolved removed=0
  local -a targets=()
  if [ ! -d "$bindir" ]; then
    log_info_t msg.uninstall_nothing_at "$bindir"
    return 0
  fi
  log_info_t msg.uninstall_bindir "$bindir"
  targets=("${bindir}/pnix")
  for s in "${SCRIPTS[@]}"; do
    targets+=("${bindir}/pnix-${s}")
  done
  for target in "${targets[@]}"; do
    if [ -L "$target" ]; then
      resolved="$(readlink -f "$target" 2> /dev/null || true)"
      case "$resolved" in
        "$REPO_DIR"/bin/pnix-*.sh | "$REPO_DIR"/bin/pnix.sh)
          rm -f "$target"
          log_info_t msg.uninstall_removed "$target"
          removed=1
          ;;
        *)
          if [ "$FORCE" -eq 1 ]; then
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

_remove_user_scope() {
  local home bindir
  if ! home="$(_target_home)"; then
    log_warn_t msg.install_user_needs_normal_user
    return 0
  fi
  bindir="${home}/.local/bin"
  _remove_links "$bindir"
  if [ "$NO_RC" -eq 0 ]; then
    pnix_rc_remove_path "$home"
  fi
  if [ -d "${home}/.local/share/fonts/pnix" ] && [ -f "${REPO_DIR}/scripts/install-fonts.sh" ]; then
    PNIX_ROOT="$REPO_DIR" bash "${REPO_DIR}/scripts/install-fonts.sh" --user --target-home "$home" --uninstall
  fi
  log_info_t msg.uninstall_done "$bindir"
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --user)
      SCOPE="user"
      SCOPE_GIVEN=1
      shift
      ;;
    --system)
      SCOPE="system"
      SCOPE_GIVEN=1
      shift
      ;;
    --all)
      SCOPE="all"
      SCOPE_GIVEN=1
      shift
      ;;
    --prefix)
      [ "$#" -ge 2 ] || {
        log_err_t msg.uninstall_prefix_needs_value
        exit 2
      }
      PREFIX="$2"
      shift 2
      ;;
    --no-rc)
      NO_RC=1
      shift
      ;;
    --force)
      FORCE=1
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

if [ "${PNIX_INSTALL_NO_RC:-0}" = "1" ]; then
  NO_RC=1
fi

if [ "$SCOPE_GIVEN" -eq 0 ] && [ -n "${PNIX_INSTALL_SCOPE:-}" ]; then
  case "$PNIX_INSTALL_SCOPE" in
    user | system | all) SCOPE="$PNIX_INSTALL_SCOPE" ;;
    *) log_warn_t msg.uninstall_invalid_scope_using_user "$PNIX_INSTALL_SCOPE" ;;
  esac
fi

if [ -z "$SCOPE" ]; then
  if _interactive; then
    _prompt_scope
  elif [ "$(_current_uid)" -eq 0 ]; then
    SCOPE="all"
  else
    SCOPE="user"
  fi
fi

if [ "$SCOPE" = "all" ] && [ "$(_current_uid)" -ne 0 ]; then
  _remove_user_scope
  SCOPE="system"
fi

if [ "$SCOPE" = "system" ] && [ "$(_current_uid)" -ne 0 ]; then
  if [ "${PNIX_INSTALL_NO_ELEVATE:-0}" = "1" ]; then
    log_err_t msg.uninstall_needs_root
    exit 1
  fi
  log_info_t msg.install_elevating
  elevated=(--system --prefix "$PREFIX")
  [ "$NO_RC" -eq 1 ] && elevated+=(--no-rc)
  [ "$FORCE" -eq 1 ] && elevated+=(--force)
  export DESTDIR PREFIX
  # elevate is a shell function from utils/common.sh, so it must be called
  # (not exec'd); the child process keeps the same arguments and exit status.
  elevate bash "$SELF" "${elevated[@]}"
  exit $?
fi

case "$SCOPE" in
  user) _remove_user_scope ;;
  system)
    BINDIR="${DESTDIR}${PREFIX}/bin"
    _remove_links "$BINDIR"
    if [ -d "${DESTDIR}${PREFIX}/share/fonts/pnix" ] && [ -f "${REPO_DIR}/scripts/install-fonts.sh" ]; then
      DESTDIR="$DESTDIR" PNIX_ROOT="$REPO_DIR" bash "${REPO_DIR}/scripts/install-fonts.sh" --system --prefix "$PREFIX" --uninstall
    fi
    log_info_t msg.uninstall_done "$BINDIR"
    ;;
  all)
    _remove_user_scope
    BINDIR="${DESTDIR}${PREFIX}/bin"
    _remove_links "$BINDIR"
    if [ -d "${DESTDIR}${PREFIX}/share/fonts/pnix" ] && [ -f "${REPO_DIR}/scripts/install-fonts.sh" ]; then
      DESTDIR="$DESTDIR" PNIX_ROOT="$REPO_DIR" bash "${REPO_DIR}/scripts/install-fonts.sh" --system --prefix "$PREFIX" --uninstall
    fi
    log_info_t msg.uninstall_done "$BINDIR"
    ;;
esac
