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
. "${PNIX_ROOT}/utils/ownership.sh"
. "${PNIX_ROOT}/utils/hook.sh"

pnix_detect_env
pnix_trap_errors
pnix_mark_backend_called "$(basename "$0" .sh)"

# shellcheck source=adapter.sh
. "${PNIX_ROOT}/drivers/${PNIX_BACKEND}/adapter.sh"

# ------------------------------------------------------------------------------
# 2. HELP
# ------------------------------------------------------------------------------
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help "$(basename "$0")"
  exit 0
fi

# ------------------------------------------------------------------------------
# 3. ARGUMENT PARSING
# ------------------------------------------------------------------------------
CONF_FILE=""
BACKEND_FLAGS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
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
      BACKEND_FLAGS+=("$1")
      shift
      ;;
    *)
      if [ -z "$CONF_FILE" ]; then
        CONF_FILE="$1"
      else
        BACKEND_FLAGS+=("$1")
      fi
      shift
      ;;
  esac
done

if [ -z "$CONF_FILE" ]; then
  log_err_t msg.no_profile_given
  exit 1
fi

if [ ! -f "$CONF_FILE" ]; then
  log_err_t msg.profile_not_found_2 "$CONF_FILE"
  exit 1
fi

# ------------------------------------------------------------------------------
# 4. TEMP DIR + TRAP
# ------------------------------------------------------------------------------
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/pnix-build-XXXXXX")"
trap pnix_hook_exit_trap EXIT
trap 'exit 130' INT TERM HUP

# ------------------------------------------------------------------------------
# 5. LOAD PROFILE
# ------------------------------------------------------------------------------
unset -f post_install 2> /dev/null || true

HOOKS=""
HOOKS_DISABLE=""
NAME=""
VERSION=""
ARCH="any"
DESC=""
DEPS=""
PRE_DEPS=""
LONG_DESC=""
MAINTAINER="pnix <pnix@localhost>"
HOMEPAGE=""
LICENSE="CC0-1.0"
CONFLICTS=""
PROVIDES=""
REPLACES=""
FORCE=""

. "$CONF_FILE"
META_ONLY=false
if [ "${PNIX_META_ONLY:-0}" = "1" ]; then
  META_ONLY=true
  FORCE="true"
  PNIX_NO_HOOKS=1
  export PNIX_NO_HOOKS
elif [ "${PNIX_FORCE:-0}" = "1" ]; then
  FORCE="true"
fi

# Hooks: --no-hooks wins over HOOKS=false; missing/empty keeps them enabled.
HOOKS_DISABLED_REASON=""
if ! pnix_hooks_setting_valid "${HOOKS:-}"; then
  log_warn_t msg.invalid_hooks_in_hooks_stay_enabled "${HOOKS}" "$CONF_FILE"
fi
if ! pnix_hooks_enabled "${HOOKS:-true}"; then
  if [ "${PNIX_NO_HOOKS:-0}" = "1" ]; then
    HOOKS_DISABLED_REASON="--no-hooks"
  else
    HOOKS_DISABLED_REASON="HOOKS=false"
  fi
  if pnix_conf_has_hooks "$CONF_FILE"; then
    log_warn_t msg.hooks_disabled_for_post_install_will "${HOOKS_DISABLED_REASON}" "${NAME:-$CONF_FILE}"
  fi
else
  # Optional hooks live next to the profile: <name>-hooks.sh.
  pnix_load_conf_hooks "$CONF_FILE" || true
fi

if [ -z "$NAME" ] || [ -z "$VERSION" ] || [ -z "$DESC" ]; then
  log_err_t msg.is_missing_name_version_or_desc "$CONF_FILE"
  exit 1
fi

if ! conf_name_is_valid "$NAME"; then
  log_err_t msg.has_an_invalid_name_use_lowercase "$CONF_FILE"
  exit 1
fi

LICENSE="${LICENSE:-CC0-1.0}"
if ! pnix_license_is_valid "$LICENSE"; then
  log_warn_t msg.invalid_spdx_license_identifier_falling_back "$LICENSE"
  LICENSE="CC0-1.0"
fi

PKG_TOKEN="$(pnix_token_ensure)" || {
  log_err_t msg.cannot_read_the_ownership_token_from "$(pnix_state_file)"
  exit 1
}
PKG_NAME="$(pnix_pkg_name "$NAME" "$PKG_TOKEN")" || {
  log_err_t msg.cannot_derive_the_package_name_for "$NAME"
  exit 1
}
# Installed version of a package, or nothing when it is not installed.
pkg_installed_version() {
  pacman -Q "$1" 2> /dev/null | awk '{print $2}'
}

