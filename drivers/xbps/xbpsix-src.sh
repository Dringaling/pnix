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
# 2. HELP
# ------------------------------------------------------------------------------
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" || $# -eq 0 ]]; then
  show_help "$(basename "$0")"
  [ $# -eq 0 ] && exit 1
  exit 0
fi

if [ "${PNIX_BACKEND}" != "xbps" ]; then
  src_err_t msg.source_builds_src_deps_are_only
  exit 1
fi

# ------------------------------------------------------------------------------
# 3. SETTINGS
# ------------------------------------------------------------------------------
SRC_DIR="$(pnix_setting PNIX_SRC_DIR "$HOME/void-packages")"
SRC_DIR="${SRC_DIR%/}"
ACTIVE_SRC_DIR="$SRC_DIR"
TMP_SRC_DIR=""
PNIX_CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/pnix"
BINPKGS_DIR="$(pnix_setting PNIX_SRC_BINPKGS_DIR "${PNIX_CACHE_DIR}/xbps-binpkgs")"
BINPKGS_DIR="${BINPKGS_DIR%/}"
SRC_REPO="$(pnix_setting PNIX_SRC_REPO "https://github.com/void-linux/void-packages")"
SRC_ALLOW_RESTRICTED="${SRC_ALLOW_RESTRICTED:-$(pnix_setting PNIX_SRC_ALLOW_RESTRICTED true)}"
SRC_KEEP_BINPKGS="${SRC_KEEP_BINPKGS:-$(pnix_setting PNIX_SRC_KEEP_BINPKGS true)}"
SRC_CLEAN="${SRC_CLEAN:-$(pnix_setting PNIX_SRC_CLEAN clean)}"
SRC_FORCE="$(pnix_setting PNIX_SRC_FORCE 0)"
MIN_FREE_MB="$(pnix_setting PNIX_SRC_MIN_FREE_MB 5120)"

CONF_PNIX="${ACTIVE_SRC_DIR}/etc/conf.pnix"
CONF_BAK="${CONF_PNIX}.pnix-bak"
LOCK_PATH="${SRC_DIR}.pnix-lock"
CONF_BACKED_UP=0
CONF_PREPARED=0
CONF_DONE=0
LOCKED=0
_MASTERDIR_FRESH=0
_MASTERDIR_UPDATED=0

# ------------------------------------------------------------------------------
# 4. HOOKS (restore etc/conf.pnix + release the lock)
# ------------------------------------------------------------------------------
_pnix_src_conf_restore() {
  [ "$CONF_DONE" -eq 1 ] && return 0
  CONF_DONE=1
  [ "$CONF_PREPARED" -eq 1 ] || return 0
  [ -n "$ACTIVE_SRC_DIR" ] || return 0
  if [ "$CONF_BACKED_UP" -eq 1 ] && [ -f "$CONF_BAK" ]; then
    mv -f "$CONF_BAK" "$CONF_PNIX"
    src_info_t msg.restored_to_its_original_state "${CONF_PNIX}"
  else
    rm -f "$CONF_PNIX"
  fi
}

_pnix_src_cleanup() {
  _pnix_src_conf_restore
  if [ -n "${TMP_SRC_DIR:-}" ] && [ -d "${TMP_SRC_DIR:-}" ]; then
    rm -rf "$TMP_SRC_DIR"
    TMP_SRC_DIR=""
  fi
  if [ "$LOCKED" -eq 1 ]; then
    rmdir "$LOCK_PATH" 2> /dev/null || true
    LOCKED=0
  fi
}

_pnix_src_conf_prepare() {
  [ "$SRC_ALLOW_RESTRICTED" = "true" ] || return 0
  mkdir -p "$(dirname "$CONF_PNIX")" || return 1
  if [ -e "$CONF_PNIX" ]; then
    mv -f "$CONF_PNIX" "$CONF_BAK"
    CONF_BACKED_UP=1
  fi
  printf 'XBPS_ALLOW_RESTRICTED=yes\n' > "$CONF_PNIX"
  CONF_PREPARED=1
}

_pnix_src_lock() {
  if ! mkdir "$LOCK_PATH" 2> /dev/null; then
    src_err_t msg.another_source_build_is_already_running "$LOCK_PATH"
    src_err_t msg.if_no_build_is_running_remove
    return 1
  fi
  LOCKED=1
}

_check_free_space() {
  local path="$1" avail
  [ "${MIN_FREE_MB:-0}" -gt 0 ] || return 0
  avail="$(df -Pk "$path" 2> /dev/null | awk 'NR==2 {print $4}')"
  [ -n "$avail" ] || return 0
  if [ "$avail" -lt $((MIN_FREE_MB * 1024)) ]; then
    src_warn_t msg.low_free_space_at_kib_available "$(dirname "$path")" "${avail}" "$((MIN_FREE_MB * 1024))"
  fi
}

_xbps_src() {
  local -a extra=()
  [ -f "$CONF_PNIX" ] && extra=("-c" "pnix")
  (
    cd "$ACTIVE_SRC_DIR" || exit 1
    if [ ${#extra[@]} -gt 0 ]; then
      ./xbps-src "${extra[@]}" "$@"
    else
      ./xbps-src "$@"
    fi
  )
}

_clone_temp_src() {
  mkdir -p "$PNIX_CACHE_DIR" || return 1
  TMP_SRC_DIR="$(mktemp -d "${PNIX_CACHE_DIR}/xbps-src-tmp.XXXXXX")"
  _check_free_space "$PNIX_CACHE_DIR"
  src_info_t msg.cloning_temp_void_packages "$TMP_SRC_DIR"
  if ! git clone --depth=1 "$SRC_REPO" "$TMP_SRC_DIR"; then
    src_err_t msg.cloning_void_packages_failed
    src_err_t msg.tip_check_your_network_connection_or
    return 1
  fi
  ACTIVE_SRC_DIR="$TMP_SRC_DIR"
  CONF_PNIX="${ACTIVE_SRC_DIR}/etc/conf.pnix"
  CONF_BAK="${CONF_PNIX}.pnix-bak"
}

_handle_dirty_repo() {
  local opt1 opt2 opt3 opt4 choice
  if pnix_is_interactive; then
    src_warn_t msg.dirty_void_packages_detected "$SRC_DIR"
    opt1="$(pnix_msg msg.dirty_opt_temp_clone "$PNIX_CACHE_DIR")"
    opt2="$(pnix_msg msg.dirty_opt_reset_pull)"
    opt3="$(pnix_msg msg.dirty_opt_continue)"
    opt4="$(pnix_msg msg.dirty_opt_abort)"
    choice="$(pnix_ui_menu --with-desc --header "$(pnix_msg msg.dirty_tree_prompt_header "$SRC_DIR")" -- \
      "$opt1"$'\t'"$(pnix_msg msg.dirty_opt_temp_clone_desc)" \
      "$opt2"$'\t'"$(pnix_msg msg.dirty_opt_reset_pull_desc)" \
      "$opt3"$'\t'"$(pnix_msg msg.dirty_opt_continue_desc)" \
      "$opt4"$'\t'"$(pnix_msg msg.dirty_opt_abort_desc)" || true)"
    case "$choice" in
      1\)*)
        _clone_temp_src || return 1
        ;;
      2\)*)
        src_warn_t msg.resetting_void_packages "$SRC_DIR"
        git -C "$SRC_DIR" reset --hard && git -C "$SRC_DIR" clean -fd || return 1
        src_info_t msg.updating_void_packages_git_pull_ff
        git -C "$SRC_DIR" pull --ff-only || src_warn_t msg.git_pull_failed_continuing_with_the
        ;;
      3\)*)
        src_warn_t msg.continuing_on_dirty_checkout "$SRC_DIR"
        ;;
      *)
        src_info_t msg.source_build_aborted
        return 1
        ;;
    esac
  else
    _clone_temp_src || return 1
  fi
}

