#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# install.sh - Install pnix per-user under XDG directories.
#
# The Makefile only routes here. All installation logic (copy/link app layout,
# vendor extraction, command symlinks, shell rc PATH block, XDG local/config
# setup, bundled fonts) lives in this script.
set -Eeuo pipefail

REPO_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PNIX_ROOT="$REPO_DIR"
export PNIX_ROOT
# shellcheck source=utils/detect.sh
. "${REPO_DIR}/utils/detect.sh"
# shellcheck source=utils/common.sh
. "${REPO_DIR}/utils/common.sh"
pnix_trap_errors
pnix_header_show "$@"
# shellcheck source=scripts/rc-path.sh
. "${REPO_DIR}/scripts/rc-path.sh"

SCRIPTS=(init install remove gc list why edit search select create-profile update-profile add-profile update profile-sync contribute recommend flow cart recover)

INSTALL_MODE=""
MODE_COPY=0
MODE_LINK=0
LOCAL_DIR_ARG=""
NO_RC=0
NO_CONFIGURE=0
FONTS_MODE=""
CONFIGURE_ARGS=()

usage() {
  cat << 'EOF'
Usage: install.sh [OPTIONS]

Install pnix per-user under XDG directories:
  App (cores + upstream): ${XDG_DATA_HOME:-~/.local/share}/pnix/
  Commands:               ~/.local/bin/
  Config + local overlay: ${XDG_CONFIG_HOME:-~/.config}/pnix/{config,local}
  State + snapshots:      ${XDG_STATE_HOME:-~/.local/state}/pnix/
  Cache:                  ${XDG_CACHE_HOME:-~/.cache}/pnix/

Without --copy or --link on a terminal, the script asks whether to copy pnix
into ~/.local/share/pnix (default, recommended for users) or symlink it to this
checkout (recommended for developers and git-mode pnix-update). Non-interactive
runs default to --copy.

Options:
  --copy             Copy pnix-cores and pnix-profiles into ~/.local/share/pnix.
  --link             Symlink ~/.local/share/pnix/{cores,pnix-profiles} to this checkout.
  --local-dir DIR    Use DIR for local profiles (symlinked at ~/.config/pnix/local).
  --user             Accepted for compatibility (user-space is the only scope).
  --no-rc            Do not touch .bashrc, .zshrc or .profile.
  --no-configure     Skip the display language / editor questions.
  --install-fonts    Install bundled terminal fonts without asking.
  --no-fonts         Skip bundled font installation without asking.
  --lang CODE        Forward --lang to the configuration step.
  --editor CMD       Forward --editor to the configuration step.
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

_expand_tilde() {
  local raw="${1:-}"
  # shellcheck disable=SC2088 # intentional literal tilde prefix match
  case "$raw" in
    '~/'*) printf '%s/%s\n' "$TARGET_HOME" "${raw#~/}" ;;
    '~') printf '%s\n' "$TARGET_HOME" ;;
    *) printf '%s\n' "$raw" ;;
  esac
}

_prompt_mode() {
  local choice
  printf '\n==> Install mode / Chế độ cài đặt\n'
  printf '  1) copy  %s  (default, recommended for users / khuyến nghị cho người dùng)\n' "$INSTALL_ROOT"
  printf '  2) link  %s -> %s  (dev / git pull)\n' "$INSTALL_CORES" "$REPO_DIR"
  printf 'Choice / Lựa chọn [Enter = copy, 1 = copy, 2 = link]: '
  read -r choice || choice=""
  case "$choice" in
    '' | 1 | copy) INSTALL_MODE="copy" ;;
    2 | link) INSTALL_MODE="link" ;;
    *)
      log_warn_t msg.install_invalid_mode_using_copy "$choice"
      INSTALL_MODE="copy"
      ;;
  esac
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --user)
      shift
      ;;
    --system | --prefix)
      log_err_t msg.install_system_removed
      exit 2
      ;;
    --copy)
      MODE_COPY=1
      INSTALL_MODE="copy"
      shift
      ;;
    --link)
      MODE_LINK=1
      INSTALL_MODE="link"
      shift
      ;;
    --local-dir)
      [ "$#" -ge 2 ] || {
        log_err_t msg.install_local_dir_needs_value
        exit 2
      }
      LOCAL_DIR_ARG="$2"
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

