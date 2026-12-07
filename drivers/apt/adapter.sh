#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# apt backend adapter functions for shared driver helpers.

# shellcheck disable=SC2034
PNIX_RECURSIVE_FLAG_GLOBS=("--autoremove*" "--auto-remove*")

[ -n "${_PNIX_ADAPTER_APT_LOADED:-}" ] && return 0
_PNIX_ADAPTER_APT_LOADED=1

backend_installed_pkg_names() {
  local name state
  while IFS=$'\t' read -r name state; do
    state="${state// /}"
    [ "$state" = "ii" ] && [ -n "$name" ] && printf '%s\n' "$name"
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
  elevate apt-get purge -y "$@"
}