_ensure_repo() {
  if [ -x "$SRC_DIR/xbps-src" ]; then
    src_info_t msg.reusing_void_packages "$SRC_DIR"
  elif [ -e "$SRC_DIR" ]; then
    src_err_t msg.exists_but_has_no_xbps_src "$SRC_DIR"
    return 1
  else
    mkdir -p "$(dirname "$SRC_DIR")" || return 1
    _check_free_space "$(dirname "$SRC_DIR")"
    src_info_t msg.no_void_packages_checkout_yet_cloning
    src_info_t msg.message "$SRC_REPO" "$SRC_DIR"
    if ! git clone --depth=1 "$SRC_REPO" "$SRC_DIR"; then
      src_err_t msg.cloning_void_packages_failed
      src_err_t msg.tip_check_your_network_connection_or
      return 1
    fi
  fi
  if [ ! -w "$SRC_DIR" ] || [ ! -O "$SRC_DIR" ]; then
    src_err_t msg.is_not_writable_by_fix_permissions "$SRC_DIR" "$(id -un)" "$(id -un)" "$SRC_DIR"
    return 1
  fi
  if [ -d "$SRC_DIR/.git" ]; then
    local commit
    commit="$(git -C "$SRC_DIR" rev-parse --short HEAD 2> /dev/null || true)"
    [ -n "$commit" ] && src_info_t msg.void_packages_commit "$commit"
    src_info_t msg.updating_void_packages_git_pull_ff
    if ! git -C "$SRC_DIR" pull --ff-only; then
      if [ -n "$(git -C "$SRC_DIR" status --porcelain 2> /dev/null || true)" ]; then
        _handle_dirty_repo || return 1
      else
        src_warn_t msg.git_pull_failed_continuing_with_the
      fi
    fi
  fi
}