# Refuse Case D: current token matches an installed package owned by another UID.
check_case_d_conflict() {
  local stage="" helper="" p=""
  if pacman -Q "$PKG_NAME" > /dev/null 2>&1 && pnix_pkg_is_other_user "$PKG_NAME"; then
    pnix_log_case_d_conflict "$NAME" "$PKG_NAME" "$PKG_TOKEN"
    exit 1
  fi
  while IFS=$'\t' read -r stage _; do
    [ -n "$stage" ] || continue
    helper="$(pnix_stage_pkg_name "$PKG_NAME" "$stage")"
    if pacman -Q "$helper" > /dev/null 2>&1 && pnix_pkg_is_other_user "$helper"; then
      pnix_log_case_d_conflict "$NAME" "$helper" "$PKG_TOKEN"
      exit 1
    fi
  done <<< "$(pnix_pre_deps_stages "${PRE_DEPS:-}")"
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    case "$p" in
      "${PKG_NAME}-r"[0-9]*)
        if pnix_pkg_is_other_user "$p"; then
          pnix_log_case_d_conflict "$NAME" "$p" "$PKG_TOKEN"
          exit 1
        fi
        ;;
    esac
  done < <(pacman -Qq 2> /dev/null || true)
}

check_case_d_conflict

DIGEST="$(pnix_profile_digest "$CONF_FILE")" || {
  log_err_t msg.cannot_compute_a_digest_for "$CONF_FILE"
  exit 1
}

update_installed() {
  log_info_t msg.updating_installed_packages
  pnix_ui_run_plain --title "$(pnix_msg msg.updating_installed_packages)" \
    -- elevate pacman -Syu --noconfirm "${BACKEND_FLAGS[@]}"
  log_info_t msg.installed_packages_updated
}

# Idempotency: skip the whole build when the profile and its helpers are
# unchanged since the last successful install (FORCE=true overrides).
if [ "$META_ONLY" != true ] && [ "${FORCE:-false}" != "true" ]; then
  RECORD="$(pnix_record_get "$PKG_NAME" || true)"
  if [ -n "$RECORD" ]; then
    rec_digest="${RECORD%% *}"
    rec_version="${RECORD#* }"
    skip=0
    if [ "$rec_digest" = "$DIGEST" ] && [ "$(pkg_installed_version "$PKG_NAME")" = "$rec_version" ]; then
      skip=1
      while IFS=$'\t' read -r stage _; do
        [ -n "$stage" ] || continue
        helper="$(pnix_stage_pkg_name "$PKG_NAME" "$stage")"
        if [ "$(pkg_installed_version "$helper")" != "$rec_version" ]; then
          skip=0
          break
        fi
      done <<< "$(pnix_pre_deps_stages "${PRE_DEPS:-}")"
    fi
    if [ "$skip" -eq 1 ]; then
      if pnix_update_requested "$NAME"; then
        update_installed
        exit 0
      fi
      log_info_t msg.profile_is_up_to_date_nothing "$NAME" "${PKG_NAME}" "${rec_version}"
      exit 0
    fi
  fi
fi

PKG_VERSION="$(pnix_build_version "$VERSION")"
PKG_FULL_VERSION="${PKG_VERSION}-1"

# Pre-hooks: a fresh install runs pre_install; an existing package runs
# pre_upgrade. FORCE reinstall at the same version keeps the reason explicit.
INSTALLED_VERSION="$(pkg_installed_version "$PKG_NAME" || true)"
HOOK_PHASE=install
HOOK_REASON=fresh
if [ -n "$INSTALLED_VERSION" ]; then
  HOOK_PHASE=upgrade
  HOOK_REASON=upgrade
  if [ "${FORCE:-false}" = "true" ]; then
    rec="$(pnix_record_get "$PKG_NAME" || true)"
    rec_version="${rec#* }"
    if [ -n "$rec" ] && [ "$INSTALLED_VERSION" = "$rec_version" ]; then
      HOOK_REASON=reinstall
    fi
  fi
fi
if [ "$META_ONLY" != true ]; then
  if [ "$HOOK_PHASE" = "upgrade" ]; then
    pnix_hook_run pre_upgrade upgrade "$HOOK_REASON"
  else
    pnix_hook_run pre_install install fresh
  fi
fi

# ------------------------------------------------------------------------------
# 6. ENSURE makepkg IS AVAILABLE
# ------------------------------------------------------------------------------
if ! command -v makepkg > /dev/null 2>&1; then
  log_info_t msg.makepkg_not_found_installing_base_devel
  pnix_ui_run_plain --title "$(pnix_msg msg.makepkg_not_found_installing_base_devel)" \
    -- elevate pacman -S --needed --noconfirm base-devel