if [ "$MODE_COPY" -eq 1 ] && [ "$MODE_LINK" -eq 1 ]; then
  log_err_t msg.install_mode_conflict
  exit 2
fi

pnix_require_nonroot || exit 1

if [ "${PNIX_INSTALL_NO_RC:-0}" = "1" ]; then
  NO_RC=1
fi
if [ "${PNIX_INSTALL_NO_CONFIGURE:-0}" = "1" ]; then
  NO_CONFIGURE=1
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

_is_valid_profiles_dir() {
  local d="${1:-}"
  [ -d "$d" ] || return 1
  [ -d "${d}/cached_profiles" ] || [ -d "${d}/templates" ] || [ -d "${d}/profiles" ]
}

_resolve_profiles_source() {
  local cand input expanded
  PROFILES_SRC=""
  if [ -n "${PNIX_PROFILES_ROOT:-}" ] \
    && [ "$(readlink -f "$PNIX_PROFILES_ROOT" 2> /dev/null || true)" != "$(readlink -f "$REPO_DIR" 2> /dev/null || true)" ] \
    && _is_valid_profiles_dir "$PNIX_PROFILES_ROOT"; then
    PROFILES_SRC="$(cd -P "$PNIX_PROFILES_ROOT" && pwd -P)"
    return 0
  fi
  for cand in "${REPO_DIR}/pnix-profiles" "${REPO_DIR}/../pnix-profiles"; do
    if _is_valid_profiles_dir "$cand"; then
      PROFILES_SRC="$(cd -P "$cand" && pwd -P)"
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
  expanded="$(_expand_tilde "$input")"
  if ! _is_valid_profiles_dir "$expanded"; then
    log_warn_t msg.install_profiles_invalid "$expanded"
    return 0
  fi
  PROFILES_SRC="$(cd -P "$expanded" && pwd -P)"
  return 0
}

_copy_tree() {
  local src="$1" dest="$2" kind="$3" parent stage prev
  parent="$(dirname "$dest")"
  mkdir -p "$parent"
  stage="$(mktemp -d "${parent}/.staging-${kind}.XXXXXX")"
  if [ "$kind" = "cores" ]; then
    tar -C "$src" \
      --exclude='./.git' \
      --exclude='./.pnix.local.config' \
      --exclude='./.pnix.state' \
      --exclude='./.pnix.state.migrated' \
      --exclude='./local' \
      -cf - . | tar -C "$stage" -xf -
  else
    tar -C "$src" \
      --exclude='./.git' \
      --exclude='./local' \
      -cf - . | tar -C "$stage" -xf -
  fi
  # Keep files user-writable so users can inspect or patch code locally.
  chmod -R u+rwX "$stage" 2> /dev/null || true
  prev="${parent}/${kind}.prev.$$"
  rm -rf "$prev"
  if [ -L "$dest" ]; then
    rm -f "$dest"
  elif [ -d "$dest" ]; then
    mv "$dest" "$prev"
  fi
  if ! mv "$stage" "$dest"; then
    [ -d "$prev" ] && mv "$prev" "$dest" 2> /dev/null || true
    rm -rf "$stage"
    return 1
  fi
  rm -rf "$prev"
  log_info_t msg.install_copied "$src" "$dest"
}

_link_tree() {
  local src="$1" dest="$2"
  mkdir -p "$(dirname "$dest")"
  if [ -L "$dest" ]; then
    rm -f "$dest"
  elif [ -d "$dest" ]; then
    rm -rf "$dest"
  fi
  ln -sfn "$src" "$dest"
  log_info_t msg.install_linked_app "$dest" "$src"
}