_ensure_masterdir() {
  local found
  found="$(compgen -G "$ACTIVE_SRC_DIR/masterdir-*" | head -n 1 || true)"
  if [ -n "$found" ]; then
    return 0
  fi
  src_info_t msg.initializing_the_chroot_the_first_run
  if ! _xbps_src binary-bootstrap; then
    src_err_t msg.initializing_the_masterdir_failed_binary_bootstrap
    src_err_t msg.tip_check_your_network_connection_and
    return 1
  fi
  _MASTERDIR_FRESH=1
}

_template_version() {
  local pkg="$1" out line ver="" rev=""
  out="$(_xbps_src show "$pkg" 2> /dev/null)" || return 1
  while IFS= read -r line; do
    case "$line" in
      version:*)
        if [ -z "$ver" ]; then
          ver="${line#version:}"
          ver="${ver#"${ver%%[![:space:]]*}"}"
        fi
        ;;
      revision:*)
        if [ -z "$rev" ]; then
          rev="${line#revision:}"
          rev="${rev#"${rev%%[![:space:]]*}"}"
        fi
        ;;
    esac
    [ -n "$ver" ] && [ -n "$rev" ] && break
  done <<< "$out"
  [ -n "$ver" ] || return 1
  printf '%s_%s\n' "$ver" "${rev:-1}"
}

# Installed version (<version>_<rev>) of a package, or nothing when absent.
# xbps-query -p pkgver prints "<pkg>-<version>_<rev>" while source records keep
# only "<version>_<rev>", so the package-name prefix is stripped here.
_installed_version() {
  local raw
  raw="$(xbps-query -p pkgver "$1" 2> /dev/null || true)"
  [ -n "$raw" ] || return 0
  printf '%s\n' "${raw#"$1"-}"
}

_find_binpkg_match() {
  [ -d "$BINPKGS_DIR" ] || return 0
  find "$BINPKGS_DIR" -maxdepth 1 -type f -name "$1" 2> /dev/null | sort | head -n 1
}

