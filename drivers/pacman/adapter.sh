#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pacman backend adapter functions for shared driver helpers.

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