fi

# ------------------------------------------------------------------------------
# 7. BUILD HELPERS
# ------------------------------------------------------------------------------
# Normalize a dependency string: strip comments/blank lines, collapse spaces.
normalize_deps() {
  printf '%s\n' "${1:-}" \
    | sed -e 's/#.*//' -e '/^[[:space:]]*$/d' \
    | tr '\n' ' ' \
    | tr -s ' ' \
    | sed -e 's/^ //' -e 's/ $//'
}

# Build one metapackage (PKGBUILD) and install it.
# Args: name, version, description, normalized deps.
build_and_install() {
  local pkg="$1" ver="$2" desc="$3" deps="$4" pkgrel="${5:-1}"
  local build_dir="${TMP_DIR}/build-${pkg}" pkgfile
  local meta_file="${build_dir}/${pkg}.meta"
  local owner_uid owner_user token_created installed_at
  local stage="" parent=""

  mkdir -p "$build_dir"
  owner_uid="$(pnix_current_uid)"
  owner_user="$(pnix_current_user)"
  token_created="$(pnix_token_created 2> /dev/null || true)"
  installed_at="$(pnix_iso_now)"
  if parent="$(pnix_stage_parent "$pkg" 2> /dev/null)"; then
    stage="${pkg##*-r}"
  else
    parent=""
  fi
  pnix_pkg_meta_write "$meta_file" "$pkg" "$NAME" "$PKG_TOKEN" \
    "$owner_uid" "$owner_user" "$token_created" "$installed_at" "$PNIX_DISTRO" \
    "$stage" "$parent"

  {
    echo "pkgname=${pkg}"
    echo "pkgver=${ver}"
    echo "pkgrel=${pkgrel}"
    echo "pkgdesc=\"${desc}\""
    echo "arch=('${ARCH}')"
    echo "url=\"${HOMEPAGE}\""
    echo "license=('${LICENSE}')"
    echo "packager=\"${MAINTAINER}\""
    echo "depends=(${deps})"
    # Token group is metadata only; the package name is the source of truth.
    echo "groups=('pnix-${PKG_TOKEN}')"
    [ -n "${CONFLICTS:-}" ] && echo "conflicts=(${CONFLICTS})"
    [ -n "${PROVIDES:-}" ] && echo "provides=(${PROVIDES})"
    [ -n "${REPLACES:-}" ] && echo "replaces=(${REPLACES})"
    echo "options=('!strip' '!buildenv')"
    echo "source=(\"${pkg}.meta\")"
    echo "sha256sums=('SKIP')"
    echo ""
    echo "package() {"
    echo "  install -Dm644 \"\${srcdir}/${pkg}.meta\" \"\$pkgdir/usr/share/pnix/packages/${pkg}.meta\""
    echo "}"
  } > "${build_dir}/PKGBUILD"

  log_info_t msg.building_metapackage "${pkg}" "${ver}"
  (
    cd "$build_dir"
    makepkg -f --nodeps --noconfirm > /dev/null
  )

  pkgfile="$(find "$build_dir" -maxdepth 1 -name '*.pkg.tar.*' -print -quit)"
  if [ -z "$pkgfile" ]; then
    log_err_t msg.makepkg_did_not_produce_a_package "$pkg"
    return 1
  fi

  log_info_t msg.installing_via_pacman "$pkg"
  pnix_ui_run_plain --title "$(pnix_msg msg.ui_installing_package "$pkg")" \
    -- elevate pacman -U --noconfirm "${BACKEND_FLAGS[@]}" "$pkgfile"
}

# Stage helpers installed by this run, so a later failure can undo them.
INSTALLED_STAGES_THIS_RUN=()