_find_binpkg() {
  local pkg="$1" ver="$2" pkgfile
  pkgfile="$(_find_binpkg_match "${pkg}-${ver}.*.xbps")"
  if [ -z "$pkgfile" ]; then
    pkgfile="$(_find_binpkg_match "${pkg}-*.xbps")"
  fi
  printf '%s\n' "$pkgfile"
}

_find_hostdir_binpkg() {
  local pkg="$1" ver="$2" dir="$ACTIVE_SRC_DIR/hostdir/binpkgs" pkgfile=""
  [ -d "$dir" ] || return 0
  pkgfile="$(find "$dir" -maxdepth 2 -type f -name "${pkg}-${ver}.*.xbps" 2> /dev/null | sort | head -n 1)"
  if [ -z "$pkgfile" ]; then
    pkgfile="$(find "$dir" -maxdepth 2 -type f -name "${pkg}-*.xbps" 2> /dev/null | sort | head -n 1)"
  fi
  printf '%s\n' "$pkgfile"
}

# Copy a built .xbps flat into $BINPKGS_DIR, remove older versions of the exact
# same package name (without touching prefix-similar packages), and re-index.
_store_binpkg_in_cache() {
  local pkg="$1" built_file="$2" base dest f stem pkgver name
  mkdir -p "$BINPKGS_DIR" || return 1
  for f in "$BINPKGS_DIR/${pkg}-"*.xbps; do
    [ -e "$f" ] || continue
    base="${f##*/}"
    stem="${base%.xbps}"
    pkgver="${stem%.*}"
    name="${pkgver%-*}"
    [ "$name" = "$pkg" ] && rm -f "$f"
  done
  dest="$BINPKGS_DIR/${built_file##*/}"
  cp -f "$built_file" "$dest" || return 1
  xbps-rindex -a "$dest" > /dev/null 2>&1 || true
  xbps-rindex -c "$BINPKGS_DIR" > /dev/null 2>&1 || true
  printf '%s\n' "$dest"
}

_prepare_pkg() {
  local pkg="$1"
  if ! [[ "$pkg" =~ ^[a-z0-9][a-z0-9+._-]*$ ]]; then
    src_err_t msg.invalid_source_package_name "$pkg"
    return 1
  fi
  src_info_t msg.preparing_package "$pkg"
  _SRC_VER="$(_template_version "$pkg")" || {
    src_err_t msg.no_template_for_in "$pkg" "$ACTIVE_SRC_DIR"
    src_err_t msg.tip_check_the_package_name_or "$ACTIVE_SRC_DIR" "$pkg"
    return 1
  }
}

_build_pkg() {
  local pkg="$1" ver="$2" title
  if [ "$_MASTERDIR_FRESH" -eq 0 ] && [ "$_MASTERDIR_UPDATED" -eq 0 ]; then
    _MASTERDIR_UPDATED=1
    src_info_t msg.updating_masterdir_bootstrap
    _xbps_src bootstrap-update || src_warn_t msg.bootstrap_update_failed_continuing
  fi
  title="$(pnix_msg msg.building_package "$pkg" "${ver}")"
  src_info_t msg.building_package "$pkg" "${ver}"
  pnix_ui_run --title "$title" --op xbps-src --target "$pkg" -- _xbps_src pkg "$pkg" || {
    src_err_t msg.build_failed "$pkg"
    src_err_t msg.tip_check_your_network_connection_or_2 "$ACTIVE_SRC_DIR" "$pkg"
    return 1
  }
}

# Ensure a cached .xbps is registered in $BINPKGS_DIR's repodata index.
_ensure_binpkg_indexed() {
  local pkg="$1" ver="$2" pkgfile="$3"
  if [ "$(xbps-query -i --repository="$BINPKGS_DIR" -R -p pkgver "$pkg" 2> /dev/null || true)" != "${pkg}-${ver}" ]; then
    xbps-rindex -a "$pkgfile" > /dev/null 2>&1 || true
  fi
}

