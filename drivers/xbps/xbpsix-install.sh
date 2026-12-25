#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# PNIX_EXTRA_HELP: xbpsix-src xbpsix-vup
set -Eeuo pipefail

# ------------------------------------------------------------------------------
# 1. LOCATE PROJECT ROOT & LOAD LIBRARIES
# ------------------------------------------------------------------------------
PNIX_ROOT="$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

. "${PNIX_ROOT}/utils/detect.sh"
. "${PNIX_ROOT}/utils/common.sh"
. "${PNIX_ROOT}/utils/ownership.sh"
. "${PNIX_ROOT}/utils/hook.sh"

pnix_detect_env
pnix_trap_errors

# shellcheck source=adapter.sh
. "${PNIX_ROOT}/drivers/${PNIX_BACKEND}/adapter.sh"

# ------------------------------------------------------------------------------
# 2. ARGUMENT PARSING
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
      # Unknown flags are forwarded to xbps-install.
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
ARCH="noarch"
DESC=""
DEPS=""
PRE_DEPS=""
REPOS=""
TAGS="pnix"
LONG_DESC=""
MAINTAINER=""
HOMEPAGE=""
LICENSE="CC0-1.0"
CONFLICTS=""
PROVIDES=""
REPLACES=""
BUILT_WITH="pnix"
COMPRESSION="zstd"
FORCE=""
SRC_DEPS=""
SRC_ALLOW_RESTRICTED=""
SRC_KEEP_BINPKGS=""
SRC_CLEAN=""
VUP_DEPS=""
VUP_MODE=""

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

SRC_ALLOW_RESTRICTED="${SRC_ALLOW_RESTRICTED:-$(pnix_setting PNIX_SRC_ALLOW_RESTRICTED true)}"
SRC_KEEP_BINPKGS="${SRC_KEEP_BINPKGS:-$(pnix_setting PNIX_SRC_KEEP_BINPKGS true)}"
SRC_CLEAN="${SRC_CLEAN:-$(pnix_setting PNIX_SRC_CLEAN clean)}"
SRC_LIST="$(pnix_src_deps_list "${SRC_DEPS:-}")" || exit 1
VUP_MODE="${VUP_MODE:-$(pnix_setting PNIX_VUP_MODE prebuilt)}"
VUP_BINPKGS_DIR="$(pnix_setting PNIX_VUP_BINPKGS_DIR "${XDG_CACHE_HOME:-$HOME/.cache}/pnix/vup-binpkgs")"
VUP_BINPKGS_DIR="${VUP_BINPKGS_DIR%/}"
VUP_LIST="$(pnix_vup_deps_list "${VUP_DEPS:-}")" || exit 1

PNIX_VUP_AUTO_DEPS_FILE=""
_vup_cleanup_auto_deps_file() {
  local rc=$?
  if [ -n "${PNIX_VUP_AUTO_DEPS_FILE:-}" ]; then
    rm -f -- "$PNIX_VUP_AUTO_DEPS_FILE" 2> /dev/null || true
    PNIX_VUP_AUTO_DEPS_FILE=""
  fi
  return "$rc"
}

_vup_chain_exit_trap() {
  local existing="" cmd=""
  existing="$(trap -p EXIT 2> /dev/null || true)"
  if [ -n "$existing" ]; then
    cmd="${existing#trap -- \'}"
    cmd="${cmd%\' EXIT}"
    cmd="${cmd//\'\\\'\'/\'}"
    case "$cmd" in
      *_vup_cleanup_auto_deps_file*) return 0 ;;
    esac
    # shellcheck disable=SC2064
    trap "_vup_cleanup_auto_deps_file; ${cmd}" EXIT
  else
    trap '_vup_cleanup_auto_deps_file' EXIT
  fi
}

if [ -n "$VUP_LIST" ]; then
  PNIX_VUP_AUTO_DEPS_FILE="$(mktemp "${TMPDIR:-/tmp}/pnix-vup-auto-deps.XXXXXX")"
  export PNIX_VUP_AUTO_DEPS_FILE
  _vup_chain_exit_trap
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
# Installed version (<version>_<rev>) of a package, or nothing when absent.
# xbps-query -p pkgver prints "<pkg>-<version>_<rev>" while records keep only
# "<version>_<rev>", so the package-name prefix is stripped here.
pkg_installed_version() {
  local raw
  raw="$(xbps-query -p pkgver "$1" 2> /dev/null)" || return 1
  [ -n "$raw" ] || return 0
  printf '%s\n' "${raw#"$1"-}"
}

