#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# scripts/install-fonts.sh - Verify and install/uninstall bundled Noto Sans fonts.
set -Eeuo pipefail

if [ -z "${PNIX_ROOT:-}" ]; then
  SOURCE="${BASH_SOURCE[0]}"
  while [ -L "$SOURCE" ]; do
    DIR="$(cd -P "$(dirname "$SOURCE")" > /dev/null 2>&1 && pwd)"
    SOURCE="$(readlink "$SOURCE")"
    [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
  done
  PNIX_ROOT="$(cd -P "$(dirname "$SOURCE")/.." > /dev/null 2>&1 && pwd)"
fi
export PNIX_ROOT

# shellcheck source=../utils/common.sh
. "${PNIX_ROOT}/utils/common.sh"
pnix_trap_errors

SCOPE="user"
PREFIX="${PREFIX:-/usr/local}"
DESTDIR="${DESTDIR:-}"
TARGET_HOME=""
UNINSTALL=0

usage() {
  cat << 'EOF'
Usage: install-fonts.sh [OPTIONS]

Verify bundled Noto Sans fonts against vendor/SHA256SUMS and install (or remove)
them under the user or system fonts directory.

Options:
  --user             Target ~/.local/share/fonts/pnix (default).
  --system           Target ${DESTDIR}${PREFIX}/share/fonts/pnix.
  --prefix DIR       System prefix (default /usr/local).
  --target-home DIR  Override home directory for --user scope.
  --uninstall        Remove the installed pnix fonts directory.
  -h, --help         Show this help.
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --user)
      SCOPE="user"
      shift
      ;;
    --system)
      SCOPE="system"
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
    --target-home)
      [ "$#" -ge 2 ] || {
        log_err_t msg.install_unknown_option "$1"
        exit 2
      }
      TARGET_HOME="$2"
      shift 2
      ;;
    --uninstall)
      UNINSTALL=1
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

_resolve_user_home() {
  if [ -n "$TARGET_HOME" ]; then
    printf '%s\n' "$TARGET_HOME"
    return 0
  fi
  if [ "$(id -u)" -ne 0 ]; then
    printf '%s\n' "${HOME:?HOME is not set}"
    return 0
  fi
  if [ -n "${SUDO_USER:-}" ]; then
    getent passwd "$SUDO_USER" | awk -F: '{ print $6; exit }'
    return 0
  fi
  return 1
}

_give_back() {
  [ "$(id -u)" -eq 0 ] || return 0
  [ -n "${SUDO_USER:-}" ] || return 0
  chown -R "${SUDO_USER}:" "$@" 2> /dev/null \
    || log_warn_t msg.could_not_give_back_to "$*" "$SUDO_USER"
}

_refresh_fc_cache() {
  local dir="$1" fc_bin
  fc_bin="${PNIX_FC_CACHE_BIN:-$(command -v fc-cache 2> /dev/null || true)}"
  [ -n "$fc_bin" ] && [ -x "$fc_bin" ] || return 0
  if "$fc_bin" -f "$dir" > /dev/null 2>&1; then
    log_info_t msg.install_fonts_cache_updated "$dir"
  fi
}

if [ "$SCOPE" = "user" ]; then
  if ! HOME_DIR="$(_resolve_user_home)"; then
    log_err_t msg.install_user_needs_normal_user
    exit 1
  fi
  FONT_DEST="${HOME_DIR}/.local/share/fonts/pnix"
else
  FONT_DEST="${DESTDIR}${PREFIX}/share/fonts/pnix"
fi

if [ "$UNINSTALL" -eq 1 ]; then
  if [ -d "$FONT_DEST" ]; then
    rm -rf "$FONT_DEST"
    log_info_t msg.uninstall_fonts_removed "$FONT_DEST"
    _refresh_fc_cache "$(dirname "$FONT_DEST")"
  fi
  exit 0
fi

FONT_SRC="${PNIX_ROOT}/vendor/fonts"
SUMS_FILE="${PNIX_ROOT}/vendor/SHA256SUMS"

shopt -s nullglob
FONT_FILES=("${FONT_SRC}"/*.ttf "${FONT_SRC}"/*.otf)
shopt -u nullglob

if [ "${#FONT_FILES[@]}" -eq 0 ]; then
  log_info_t msg.install_fonts_none "$FONT_SRC"
  exit 0
fi

# Verify every bundled font against vendor/SHA256SUMS before copying any file.
for font in "${FONT_FILES[@]}"; do
  base="$(basename "$font")"
  if [ -f "$SUMS_FILE" ]; then
    expected="$(awk -v path="vendor/fonts/${base}" '$2 == path { print $1; exit }' "$SUMS_FILE")"
    if [ -n "$expected" ]; then
      actual="$(sha256sum "$font" | awk '{ print $1 }')"
      if [ "$actual" != "$expected" ]; then
        log_err_t msg.install_fonts_sha_mismatch "$font"
        exit 1
      fi
    fi
  fi
done

mkdir -p "$FONT_DEST"
for font in "${FONT_FILES[@]}"; do
  cp -f -- "$font" "${FONT_DEST}/$(basename "$font")"
  chmod 0644 "${FONT_DEST}/$(basename "$font")"
done

if [ "$SCOPE" = "user" ]; then
  _give_back "$FONT_DEST"
fi

log_info_t msg.install_fonts_done "${#FONT_FILES[@]}" "$FONT_DEST"
_refresh_fc_cache "$FONT_DEST"