# Build + install one source package. Skips when the installed/recorded version
# matches the template version and reuses a matching binpkg already present in
# $BINPKGS_DIR; PNIX_SRC_FORCE=1 overrides both.
_build_one() {
  local pkg="$1" ver inst rec rec_ver pkgfile built_file
  _prepare_pkg "$pkg" || return 1
  ver="$_SRC_VER"
  inst="$(_installed_version "$pkg")"
  rec="$(pnix_src_record_get "$pkg" || true)"
  rec_ver="${rec%% *}"

  if [ "$SRC_FORCE" != "1" ] && [ "$inst" = "$ver" ] && [ "$rec_ver" = "$ver" ]; then
    src_info_t msg.source_package_is_up_to_date "$pkg" "${ver}"
    return 0
  fi
  if [ -n "$inst" ] && [ "$inst" != "$ver" ] && [ -z "$rec" ]; then
    src_warn_t msg.is_installed_from_the_repository_pnix "$pkg" "${inst}" "${ver}"
  fi

  pkgfile=""
  if [ "$SRC_FORCE" != "1" ]; then
    pkgfile="$(_find_binpkg_match "${pkg}-${ver}.*.xbps")"
  fi
  if [ -n "$pkgfile" ]; then
    src_info_t msg.already_available "$pkg" "${ver}" "$pkgfile"
    _ensure_binpkg_indexed "$pkg" "$ver" "$pkgfile"
  else
    _build_pkg "$pkg" "$ver" || return 1
    built_file="$(_find_hostdir_binpkg "$pkg" "$ver")"
    [ -n "$built_file" ] || {
      src_err_t msg.no_built_package_found_for_in "$pkg" "$ACTIVE_SRC_DIR"
      src_err_t msg.tip_read_the_build_log_above "$ACTIVE_SRC_DIR" "$pkg"
      return 1
    }
    pkgfile="$(_store_binpkg_in_cache "$pkg" "$built_file")" || return 1
  fi

  src_info_t msg.installing_package_from "$pkg" "$BINPKGS_DIR"
  pnix_ui_run_plain --title "$(pnix_msg msg.installing_package_from "$pkg" "$BINPKGS_DIR")" \
    -- elevate xbps-install -y --repository="$BINPKGS_DIR" "$pkg" || {
      src_err_t msg.installing_failed_xbps_install "$pkg"
      src_err_t msg.tip_check_sudo_doas_permissions_and
      return 1
    }
  pnix_src_record_set "$pkg" "$ver" "$BINPKGS_DIR" || src_warn_t msg.cannot_write_the_source_record_for "$pkg"

  if [ "$SRC_KEEP_BINPKGS" != "true" ]; then
    rm -f "$pkgfile"
    xbps-rindex -c "$BINPKGS_DIR" > /dev/null 2>&1 || true
  fi
}

# Build a package without installing it. Prints the artifact path.
_build_only() {
  local pkg="$1" ver pkgfile built_file
  _prepare_pkg "$pkg" || return 1
  ver="$_SRC_VER"
  pkgfile="$(_find_binpkg_match "${pkg}-${ver}.*.xbps")"
  if [ -n "$pkgfile" ] && [ "$SRC_FORCE" != "1" ]; then
    src_info_t msg.already_available "$pkg" "${ver}" "$pkgfile"
    return 0
  fi
  _build_pkg "$pkg" "$ver" || return 1
  built_file="$(_find_hostdir_binpkg "$pkg" "$ver")"
  [ -n "$built_file" ] || {
    src_err_t msg.no_artifact_found_for_in_hostdir "$pkg" "$ACTIVE_SRC_DIR"
    return 1
  }
  pkgfile="$(_store_binpkg_in_cache "$pkg" "$built_file")" || return 1
  src_info_t msg.artifact "$pkgfile"
}

_clean_hostdir_artifacts() {
  rm -rf \
    "${ACTIVE_SRC_DIR:?}/hostdir/sources" \
    "${ACTIVE_SRC_DIR:?}/hostdir/repocache" \
    "${ACTIVE_SRC_DIR:?}/hostdir"/repocache-* \
    "${ACTIVE_SRC_DIR:?}/hostdir/binpkgs"
}

