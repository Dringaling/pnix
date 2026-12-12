#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# apt backend adapter functions for shared driver helpers.

# shellcheck disable=SC2034
PNIX_RECURSIVE_FLAG_GLOBS=("--autoremove*" "--auto-remove*")
# shellcheck disable=SC2034
PNIX_GC_DRY_ORPHAN_MSG="msg.dry_run_orphan_packages_that_apt"
# shellcheck disable=SC2034
PNIX_GC_DRY_CACHE_MSG="msg.dry_run_would_clean_the_apt"

[ -n "${_PNIX_ADAPTER_APT_LOADED:-}" ] && return 0
_PNIX_ADAPTER_APT_LOADED=1

backend_installed_pkg_names() {
  local name state
  while IFS=$'\t' read -r name state; do
    state="${state// /}"
    if [ "$state" = "ii" ] && [ -n "$name" ]; then printf '%s\n' "$name"; fi
  done < <(dpkg-query -W -f='${Package}\t${db:Status-Abbrev}\n' 2> /dev/null || true)
}

backend_manual_pkg_names() {
  apt-mark showmanual 2> /dev/null || true
}

backend_why_src_match() {
  return 1
}

backend_why_rdeps() {
  return 0
}

backend_pkg_is_installed() {
  local target="$1" p="" st=""
  while IFS=$'\t' read -r p st; do
    st="${st// /}"
    if [ "$p" = "$target" ] && [ "$st" = "ii" ]; then
      return 0
    fi
  done < <(dpkg-query -W -f='${Package}\t${db:Status-Abbrev}\n' 2> /dev/null || true)
  return 1
}

backend_remove_pkgs() {
  pnix_ui_run_plain --title "$(pnix_msg msg.ui_removing_package "$*")" -- elevate apt-get purge -y "$@"
}

backend_gc_remove_pkgs() {
  pnix_ui_run_plain --title "$(pnix_msg msg.ui_removing_package "$*")" -- elevate apt-get purge -y "$@"
}

backend_gc_list_orphans() {
  apt-get -s autoremove 2> /dev/null | awk '/^Remv /{print $2}' || true
}

backend_gc_preview_orphans() {
  backend_gc_list_orphans
}

backend_gc_clean() {
  local title
  title="$(pnix_msg msg.ui_cleaning_orphans)"
  pnix_ui_run_plain --title "$title" -- elevate apt-get autoremove --purge -y
  pnix_ui_run_plain --title "$title" -- elevate apt-get clean
}

backend_gc_src_cleanup() {
  return 0
}
