#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

# ------------------------------------------------------------------------------
# 1. LOCATE PROJECT ROOT & LOAD LIBRARIES
# ------------------------------------------------------------------------------
SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
  DIR="$(cd -P "$(dirname "$SOURCE")" > /dev/null 2>&1 && pwd)"
  SOURCE="$(readlink "$SOURCE")"
  [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
PNIX_ROOT="$(cd -P "$(dirname "$SOURCE")/../.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

. "${PNIX_ROOT}/utils/detect.sh"
. "${PNIX_ROOT}/utils/common.sh"

pnix_detect_env
pnix_trap_errors
pnix_require_nonroot || exit 1

# ------------------------------------------------------------------------------
# 2. HELP & BACKEND GUARD
# ------------------------------------------------------------------------------
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" || $# -eq 0 ]]; then
  show_help "$(basename "$0")"
  [ $# -eq 0 ] && exit 1
  exit 0
fi

if [ "${PNIX_BACKEND}" != "xbps" ]; then
  log_err_t msg.vup_only_supported_on_xbps
  exit 1
fi

# ------------------------------------------------------------------------------
# 3. SETTINGS
# ------------------------------------------------------------------------------
VUP_MODE="${VUP_MODE:-$(pnix_setting PNIX_VUP_MODE prebuilt)}"
case "$VUP_MODE" in
  prebuilt | build) ;;
  *)
    log_err_t msg.vup_invalid_mode "$VUP_MODE"
    exit 1
    ;;
esac

PNIX_CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/pnix"
BINPKGS_DIR="$(pnix_setting PNIX_VUP_BINPKGS_DIR "${PNIX_CACHE_DIR}/vup-binpkgs")"
BINPKGS_DIR="${BINPKGS_DIR%/}"
export PNIX_VUP_BINPKGS_DIR="$BINPKGS_DIR"
VUP_FORCE="$(pnix_setting PNIX_VUP_FORCE 0)"

LOCK_PATH="${BINPKGS_DIR}.pnix-lock"
LOCKED=0

# ------------------------------------------------------------------------------
# 4. LOCK & CLEANUP
# ------------------------------------------------------------------------------
_pnix_vup_cleanup() {
  if [ "$LOCKED" -eq 1 ]; then
    rmdir "$LOCK_PATH" 2> /dev/null || true
    LOCKED=0
  fi
}

_pnix_vup_lock() {
  mkdir -p "$(dirname "$LOCK_PATH")" || return 1
  if ! mkdir "$LOCK_PATH" 2> /dev/null; then
    log_err_t msg.vup_lock_busy "$LOCK_PATH"
    return 1
  fi
  LOCKED=1
}

# Ensure vuru config exists so vuru never blocks on its first-run prompt.
_ensure_vuru_config() {
  local cfg_dir cfg_file build_local="false"
  cfg_dir="${XDG_CONFIG_HOME:-$HOME/.config}/vuru"
  cfg_file="${cfg_dir}/config.conf"
  [ -f "$cfg_file" ] && return 0
  mkdir -p "$cfg_dir" || return 1
  [ "$VUP_MODE" = "build" ] && build_local="true"
  printf '# Auto-initialized by pnix for non-interactive operation\nbuild_local = %s\n' \
    "$build_local" > "$cfg_file"
}

_ensure_vuru_cmd() {
  if ! command -v vuru > /dev/null 2>&1; then
    log_err_t msg.vup_vuru_not_found
    return 1
  fi
}

_vup_mode_flag() {
  if [ "$VUP_MODE" = "build" ]; then
    printf '%s\n' "--build"
  else
    printf '%s\n' "--prebuilt"
  fi
}

_installed_version() {
  local raw
  raw="$(xbps-query -p pkgver "$1" 2> /dev/null || true)"
  [ -n "$raw" ] || return 0
  printf '%s\n' "${raw#"$1"-}"
}

_binpkg_version() {
  local pkg="$1" f base stem pkgver
  [ -d "$BINPKGS_DIR" ] || return 0
  for f in "$BINPKGS_DIR/${pkg}-"*.xbps; do
    [ -f "$f" ] || continue
    base="${f##*/}"
    stem="${base%.xbps}"
    pkgver="${stem%.*}"
    if [ "${pkgver%-*}" = "$pkg" ]; then
      printf '%s\n' "${pkgver#"$pkg"-}"
      return 0
    fi
  done
}