# Refuse Case D: current token matches an installed package owned by another UID.
check_case_d_conflict() {
  local pkg_ver="" p=""
  if xbps-query "$PKG_NAME" > /dev/null 2>&1 && pnix_pkg_is_other_user "$PKG_NAME"; then
    pnix_log_case_d_conflict "$NAME" "$PKG_NAME" "$PKG_TOKEN"
    exit 1
  fi
  while IFS= read -r pkg_ver; do
    [ -n "$pkg_ver" ] || continue
    p="$(xbps-uhelper getpkgname "$pkg_ver" 2> /dev/null || echo "${pkg_ver%%-[0-9]*}")"
    case "$p" in
      "${PKG_NAME}-r"[0-9]*)
        if pnix_pkg_is_other_user "$p"; then
          pnix_log_case_d_conflict "$NAME" "$p" "$PKG_TOKEN"
          exit 1
        fi
        ;;
    esac
  done < <(xbps-query -l 2> /dev/null | awk '$1 == "ii" { print $2 }' || true)
}

check_case_d_conflict

# True when the installed package is flagged as an automatic dependency.
pkg_is_automatic() {
  [ "$(xbps-query -p automatic-install "$1" 2> /dev/null || true)" = "yes" ]
}

# Source-built packages are dependencies of the metapackage, not manual
# installs: xbps-install marks explicitly named packages as manual, so pnix
# flips the ones it built back to automatic. Only the build pnix recorded is
# pnix's to manage; packages the user installed keep their mode.
mark_src_dependencies() {
  local spkg rec rec_ver spkg_ver
  local -a auto=()
  [ -n "$SRC_LIST" ] || return 0
  while IFS= read -r spkg; do
    [ -n "$spkg" ] || continue
    rec="$(pnix_src_record_get "$spkg" || true)"
    rec_ver="${rec%% *}"
    [ -n "$rec_ver" ] || continue
    spkg_ver="$(pkg_installed_version "$spkg" || true)"
    [ "$spkg_ver" = "$rec_ver" ] || continue
    pkg_is_automatic "$spkg" && continue
    auto+=("$spkg")
  done <<< "$SRC_LIST"
  [ "${#auto[@]}" -gt 0 ] || return 0
  log_info_t msg.marking_source_packages_as_dependencies "${auto[*]}"
  pnix_ui_run_plain --title "$(pnix_msg msg.marking_source_packages_as_dependencies "${auto[*]}")" \
    -- elevate xbps-pkgdb -m auto "${auto[@]}" \
    || log_warn_t msg.cannot_mark_source_packages_as_dependencies "${auto[*]}"
}

# VUP packages prepared by pnix are dependencies of the metapackage, not manual
# installs. Only packages recorded in state by pnix are flipped to automatic;
# packages the user installed manually beforehand keep their mode. New runtime
# dependencies installed by vuru (and any pending from a prior failed run) are
# also flipped in the same single sudo call when they have a real parent.
mark_vup_dependencies() {
  local vpkg rec rec_ver vpkg_ver dep rdeps state_dir pfile mark_ok=1
  local -a auto=() pending_files=() cand_sources=()
  local -A seen=()
  [ -n "$VUP_LIST" ] || return 0

  state_dir="$(pnix_state_distro_dir 2> /dev/null || true)"

  while IFS= read -r vpkg; do
    [ -n "$vpkg" ] || continue
    if [ -n "$state_dir" ]; then
      pfile="${state_dir}/staging/vup-pending-${vpkg}.list"
      [ -f "$pfile" ] && pending_files+=("$pfile")
    fi
    rec="$(pnix_vup_record_get "$vpkg" || true)"
    rec_ver="${rec%% *}"
    [ -n "$rec_ver" ] || continue
    vpkg_ver="$(pkg_installed_version "$vpkg" || true)"
    [ -n "$vpkg_ver" ] && [ "$vpkg_ver" = "$rec_ver" ] || continue
    pkg_is_automatic "$vpkg" && continue
    if [ -z "${seen[$vpkg]:-}" ]; then
      seen["$vpkg"]=1
      auto+=("$vpkg")
    fi
  done <<< "$VUP_LIST"

  if [ -n "${PNIX_VUP_AUTO_DEPS_FILE:-}" ] && [ -f "$PNIX_VUP_AUTO_DEPS_FILE" ]; then
    cand_sources+=("$PNIX_VUP_AUTO_DEPS_FILE")
  fi
  if [ "${#pending_files[@]}" -gt 0 ]; then
    cand_sources+=("${pending_files[@]}")
  fi

  if [ "${#cand_sources[@]}" -gt 0 ]; then
    while IFS= read -r dep; do
      [ -n "$dep" ] || continue
      [ -z "${seen[$dep]:-}" ] || continue
      rdeps="$(xbps-query -X "$dep" 2> /dev/null || true)"
      [ -n "$rdeps" ] || continue
      pkg_is_automatic "$dep" && continue
      seen["$dep"]=1
      auto+=("$dep")
    done < <(cat "${cand_sources[@]}" 2> /dev/null | awk 'NF' | LC_ALL=C sort -u)
  fi

  if [ "${#auto[@]}" -gt 0 ]; then
    log_info_t msg.vup_marking_packages_as_dependencies "${auto[*]}"
    if ! pnix_ui_run_plain --title "$(pnix_msg msg.vup_marking_packages_as_dependencies "${auto[*]}")" \
      -- elevate xbps-pkgdb -m auto "${auto[@]}"; then
      log_warn_t msg.vup_cannot_mark_packages_as_dependencies "${auto[*]}"
      mark_ok=0
    fi
  fi

  if [ "$mark_ok" -eq 1 ] && [ "${#pending_files[@]}" -gt 0 ]; then
    rm -f -- "${pending_files[@]}" 2> /dev/null || true
  fi
}

