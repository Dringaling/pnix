#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# install.sh - Install the pnix commands for the current user or the system.
#
# The Makefile only routes here. All installation logic (vendor extraction,
# symlinks, shell rc PATH block, language/editor configuration) lives in this
# script so there is a single place to change.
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
NO_CONFIGURE=0
FONTS_MODE=""
CONFIGURE_ARGS=()

usage() {
  cat << 'EOF'
Usage: install.sh [OPTIONS]

Install the pnix commands as symlinks. Without a scope option the script asks
on a terminal (1 = user, Enter keeps user; 2 = system) and defaults to system
when stdin is not a terminal. Choosing system without root re-runs the script
through sudo/doas.

Options:
  --user             Install for the current user in ~/.local/bin.
  --system           Install system-wide in ${DESTDIR}${PREFIX}/bin.
  --prefix DIR       System prefix (default /usr/local).
  --no-rc            Do not touch .bashrc, .zshrc or .profile.
  --no-configure     Skip the display language / editor questions.
  --install-fonts    Install bundled terminal fonts without asking.
  --no-fonts         Skip bundled font installation without asking.
  --lang CODE        Forward --lang to the configuration step.
  --editor CMD       Forward --editor to the configuration step.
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

# Home directory the user-scope install targets. When the script runs through
# sudo, $HOME is /root, so the real home comes from SUDO_USER instead.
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

# Give files created through sudo back to the invoking user.
_give_back() {
  [ "$(id -u)" -eq 0 ] || return 0
  [ -n "${SUDO_USER:-}" ] || return 0
  chown -h "${SUDO_USER}:" "$@" 2> /dev/null \
    || log_warn_t msg.could_not_give_back_to "$*" "$SUDO_USER"
}

_prompt_scope() {
  local choice display_home system_dir
  display_home="$(_target_home 2> /dev/null || printf '%s\n' "$HOME")"
  system_dir="${DESTDIR}${PREFIX}/bin"
  printf '\n==> Install scope / Phạm vi cài đặt\n'
  printf '  1) user    %s  (default, no sudo)\n' "${display_home}/.local/bin"
  printf '  2) system  %s  (needs root)\n' "$system_dir"
  printf 'Choice / Lựa chọn [Enter = user, 1 = user, 2 = system]: '
  read -r choice || choice=""
  case "$choice" in
    '' | 1) SCOPE="user" ;;
    2) SCOPE="system" ;;
    *)
      log_warn_t msg.install_invalid_scope_using_user "$choice"
      SCOPE="user"
      ;;
  esac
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
    --prefix)
      [ "$#" -ge 2 ] || {
        log_err_t msg.install_prefix_needs_value
        exit 2
      }
      PREFIX="$2"
      shift 2
      ;;
    --no-rc)
      NO_RC=1
      shift
      ;;
    --no-configure)
      NO_CONFIGURE=1
      shift
      ;;
    --install-fonts)
      FONTS_MODE="install"
      shift
      ;;
    --no-fonts)
      FONTS_MODE="skip"
      shift
      ;;
    --lang)
      [ "$#" -ge 2 ] || {
        log_err_t msg.lang_needs_a_value
        exit 2
      }
      CONFIGURE_ARGS+=(--lang "$2")
      shift 2
      ;;
    --editor)
      [ "$#" -ge 2 ] || {
        log_err_t msg.editor_needs_a_value
        exit 2
      }
      CONFIGURE_ARGS+=(--editor "$2")
      shift 2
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
      log_err_t msg.install_unknown_option "$1"
      usage >&2
      exit 2
      ;;
  esac
done

if [ "${PNIX_INSTALL_NO_RC:-0}" = "1" ]; then
  NO_RC=1
fi
if [ "${PNIX_INSTALL_NO_CONFIGURE:-0}" = "1" ]; then
  NO_CONFIGURE=1
fi

if [ "$SCOPE_GIVEN" -eq 0 ] && [ -n "${PNIX_INSTALL_SCOPE:-}" ]; then
  case "$PNIX_INSTALL_SCOPE" in
    user | system) SCOPE="$PNIX_INSTALL_SCOPE" ;;
    *) log_warn_t msg.install_invalid_scope_env "$PNIX_INSTALL_SCOPE" ;;
  esac
fi

if [ -z "$SCOPE" ]; then
  if _interactive; then
    _prompt_scope
  else
    log_info_t msg.install_no_tty_default_system
    SCOPE="system"
  fi
fi

TARGET_HOME=""
if [ "$SCOPE" = "user" ]; then
  if ! TARGET_HOME="$(_target_home)"; then
    log_err_t msg.install_user_needs_normal_user
    exit 1
  fi
  BINDIR="${TARGET_HOME}/.local/bin"
else
  BINDIR="${DESTDIR}${PREFIX}/bin"
fi

if [ "$SCOPE" = "system" ] && [ "$(_current_uid)" -ne 0 ]; then
  if [ "${PNIX_INSTALL_NO_ELEVATE:-0}" = "1" ]; then
    log_err_t msg.install_needs_root
    exit 1
  fi
  log_info_t msg.install_elevating
  elevated=(--system --prefix "$PREFIX")
  [ "$NO_RC" -eq 1 ] && elevated+=(--no-rc)
  [ "$NO_CONFIGURE" -eq 1 ] && elevated+=(--no-configure)
  [ "$FONTS_MODE" = "install" ] && elevated+=(--install-fonts)
  [ "$FONTS_MODE" = "skip" ] && elevated+=(--no-fonts)
  if [ "${#CONFIGURE_ARGS[@]}" -gt 0 ]; then
    elevated+=("${CONFIGURE_ARGS[@]}")
  fi
  export DESTDIR PREFIX
  # elevate is a shell function from utils/common.sh, so it must be called
  # (not exec'd); the child process keeps the same arguments and exit status.
  elevate bash "$SELF" "${elevated[@]}"
  exit $?