_clean_workspace() {
  case "$SRC_CLEAN" in
    none) ;;
    clean)
      _xbps_src clean || src_warn_t msg.xbps_src_clean_failed
      _clean_hostdir_artifacts
      ;;
    zap)
      src_info_t msg.src_clean_zap_removing_masterdir_the
      _xbps_src zap || src_warn_t msg.xbps_src_zap_failed
      _clean_hostdir_artifacts
      ;;
    *)
      src_warn_t msg.src_clean_is_invalid_using_clean "$SRC_CLEAN"
      _xbps_src clean || src_warn_t msg.xbps_src_clean_failed
      _clean_hostdir_artifacts
      ;;
  esac
}

_run_with_workspace() {
  local worker="$1" pkg
  shift
  trap '_pnix_src_cleanup' EXIT INT TERM HUP
  _pnix_src_lock || exit 1
  _ensure_repo || exit 1
  _pnix_src_conf_prepare
  _ensure_masterdir || exit 1
  for pkg in "$@"; do
    "$worker" "$pkg" || exit 1
  done
  _clean_workspace
}

# ------------------------------------------------------------------------------
# 5. COMMANDS
# ------------------------------------------------------------------------------
cmd="${1:-}"
shift || true

case "$cmd" in
  build)
    [ $# -gt 0 ] || {
      src_err_t msg.build_requires_at_least_one_package
      exit 1
    }
    _run_with_workspace _build_only "$@"
    ;;
  run)
    [ $# -gt 0 ] || {
      src_err_t msg.run_requires_at_least_one_package
      exit 1
    }
    _run_with_workspace _build_one "$@"
    ;;
  status)
    [ $# -gt 0 ] || {
      src_err_t msg.status_requires_at_least_one_package
      exit 1
    }
    for pkg in "$@"; do
      if [ ! -x "$SRC_DIR/xbps-src" ]; then
        src_err_t msg.no_xbps_src_checkout_at "$SRC_DIR"
        exit 1
      fi
      ver="$(_template_version "$pkg" || true)"
      printf 'package: %s\ntemplate: %s\ninstalled: %s\nrecord: %s\n' \
        "$pkg" "${ver:-?}" "$(_installed_version "$pkg")" "$(pnix_src_record_get "$pkg" || true)"
    done
    ;;
  clean)
    [ -x "$SRC_DIR/xbps-src" ] || exit 0
    trap '_pnix_src_cleanup' EXIT INT TERM HUP
    _pnix_src_lock || exit 1
    SRC_CLEAN=clean _clean_workspace
    ;;
  purge)
    [ -x "$SRC_DIR/xbps-src" ] || exit 0
    trap '_pnix_src_cleanup' EXIT INT TERM HUP
    _pnix_src_lock || exit 1
    src_info_t msg.removing_xbps_src_masterdir_and_old
    _xbps_src zap || src_warn_t msg.xbps_src_zap_failed
    _xbps_src purge-distfiles || src_warn_t msg.xbps_src_purge_distfiles_failed
    _clean_hostdir_artifacts
    if [ "${1:-}" = "--binpkgs" ]; then
      src_info_t msg.removing_cached_binary_packages_in "$BINPKGS_DIR"
      rm -rf "$BINPKGS_DIR"
    fi
    rm -f "$CONF_PNIX" "$CONF_BAK"
    ;;
  conf-restore)
    if [ -f "$CONF_BAK" ]; then
      mv -f "$CONF_BAK" "$CONF_PNIX"
      src_info_t msg.restored_to_its_original_state "${CONF_PNIX}"
    elif [ -f "$CONF_PNIX" ]; then
      rm -f "$CONF_PNIX"
    fi
    ;;
  *)
    src_err_t msg.invalid_command "$cmd"
    show_help "$(basename "$0")"
    exit 1
    ;;
esac