DIGEST="$(pnix_profile_digest "$CONF_FILE")" || {
  log_err_t msg.cannot_compute_a_digest_for "$CONF_FILE"
  exit 1
}

# Normalize REPOS: strip comments/blank lines, optional xbps.d `repository=`
# prefix, and trailing slashes (preserving bare `/`), printing one repo per line.
normalize_repos() {
  printf '%s\n' "${1:-}" \
    | sed -e 's/#.*//' -e '/^[[:space:]]*$/d' \
    | awk '{
        for (i = 1; i <= NF; i++) {
          r = $i
          sub(/^repository=/, "", r)
          while (length(r) > 1 && substr(r, length(r), 1) == "/") {
            r = substr(r, 1, length(r) - 1)
          }
          if (length(r) > 0) {
            print r
          }
        }
      }'
}

UPDATE_REPO_ARGS=()
if [ -n "${REPOS:-}" ]; then
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    UPDATE_REPO_ARGS+=("--repository=$r")
  done <<< "$(normalize_repos "${REPOS:-}")"
fi

xbps_has_update_flag() {
  local arg
  for arg in "$@"; do
    case "$arg" in
      --update) return 0 ;;
      -[!-]*) [[ "$arg" == *u* ]] && return 0 ;;
    esac
  done
  return 1
}

xbps_update_requested() {
  if [ -z "${PNIX_UPDATE:-}" ] && xbps_has_update_flag "${BACKEND_FLAGS[@]}"; then
    return 0
  fi
  pnix_update_requested "$NAME"
}

