#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# xbps backend adapter functions for shared driver helpers.

# shellcheck disable=SC2034
PNIX_RECURSIVE_FLAG_GLOBS=("-R*" "--recursive*")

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
  elevate xbps-remove -y "$@"
}
