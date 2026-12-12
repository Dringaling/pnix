#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# xbps backend adapter functions for shared driver helpers.

# shellcheck disable=SC2034
PNIX_RECURSIVE_FLAG_GLOBS=("-R*" "--recursive*")
# shellcheck disable=SC2034
PNIX_GC_DRY_ORPHAN_MSG="msg.dry_run_current_orphan_packages_that"
# shellcheck disable=SC2034
PNIX_GC_DRY_CACHE_MSG="msg.dry_run_would_clean_the_download"

[ -n "${_PNIX_ADAPTER_XBPS_LOADED:-}" ] && return 0
_PNIX_ADAPTER_XBPS_LOADED=1

backend_installed_pkg_names() {
  local -a pkgvers=()
  mapfile -t pkgvers < <(xbps-query -l 2> /dev/null | awk '$1 == "ii" { print $2 }' || true)
  if [ ${#pkgvers[@]} -gt 0 ]; then
    xbps-uhelper getpkgname "${pkgvers[@]}" 2> /dev/null || true
  fi
}

backend_manual_pkg_names() {
  local -a pkgvers=()
  mapfile -t pkgvers < <(xbps-query -m 2> /dev/null || true)
  if [ ${#pkgvers[@]} -gt 0 ]; then
    xbps-uhelper getpkgname "${pkgvers[@]}" 2> /dev/null || true
  fi
}

backend_why_src_match() {
  local target="$1"
  local src_deps="${2:-}"
  [ -n "$src_deps" ] || return 1
  if printf '%s\n' "$src_deps" \
    | sed -e 's/#.*//' \
    | grep -Eq "(^|[[:space:]])${target}([[:space:]]|$)"; then
    printf 'xbps-src (%s)\n' "$(pnix_src_record_get "$target" 2> /dev/null | awk '{print $1}' || true)"
    return 0
  fi
  return 1
}

backend_why_rdeps() {
  local target="$1"
  local -a rdep_pkgvers=()
  mapfile -t rdep_pkgvers < <(xbps-query -X "$target" 2> /dev/null || true)
  if [ ${#rdep_pkgvers[@]} -gt 0 ]; then
    xbps-uhelper getpkgname "${rdep_pkgvers[@]}" 2> /dev/null || true
  fi
}

backend_pkg_is_installed() {
  xbps-query "$1" > /dev/null 2>&1
}

backend_remove_pkgs() {
  pnix_ui_run_plain --title "$(pnix_msg msg.ui_removing_package "$*")" -- elevate xbps-remove -y "$@"
}

backend_gc_remove_pkgs() {
  pnix_ui_run_plain --title "$(pnix_msg msg.ui_removing_package "$*")" -- elevate xbps-remove -y "$@"
}

backend_gc_list_orphans() {
  xbps-query -oO 2> /dev/null || true
}

backend_gc_preview_orphans() {
  xbps-remove -oOn 2> /dev/null | sed 's/ (orphan)$//' || true
}

backend_gc_clean() {
  pnix_ui_run_plain --title "$(pnix_msg msg.ui_cleaning_orphans)" -- elevate xbps-remove -yoO
}

backend_gc_src_cleanup() {
  local src_dir do_clean=false do_purge=false
  src_dir="$(pnix_setting PNIX_SRC_DIR "$HOME/void-packages")"
  if [ -x "${src_dir}/xbps-src" ]; then
    if [ "$DRY_RUN" = true ]; then
      pnix_msg msg.3_3_workspace_xbps_src "${src_dir}" "$(du -sh "$src_dir" 2> /dev/null | awk '{print $1}')"
      pnix_msg msg.dry_run_prompt_default_no_clean
      pnix_msg msg.dry_run_prompt_default_no_remove
    else
      if pnix_gc_confirm "$(pnix_msg msg.ui_gc_clean_src "$src_dir")"; then
        do_clean=true
      fi
      if pnix_gc_confirm "$(pnix_msg msg.ui_gc_purge_src "$src_dir")"; then
        do_purge=true
      fi
      if [ "$do_purge" = true ]; then
        "${PNIX_ROOT}/drivers/xbps/xbpsix-src.sh" purge --binpkgs || log_warn_t msg.xbps_src_purge_failed
      elif [ "$do_clean" = true ]; then
        "${PNIX_ROOT}/drivers/xbps/xbpsix-src.sh" clean || log_warn_t msg.xbps_src_clean_failed
      else
        pnix_msg msg.skipping_xbps_src_workspace_cleanup
      fi
    fi
  else
    pnix_msg msg.no_xbps_src_at_skipping_workspace "${src_dir}"
  fi
}