update_installed() {
  log_info_t msg.updating_installed_packages
  pnix_ui_run_plain --title "$(pnix_msg msg.updating_installed_packages)" \
    -- elevate xbps-install -Suy "${UPDATE_REPO_ARGS[@]}" "${BACKEND_FLAGS[@]}"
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
      if [ "$skip" -eq 1 ] && [ -n "$SRC_LIST" ]; then
        while IFS= read -r spkg; do
          [ -n "$spkg" ] || continue
          srec="$(pnix_src_record_get "$spkg" || true)"
          sver="${srec%% *}"
          if [ -z "$srec" ] || [ "$(pkg_installed_version "$spkg")" != "$sver" ]; then
            skip=0
            break
          fi
        done <<< "$SRC_LIST"
      fi
    fi
    if [ "$skip" -eq 1 ]; then
      mark_src_dependencies
      mark_vup_dependencies
      if xbps_update_requested; then
        update_installed
        if [ -n "$SRC_LIST" ]; then
          export SRC_ALLOW_RESTRICTED SRC_KEEP_BINPKGS SRC_CLEAN
          mapfile -t SRC_PKGS <<< "$SRC_LIST"
          log_info_t msg.building_source_package_s "$(printf '%s ' "${SRC_PKGS[@]}")"
          "${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-src.sh" run "${SRC_PKGS[@]}" || {
            log_err_t msg.source_build_failed_for "$NAME"
            exit 1
          }
          mark_src_dependencies
        fi
        if [ -n "$VUP_LIST" ]; then
          export VUP_MODE
          mapfile -t VUP_PKGS <<< "$VUP_LIST"
          log_info_t msg.vup_updating_packages "$(printf '%s ' "${VUP_PKGS[@]}")"
          "${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-vup.sh" update "${VUP_PKGS[@]}" || {
            log_err_t msg.vup_update_failed_for "$NAME"
            exit 1
          }
          pnix_ui_run_plain --title "$(pnix_msg msg.updating_installed_packages)" \
            -- elevate xbps-install -Suy "--repository=$VUP_BINPKGS_DIR" "${BACKEND_FLAGS[@]}"
          mark_vup_dependencies
        fi
        exit 0
      fi
      log_info_t msg.profile_is_up_to_date_nothing "$NAME" "${PKG_NAME}" "${rec_version}"
      exit 0
    fi
  fi
fi

PKG_VERSION="$(pnix_build_version "$VERSION")_$(pnix_version_rev "$VERSION")"
# Token tag is metadata only; the package name is the source of truth.
TAGS="${TAGS:+$TAGS }pnix-${PKG_TOKEN}"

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

# Test hook: simulate a backend failure.
if [ "${MOCK_BACKEND_FAIL:-0}" = "1" ]; then
  log_err_t msg.simulated_backend_failure_mock_backend_fail
  exit 1
fi

# ------------------------------------------------------------------------------
# 6. BUILD HELPERS
# ------------------------------------------------------------------------------

# Normalize a dependency string: strip comments/blank lines and append >=0 when
# no operator is given. Used for DEPS and for every PRE_DEPS stage.
normalize_deps() {
  printf '%s\n' "${1:-}" \
    | sed -e 's/#.*//' -e '/^[[:space:]]*$/d' \
    | awk '{
        for (i=1; i<=NF; i++) {
          if ($i !~ /[<>=~]/ && $i !~ /-[0-9]/) {
            $i = $i ">=0"
          }
          printf "%s ", $i
        }
      }'
}

# Build one metapackage into the local repository and install it.
# Args: name, version, description, normalized deps, long description.
diagnose_xbps_install_failure() {
  local rc="$1" err_log="$2"
  [ -f "$err_log" ] || return 0
  if [ "$rc" -ne 19 ] \
    && ! grep -qE '(^MISSING:|Transaction aborted due to unresolved dependencies)' "$err_log"; then
    return 0
  fi
  local -a missing_pkgs=()
  mapfile -t missing_pkgs < <(awk '
    /^MISSING:/ {
      pkg = $2
      sub(/[<>=].*$/, "", pkg)
      if (pkg != "" && !seen[pkg]++) print pkg
    }
  ' "$err_log")
  if [ "${#missing_pkgs[@]}" -eq 0 ]; then
    log_info_t msg.xbps_missing_deps_hint
    return 0
  fi
  local missing_csv
  missing_csv="$(
    IFS=,
    printf '%s' "${missing_pkgs[*]}"
  )"
  log_err_t msg.xbps_missing_deps "$missing_csv"
  local core_bin="" matched_any=0 pkg qout src qname _q3 _q4 _q5 repo_id repo_url
  if [ -n "${PNIX_CORE_BIN:-}" ] && [ -x "$PNIX_CORE_BIN" ]; then
    core_bin="$PNIX_CORE_BIN"
  elif declare -F pnix_core_bin > /dev/null 2>&1; then
    core_bin="$(pnix_core_bin 2> /dev/null || true)"
  elif [ -n "${PNIX_ROOT:-}" ] && [ -x "${PNIX_ROOT}/libexec/pnix-core" ]; then
    core_bin="${PNIX_ROOT}/libexec/pnix-core"
  fi
  if [ -n "$core_bin" ] && [ -x "$core_bin" ]; then
    for pkg in "${missing_pkgs[@]}"; do
      qout="$("$core_bin" query --distro "${PNIX_DISTRO:-void}" --scope community --format tsv --query "$pkg" 2> /dev/null || true)"
      while IFS=$'\t' read -r src qname _q3 _q4 _q5 repo_id _; do
        [ "$src" = "community" ] && [ "$qname" = "$pkg" ] || continue
        repo_url="$("$core_bin" field --distro "${PNIX_DISTRO:-void}" --id "community:${pkg}:${repo_id}" repo_url 2> /dev/null || true)"
        log_info_t msg.xbps_missing_dep_community_hint "$pkg" "${repo_id:--}" "${repo_url:--}" "${repo_id:--}"
        matched_any=1
      done <<< "$qout"
    done
  fi
  if [ "$matched_any" -eq 0 ]; then
    log_info_t msg.xbps_missing_deps_hint
  fi
}