IN_PLACE=0
if [ -e "$INSTALL_CORES" ] \
  && [ "$(readlink -f "$REPO_DIR" 2> /dev/null || true)" = "$(readlink -f "$INSTALL_CORES" 2> /dev/null || true)" ]; then
  IN_PLACE=1
fi

if [ "$IN_PLACE" -eq 0 ]; then
  if [ -z "$INSTALL_MODE" ]; then
    if _interactive; then
      _prompt_mode
    else
      INSTALL_MODE="copy"
    fi
  fi

  PROFILES_SRC=""
  _resolve_profiles_source

  if [ "$INSTALL_MODE" = "copy" ]; then
    _copy_tree "$REPO_DIR" "$INSTALL_CORES" "cores"
    if [ -n "$PROFILES_SRC" ]; then
      _copy_tree "$PROFILES_SRC" "$INSTALL_PROFILES" "profiles"
    fi
  else
    _link_tree "$REPO_DIR" "$INSTALL_CORES"
    if [ -n "$PROFILES_SRC" ]; then
      _link_tree "$PROFILES_SRC" "$INSTALL_PROFILES"
    fi
  fi
fi

ACTIVE_CORES="$INSTALL_CORES"
PNIX_ROOT="$ACTIVE_CORES"
export PNIX_ROOT
if [ -d "$INSTALL_PROFILES" ]; then
  PNIX_PROFILES_ROOT="$INSTALL_PROFILES"
  export PNIX_PROFILES_ROOT
fi

