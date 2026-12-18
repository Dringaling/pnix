#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# drivers/xbps/xbpsix-query.sh - Installed package queries for xbps.
set -Eeuo pipefail

case "${1:-}" in
  --installed)
    command -v xbps-query > /dev/null 2>&1 || exit 1
    xbps-query -l 2> /dev/null | while IFS= read -r line; do
      case "$line" in
        'ii '*) ;;
        *) continue ;;
      esac
      pkgver="${line#ii }"
      pkgver="${pkgver%% *}"
      if [[ "$pkgver" =~ ^(.+)-([0-9][^-]*)$ ]]; then
        printf '%s\t%s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
      else
        printf '%s\t-\n' "$pkgver"
      fi
    done
    ;;
  --manual)
    command -v xbps-query > /dev/null 2>&1 || exit 1
    xbps-query -m 2> /dev/null | while IFS= read -r pkgver; do
      [ -n "$pkgver" ] || continue
      if [[ "$pkgver" =~ ^(.+)-([0-9][^-]*)$ ]]; then
        printf '%s\n' "${BASH_REMATCH[1]}"
      else
        printf '%s\n' "$pkgver"
      fi
    done
    ;;
  *)
    exit 1
    ;;
esac