fi

log_info_t msg.install_bindir "$BINDIR"

chmod +x "${REPO_DIR}/bin"/*.sh "${REPO_DIR}/scripts"/*.sh
bash "${REPO_DIR}/scripts/extract-vendor-docs.sh"

mkdir -p "$BINDIR"
if [ "$SCOPE" = "user" ]; then
  _give_back "$BINDIR"
fi

_install_link() {
  local src="$1" target="$2"
  if [ ! -f "$src" ]; then
    log_warn_t msg.install_missing_script "$src"
    return 0
  fi
  ln -sf "$src" "$target"
  if [ "$SCOPE" = "user" ]; then
    _give_back "$target"
  fi
  log_info_t msg.install_symlink "$src" "$target"
}

_install_link "${REPO_DIR}/bin/pnix.sh" "${BINDIR}/pnix"
for s in "${SCRIPTS[@]}"; do
  _install_link "${REPO_DIR}/bin/pnix-${s}.sh" "${BINDIR}/pnix-${s}"
done

if [ "$SCOPE" = "user" ] && [ "$NO_RC" -eq 0 ]; then
  pnix_rc_add_path "$BINDIR" "$TARGET_HOME"
fi

if [ "$NO_CONFIGURE" -eq 0 ]; then
  if [ "${#CONFIGURE_ARGS[@]}" -gt 0 ]; then
    PNIX_ROOT="$REPO_DIR" bash "${REPO_DIR}/scripts/install-configure.sh" "${CONFIGURE_ARGS[@]}"
  else
    PNIX_ROOT="$REPO_DIR" bash "${REPO_DIR}/scripts/install-configure.sh"
  fi
else
  log_info_t msg.install_configure_skipped
fi

_install_bundled_fonts() {
  local font_dest ans
  local -a bundled_fonts=() font_args=()
  shopt -s nullglob
  bundled_fonts=("${REPO_DIR}/vendor/fonts"/*.ttf "${REPO_DIR}/vendor/fonts"/*.otf)
  shopt -u nullglob
  [ "${#bundled_fonts[@]}" -gt 0 ] || return 0

  if [ "$SCOPE" = "user" ]; then
    font_dest="${TARGET_HOME}/.local/share/fonts/pnix"
    font_args=(--user --target-home "$TARGET_HOME")
  else
    font_dest="${DESTDIR}${PREFIX}/share/fonts/pnix"
    font_args=(--system --prefix "$PREFIX")
  fi

  case "$FONTS_MODE" in
    skip)
      log_info_t msg.install_fonts_skipped
      return 0
      ;;
    install)
      DESTDIR="$DESTDIR" PNIX_ROOT="$REPO_DIR" bash "${REPO_DIR}/scripts/install-fonts.sh" "${font_args[@]}"
      return 0
      ;;
  esac

  if ! _interactive; then
    return 0
  fi

  printf '\n[?] %s [y/N] ' "$(pnix_msg msg.install_fonts_prompt "$font_dest")"
  read -r ans || ans=""
  case "$ans" in
    y | Y | yes | YES)
      DESTDIR="$DESTDIR" PNIX_ROOT="$REPO_DIR" bash "${REPO_DIR}/scripts/install-fonts.sh" "${font_args[@]}"
      ;;
    *)
      log_info_t msg.install_fonts_skipped
      ;;
  esac
}

_is_valid_profiles_dir() {
  local d="${1:-}"
  [ -d "$d" ] || return 1
  [ -d "${d}/cached_profiles" ] || [ -d "${d}/templates" ] || [ -d "${d}/profiles" ]
}

_ensure_profiles_dir() {
  local cand input expanded target
  if [ -n "${PNIX_PROFILES_ROOT:-}" ] && _is_valid_profiles_dir "$PNIX_PROFILES_ROOT"; then
    return 0
  fi
  for cand in "$REPO_DIR" "${REPO_DIR}/pnix-profiles" "${REPO_DIR}/../pnix-profiles"; do
    if _is_valid_profiles_dir "$cand"; then
      return 0
    fi
  done

  log_warn_t msg.install_profiles_missing "${REPO_DIR}/pnix-profiles" "${REPO_DIR}/../pnix-profiles"
  if ! _interactive; then
    return 0
  fi

  printf '\n[?] %s ' "$(pnix_msg msg.install_profiles_prompt)"
  read -r input || input=""
  if [ -z "$input" ]; then
    log_info_t msg.install_profiles_skipped
    return 0
  fi
  expanded="$input"
  # shellcheck disable=SC2088 # intentional literal tilde prefix match
  case "$expanded" in
    '~/'*) expanded="${TARGET_HOME:-${HOME}}/${expanded#~/}" ;;
    '~') expanded="${TARGET_HOME:-${HOME}}" ;;
  esac
  if ! _is_valid_profiles_dir "$expanded"; then
    log_warn_t msg.install_profiles_invalid "$expanded"
    return 0
  fi
  target="$(cd -P "$expanded" && pwd -P)"
  ln -sfn "$target" "${REPO_DIR}/pnix-profiles"
  if [ "$SCOPE" = "user" ]; then
    _give_back "${REPO_DIR}/pnix-profiles"
  fi
  log_info_t msg.install_profiles_linked "${REPO_DIR}/pnix-profiles" "$target"
}

_install_bundled_fonts
_ensure_profiles_dir

if [ "$SCOPE" = "user" ] && ! pnix_rc_dir_in_path "$BINDIR"; then
  log_info_t msg.install_path_hint "$BINDIR"
fi

log_info_t msg.install_done "$BINDIR"