chmod +x "${ACTIVE_CORES}/bin"/*.sh "${ACTIVE_CORES}/scripts"/*.sh
bash "${ACTIVE_CORES}/scripts/extract-vendor-docs.sh"

log_info_t msg.install_bindir "$BINDIR"
mkdir -p "$BINDIR"

_install_link() {
  local src="$1" target="$2"
  if [ ! -f "$src" ]; then
    log_warn_t msg.install_missing_script "$src"
    return 0
  fi
  ln -sf "$src" "$target"
  log_info_t msg.install_symlink "$src" "$target"
}

_install_link "${ACTIVE_CORES}/bin/pnix.sh" "${BINDIR}/pnix"
for s in "${SCRIPTS[@]}"; do
  _install_link "${ACTIVE_CORES}/bin/pnix-${s}.sh" "${BINDIR}/pnix-${s}"
done

if [ "$NO_RC" -eq 0 ]; then
  pnix_rc_add_path "$BINDIR" "$TARGET_HOME"
fi

_setup_local_dir() {
  local default_local="${CONFIG_HOME%/}/pnix/local"
  local chosen="" expanded="" target=""

  if [ -n "${PNIX_LOCAL_PROFILES_ROOT:-}" ] && [ -z "$LOCAL_DIR_ARG" ]; then
    mkdir -p "${PNIX_LOCAL_PROFILES_ROOT}/profiles" \
      "${PNIX_LOCAL_PROFILES_ROOT}/cached_profiles" \
      "${PNIX_LOCAL_PROFILES_ROOT}/unused" \
      "${PNIX_LOCAL_PROFILES_ROOT}/backup"
    log_info_t msg.install_local_ready "$PNIX_LOCAL_PROFILES_ROOT"
    return 0
  fi

  if [ -n "$LOCAL_DIR_ARG" ]; then
    chosen="$LOCAL_DIR_ARG"
  elif [ ! -e "$default_local" ] && [ ! -L "$default_local" ] && _interactive; then
    printf '\n[?] %s ' "$(pnix_msg msg.install_local_prompt "$default_local")"
    read -r chosen || chosen=""
  fi

  if [ -n "$chosen" ]; then
    expanded="$(_expand_tilde "$chosen")"
    case "$expanded" in
      /*) ;;
      *) expanded="${PWD}/${expanded}" ;;
    esac
    mkdir -p "$expanded"
    target="$(cd -P "$expanded" && pwd -P)"
    mkdir -p "$(dirname "$default_local")"
    if [ "$(readlink -m "$default_local")" != "$target" ]; then
      if [ -L "$default_local" ]; then
        rm -f "$default_local"
      elif [ -d "$default_local" ]; then
        rmdir "$default_local" 2> /dev/null || true
      fi
      if [ ! -e "$default_local" ]; then
        ln -sfn "$target" "$default_local"
        log_info_t msg.install_local_linked "$default_local" "$target"
      fi
    fi
  else
    mkdir -p "$default_local"
  fi

  mkdir -p "${default_local}/profiles" \
    "${default_local}/cached_profiles" \
    "${default_local}/unused" \
    "${default_local}/backup"
  log_info_t msg.install_local_ready "$default_local"
}

_setup_local_dir

pnix_detect_env > /dev/null 2>&1 || true
if [ -n "${PNIX_DISTRO:-}" ]; then
  pnix_workspace_ensure || exit 1
else
  pnix_workspace_ensure --best-effort
fi

if [ "$NO_CONFIGURE" -eq 0 ]; then
  if [ "${#CONFIGURE_ARGS[@]}" -gt 0 ]; then
    PNIX_ROOT="$ACTIVE_CORES" bash "${ACTIVE_CORES}/scripts/install-configure.sh" "${CONFIGURE_ARGS[@]}"
  else
    PNIX_ROOT="$ACTIVE_CORES" bash "${ACTIVE_CORES}/scripts/install-configure.sh"
  fi
else
  log_info_t msg.install_configure_skipped
fi

_install_bundled_fonts() {
  local font_dest ans
  local -a bundled_fonts=() font_args=()
  shopt -s nullglob
  bundled_fonts=("${ACTIVE_CORES}/vendor/fonts"/*.ttf "${ACTIVE_CORES}/vendor/fonts"/*.otf)
  shopt -u nullglob
  [ "${#bundled_fonts[@]}" -gt 0 ] || return 0

  font_dest="${DATA_HOME%/}/fonts/pnix"
  font_args=(--user --target-home "$TARGET_HOME")

  case "$FONTS_MODE" in
    skip)
      log_info_t msg.install_fonts_skipped
      return 0
      ;;
    install)
      PNIX_ROOT="$ACTIVE_CORES" bash "${ACTIVE_CORES}/scripts/install-fonts.sh" "${font_args[@]}"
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
      PNIX_ROOT="$ACTIVE_CORES" bash "${ACTIVE_CORES}/scripts/install-fonts.sh" "${font_args[@]}"
      ;;
    *)
      log_info_t msg.install_fonts_skipped
      ;;
  esac
}

_install_bundled_fonts

if ! pnix_rc_dir_in_path "$BINDIR"; then
  log_info_t msg.install_path_hint "$BINDIR"
fi

log_info_t msg.install_summary_header
pnix_msg msg.install_summary_line "App:" "$INSTALL_ROOT"
pnix_msg msg.install_summary_line "Bin:" "$BINDIR"
pnix_msg msg.install_summary_line "Config:" "$(pnix_config_file 2> /dev/null || printf '%s/pnix/config' "${CONFIG_HOME%/}")"
pnix_msg msg.install_summary_line "Local:" "$(pnix_local_profiles_root)"
pnix_msg msg.install_summary_line "State:" "$(pnix_state_dir 2> /dev/null || printf '%s/pnix' "${STATE_HOME%/}")"
if INSTALLED_TOKEN="$(pnix_token 2> /dev/null || true)" && [ -n "$INSTALLED_TOKEN" ]; then
  pnix_msg msg.install_summary_line "Token:" "$INSTALLED_TOKEN"
fi
pnix_msg msg.install_summary_line "Cache:" "${CACHE_HOME%/}/pnix"

log_info_t msg.install_done "$BINDIR"