# Remove the stage helpers installed earlier in this run, highest stage first,
# so a failed install leaves no orphan -rN metapackage behind.
rollback_installed_stages() {
  local i helper
  [ "${#INSTALLED_STAGES_THIS_RUN[@]}" -gt 0 ] || return 0
  log_warn_t msg.rolling_back_pre_requisite_stages "${INSTALLED_STAGES_THIS_RUN[*]}"
  for ((i = ${#INSTALLED_STAGES_THIS_RUN[@]} - 1; i >= 0; i--)); do
    helper="${INSTALLED_STAGES_THIS_RUN[i]}"
    if backend_remove_pkgs "$helper"; then
      log_info_t msg.rolled_back_pre_requisite_stage "$helper"
    else
      log_warn_t msg.failed_to_roll_back_pre_requisite_stage "$helper"
    fi
  done
  INSTALLED_STAGES_THIS_RUN=()
}

# ------------------------------------------------------------------------------
# 8. INSTALL
# ------------------------------------------------------------------------------
CLEAN_DEPS="$(normalize_deps "${DEPS:-}")"

# Meta-only recovery: rebuild and reinstall only packages missing .meta,
# keeping the currently installed version, without repo sync, DEPS upgrade,
# hooks, or state digest updates.
if [ "$META_ONLY" = true ]; then
  split_pacman_ver() {
    local full="$1"
    if [[ "$full" == *-* ]]; then
      _pm_ver="${full%-*}"
      _pm_rel="${full##*-}"
    else
      _pm_ver="$full"
      _pm_rel="1"
    fi
  }
  STAGE_TABLE="$(pnix_pre_deps_stages "${PRE_DEPS:-}")"
  if [ -n "$STAGE_TABLE" ]; then
    while IFS=$'\t' read -r stage stage_deps; do
      [ -n "$stage" ] || continue
      helper="$(pnix_stage_pkg_name "$PKG_NAME" "$stage")"
      if backend_pkg_is_installed "$helper" && [ ! -f "$(pnix_pkg_meta_file "$helper")" ]; then
        helper_ver="$(pkg_installed_version "$helper" || true)"
        _pm_ver="$PKG_VERSION"
        _pm_rel="1"
        [ -n "$helper_ver" ] && split_pacman_ver "$helper_ver"
        if ! build_and_install "$helper" "$_pm_ver" \
          "Pre-requisite stage $stage for $NAME" "$(normalize_deps "$stage_deps")" "$_pm_rel"; then
          log_err_t msg.pre_requisite_stage_failed_for "$stage" "$NAME"
          exit 1
        fi
      fi
    done <<< "$STAGE_TABLE"
  fi
  if [ ! -f "$(pnix_pkg_meta_file "$PKG_NAME")" ]; then
    _pm_ver="$PKG_VERSION"
    _pm_rel="1"
    [ -n "$INSTALLED_VERSION" ] && split_pacman_ver "$INSTALLED_VERSION"
    if ! build_and_install "$PKG_NAME" "$_pm_ver" "$DESC" "$CLEAN_DEPS" "$_pm_rel"; then
      log_err_t msg.main_metapackage_install_failed_for "$PKG_NAME"
      exit 1
    fi
  fi
  exit 0
fi

# Pre-requisite stages run in order, each in its own transaction.
STAGE_TABLE="$(pnix_pre_deps_stages "${PRE_DEPS:-}")"
if [ -n "$STAGE_TABLE" ]; then
  while IFS=$'\t' read -r stage stage_deps; do
    [ -n "$stage" ] || continue
    helper="$(pnix_stage_pkg_name "$PKG_NAME" "$stage")"
    stage_preinstalled=0
    if backend_pkg_is_installed "$helper"; then
      stage_preinstalled=1
    fi
    if ! build_and_install "$helper" "$PKG_VERSION" \
      "Pre-requisite stage $stage for $NAME" "$(normalize_deps "$stage_deps")" ""; then
      log_err_t msg.pre_requisite_stage_failed_for "$stage" "$NAME"
      rollback_installed_stages
      exit 1
    fi
    if [ "$stage_preinstalled" -eq 0 ]; then
      INSTALLED_STAGES_THIS_RUN+=("$helper")
    fi
  done <<< "$STAGE_TABLE"
fi

if ! build_and_install "$PKG_NAME" "$PKG_VERSION" "$DESC" "$CLEAN_DEPS" "${LONG_DESC:-}"; then
  log_err_t msg.main_metapackage_install_failed_for "$PKG_NAME"
  rollback_installed_stages
  exit 1
fi

# ------------------------------------------------------------------------------
# 9. POST-INSTALL HOOK
# ------------------------------------------------------------------------------
if [ "$HOOK_PHASE" = "upgrade" ]; then
  if [ -n "${PNIX_OLD_PROFILE_DIR:-}" ]; then
    pnix_hook_run prune prune prune
  fi
  pnix_hook_run post_upgrade upgrade "$HOOK_REASON"
else
  pnix_hook_run post_install install fresh
fi

pnix_record_set "$PKG_NAME" "$DIGEST" "$PKG_FULL_VERSION" || log_warn_t msg.cannot_record_the_build_digest_in "$(pnix_state_file)"
log_info_t msg.profile_installed_successfully "${PKG_NAME}"