_index_binpkgs() {
  local -a files=()
  mkdir -p "$BINPKGS_DIR" || return 1
  shopt -s nullglob
  files=("$BINPKGS_DIR"/*.xbps)
  shopt -u nullglob
  if [ "${#files[@]}" -gt 0 ]; then
    xbps-rindex -a "${files[@]}" > /dev/null 2>&1 || true
  fi
  xbps-rindex -c "$BINPKGS_DIR" > /dev/null 2>&1 || true
}

_validate_pkg_name() {
  local pkg="$1"
  if ! [[ "$pkg" =~ ^[a-z0-9][a-z0-9+._-]*$ ]]; then
    log_err_t msg.invalid_vup_deps_entry_use_bare "$pkg"
    return 1
  fi
}

_vup_run_one() {
  local pkg="$1" mode_flag inst rec rec_ver ver
  _validate_pkg_name "$pkg" || return 1
  inst="$(_installed_version "$pkg")"
  rec="$(pnix_vup_record_get "$pkg" || true)"
  rec_ver="${rec%% *}"

  if [ "$VUP_FORCE" != "1" ] && [ -n "$inst" ] && [ -z "$rec" ]; then
    log_info_t msg.vup_pkg_already_installed_manual "$pkg" "$inst"
    return 0
  fi
  if [ "$VUP_FORCE" != "1" ] && [ -n "$inst" ] && [ "$inst" = "$rec_ver" ]; then
    log_info_t msg.vup_pkg_up_to_date "$pkg" "$inst"
    return 0
  fi

  mode_flag="$(_vup_mode_flag)"
  log_info_t msg.vup_preparing_package "$pkg" "$VUP_MODE"
  pnix_ui_run_plain --title "$(pnix_msg msg.vup_preparing_package "$pkg" "$VUP_MODE")" \
    -- vuru install "$pkg" "$mode_flag" || {
    log_err_t msg.vup_prepare_failed "$pkg"
    return 1
  }

  _index_binpkgs
  ver="$(_binpkg_version "$pkg")"
  [ -n "$ver" ] || ver="$(_installed_version "$pkg")"
  [ -n "$ver" ] || ver="0_1"
  pnix_vup_record_set "$pkg" "$ver" "$BINPKGS_DIR" || log_warn_t msg.vup_cannot_write_record "$pkg"
}

_vup_update_one() {
  local pkg="$1" mode_flag rec ver
  _validate_pkg_name "$pkg" || return 1
  rec="$(pnix_vup_record_get "$pkg" || true)"
  mode_flag="$(_vup_mode_flag)"

  log_info_t msg.vup_updating_package "$pkg" "$VUP_MODE"
  pnix_ui_run_plain --title "$(pnix_msg msg.vup_updating_package "$pkg" "$VUP_MODE")" \
    -- vuru update "$pkg" "$mode_flag" || {
    log_err_t msg.vup_update_failed "$pkg"
    return 1
  }

  _index_binpkgs
  ver="$(_binpkg_version "$pkg")"
  [ -n "$ver" ] || ver="$(_installed_version "$pkg")"
  if [ -n "$ver" ] && [ -n "$rec" ]; then
    pnix_vup_record_set "$pkg" "$ver" "$BINPKGS_DIR" || log_warn_t msg.vup_cannot_write_record "$pkg"
  fi
}

_run_with_lock() {
  local worker="$1" pkg
  shift
  trap '_pnix_vup_cleanup' EXIT INT TERM HUP
  _pnix_vup_lock || exit 1
  _ensure_vuru_cmd || exit 1
  _ensure_vuru_config || exit 1
  mkdir -p "$BINPKGS_DIR" || exit 1
  for pkg in "$@"; do
    "$worker" "$pkg" || exit 1
  done
}

# ------------------------------------------------------------------------------
# 5. COMMANDS
# ------------------------------------------------------------------------------
cmd="${1:-}"
shift || true

case "$cmd" in
  run)
    [ $# -gt 0 ] || {
      log_err_t msg.vup_run_requires_package
      exit 1
    }
    _run_with_lock _vup_run_one "$@"
    ;;
  update)
    [ $# -gt 0 ] || {
      log_err_t msg.vup_update_requires_package
      exit 1
    }
    _run_with_lock _vup_update_one "$@"
    ;;
  *)
    log_err_t msg.invalid_command "$cmd"
    show_help "$(basename "$0")"
    exit 1
    ;;
esac
