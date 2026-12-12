#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pacman backend adapter functions for shared driver helpers.

# shellcheck disable=SC2034
PNIX_RECURSIVE_FLAG_GLOBS=("-s" "-[!-]*s*" "--recursive*")
# shellcheck disable=SC2034
PNIX_GC_DRY_ORPHAN_MSG="msg.dry_run_orphan_packages_that_pacman"
# shellcheck disable=SC2034
PNIX_GC_DRY_CACHE_MSG="msg.dry_run_would_clean_the_pacman"

[ -n "${_PNIX_ADAPTER_PACMAN_LOADED:-}" ] && return 0
_PNIX_ADAPTER_PACMAN_LOADED=1

backend_installed_pkg_names() {
  pacman -Qq 2> /dev/null || true
}

backend_manual_pkg_names() {
  pacman -Qeq 2> /dev/null || true
}

backend_why_src_match() {
  return 1
}

backend_why_rdeps() {
  return 0
}

backend_pkg_is_installed() {
  pacman -Q "$1" > /dev/null 2>&1
}

backend_remove_pkgs() {
  pnix_ui_run_plain --title "$(pnix_msg msg.ui_removing_package "$*")" -- elevate pacman -Rn --noconfirm "$@"
}

backend_gc_remove_pkgs() {
  pnix_ui_run_plain --title "$(pnix_msg msg.ui_removing_package "$*")" -- elevate pacman -Rns --noconfirm "$@"
}

backend_gc_list_orphans() {
  pacman -Qdtq 2> /dev/null || true
}

backend_gc_preview_orphans() {
  backend_gc_list_orphans
}

backend_gc_clean() {
  local -a orphans=()
  local title
  title="$(pnix_msg msg.ui_cleaning_orphans)"
  mapfile -t orphans < <(pacman -Qdtq 2> /dev/null || true)
  if [ ${#orphans[@]} -gt 0 ]; then
    pnix_ui_run_plain --title "$title" -- elevate pacman -Rns --noconfirm "${orphans[@]}"
  fi
  pnix_ui_run_plain --title "$title" -- elevate pacman -Sc --noconfirm
}

backend_gc_src_cleanup() {
  return 0
}