run_xbps_install_with_diag() {
  local title="$1"
  shift
  local err_log="${TMP_DIR}/xbps-install.err" rc=0
  : > "$err_log"
  set +e
  pnix_ui_run_plain --title "$title" -- elevate xbps-install "$@" 2>&1 | tee "$err_log"
  rc="${PIPESTATUS[0]}"
  set -e
  if [ "$rc" -ne 0 ]; then
    diagnose_xbps_install_failure "$rc" "$err_log"
    return "$rc"
  fi
  return 0
}

build_and_install() {
  local pkg="$1" ver="$2" desc="$3" deps="$4" long_desc="$5"
  local pkg_destdir meta_dest owner_uid owner_user token_created installed_at
  local stage="" parent=""
  local args=()

  pkg_destdir="${TMP_DIR}/destdir-${pkg}"
  rm -rf "$pkg_destdir"
  mkdir -p "$pkg_destdir"

  owner_uid="$(pnix_current_uid)"
  owner_user="$(pnix_current_user)"
  token_created="$(pnix_token_created 2> /dev/null || true)"
  installed_at="$(pnix_iso_now)"
  if parent="$(pnix_stage_parent "$pkg" 2> /dev/null)"; then
    stage="${pkg##*-r}"
  else
    parent=""
  fi
  meta_dest="${pkg_destdir}/usr/share/pnix/packages/${pkg}.meta"
  pnix_pkg_meta_write "$meta_dest" "$pkg" "$NAME" "$PKG_TOKEN" \
    "$owner_uid" "$owner_user" "$token_created" "$installed_at" "$PNIX_DISTRO" \
    "$stage" "$parent"

  args+=("-A" "$ARCH")
  args+=("-n" "${pkg}-${ver}")
  args+=("-s" "$desc")
  args+=("--compression" "$COMPRESSION")
  [ -n "$deps" ] && args+=("-D" "$deps")
  [ -n "${TAGS:-}" ] && args+=("-t" "$TAGS")
  [ -n "$long_desc" ] && args+=("-S" "$long_desc")
  [ -n "${MAINTAINER:-}" ] && args+=("-m" "$MAINTAINER")
  [ -n "${HOMEPAGE:-}" ] && args+=("-H" "$HOMEPAGE")
  [ -n "${LICENSE:-}" ] && args+=("-l" "$LICENSE")
  [ -n "${CONFLICTS:-}" ] && args+=("-C" "$CONFLICTS")
  [ -n "${PROVIDES:-}" ] && args+=("-P" "$PROVIDES")
  [ -n "${REPLACES:-}" ] && args+=("-R" "$REPLACES")
  [ -n "${BUILT_WITH:-}" ] && args+=("-B" "$BUILT_WITH")

  log_info_t msg.building_metapackage "${pkg}" "${ver}"
  (
    cd "$TMP_DIR"
    xbps-create "${args[@]}" "$pkg_destdir"
    log_info_t msg.indexing_local_repository
    xbps-rindex -a ./*.xbps
  )
  log_info_t msg.installing_via_xbps_install "$pkg"
  if [ "$META_ONLY" = true ]; then
    run_xbps_install_with_diag "$(pnix_msg msg.ui_installing_package "$pkg")" \
      -y -f "--repository=$TMP_DIR" "$pkg"
  else
    run_xbps_install_with_diag "$(pnix_msg msg.ui_installing_package "$pkg")" \
      -Suy "${INSTALL_ARGS[@]}" "${REPO_ARGS[@]}" "${BACKEND_FLAGS[@]}" "$pkg"
  fi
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
# 7. INSTALL
# ------------------------------------------------------------------------------
REPO_ARGS=("--repository=$TMP_DIR" "${UPDATE_REPO_ARGS[@]}")

INSTALL_ARGS=()
if [ "${FORCE:-false}" = "true" ]; then
  INSTALL_ARGS+=("-f")
fi

CLEAN_DEPS="$(normalize_deps "${DEPS:-}")"

# Meta-only recovery: rebuild and reinstall only packages missing .meta,
# keeping the currently installed version, without repo sync, DEPS upgrade,
# src/vup builds, hooks, or state digest updates.
if [ "$META_ONLY" = true ]; then
  STAGE_TABLE="$(pnix_pre_deps_stages "${PRE_DEPS:-}")"
  if [ -n "$STAGE_TABLE" ]; then
    while IFS=$'\t' read -r stage stage_deps <&3; do
      [ -n "$stage" ] || continue
      helper="$(pnix_stage_pkg_name "$PKG_NAME" "$stage")"
      if backend_pkg_is_installed "$helper" && [ ! -f "$(pnix_pkg_meta_file "$helper")" ]; then
        helper_ver="$(pkg_installed_version "$helper" || true)"
        if ! build_and_install "$helper" "${helper_ver:-$PKG_VERSION}" \
          "Pre-requisite stage $stage for $NAME" "$(normalize_deps "$stage_deps")" ""; then
          log_err_t msg.pre_requisite_stage_failed_for "$stage" "$NAME"
          exit 1
        fi
      fi
    done 3<<< "$STAGE_TABLE"
  fi
  if [ ! -f "$(pnix_pkg_meta_file "$PKG_NAME")" ]; then
    if ! build_and_install "$PKG_NAME" "${INSTALLED_VERSION:-$PKG_VERSION}" "$DESC" "$CLEAN_DEPS" "${LONG_DESC:-}"; then
      log_err_t msg.main_metapackage_install_failed_for "$PKG_NAME"
      exit 1
    fi
  fi
  exit 0
fi

# Pre-requisite stages run in order, each in its own transaction, so a stage can
# add repositories or tooling that later stages (and the profile) need.
STAGE_TABLE="$(pnix_pre_deps_stages "${PRE_DEPS:-}")"
if [ -n "$STAGE_TABLE" ]; then
  while IFS=$'\t' read -r stage stage_deps <&3; do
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
  done 3<<< "$STAGE_TABLE"
fi

if [ -n "$SRC_LIST" ]; then
  export SRC_ALLOW_RESTRICTED SRC_KEEP_BINPKGS SRC_CLEAN
  mapfile -t SRC_PKGS <<< "$SRC_LIST"
  log_info_t msg.building_source_package_s "$(printf '%s ' "${SRC_PKGS[@]}")"
  "${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-src.sh" run "${SRC_PKGS[@]}" || {
    log_err_t msg.source_build_failed_for "$NAME"
    rollback_installed_stages
    exit 1
  }
  # The source packages are now real dependencies of the metapackage.
  while IFS= read -r spkg; do
    [ -n "$spkg" ] || continue
    case " $CLEAN_DEPS " in
      *" ${spkg}>=0 "*) ;;
      *) CLEAN_DEPS="${CLEAN_DEPS}${spkg}>=0 " ;;
    esac
  done <<< "$SRC_LIST"
fi

if [ -n "$VUP_LIST" ]; then
  export VUP_MODE
  mapfile -t VUP_PKGS <<< "$VUP_LIST"
  log_info_t msg.vup_preparing_packages "$(printf '%s ' "${VUP_PKGS[@]}")"
  "${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-vup.sh" run "${VUP_PKGS[@]}" || {
    log_err_t msg.vup_prepare_failed_for "$NAME"
    rollback_installed_stages
    exit 1
  }
  REPO_ARGS+=("--repository=$VUP_BINPKGS_DIR")
  # The VUP packages are now real dependencies of the metapackage.
  while IFS= read -r vpkg; do
    [ -n "$vpkg" ] || continue
    case " $CLEAN_DEPS " in
      *" ${vpkg}>=0 "*) ;;
      *) CLEAN_DEPS="${CLEAN_DEPS}${vpkg}>=0 " ;;
    esac
  done <<< "$VUP_LIST"
fi

if ! build_and_install "$PKG_NAME" "$PKG_VERSION" "$DESC" "$CLEAN_DEPS" "${LONG_DESC:-}"; then
  log_err_t msg.main_metapackage_install_failed_for "$PKG_NAME"
  rollback_installed_stages
  exit 1
fi
mark_src_dependencies
mark_vup_dependencies

# ------------------------------------------------------------------------------
# 8. POST-INSTALL HOOK
# ------------------------------------------------------------------------------
if [ "$HOOK_PHASE" = "upgrade" ]; then
  if [ -n "${PNIX_OLD_PROFILE_DIR:-}" ]; then
    pnix_hook_run prune prune prune
  fi
  pnix_hook_run post_upgrade upgrade "$HOOK_REASON"
else
  pnix_hook_run post_install install fresh
fi

pnix_record_set "$PKG_NAME" "$DIGEST" "$PKG_VERSION" || log_warn_t msg.cannot_record_the_build_digest_in "$(pnix_state_file)"
log_info_t msg.profile_installed_successfully "${PKG_NAME}"
