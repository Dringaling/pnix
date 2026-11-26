#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# drivers/apt/aptix-query.sh - Installed package queries for apt/dpkg.
set -Eeuo pipefail

case "${1:-}" in
  --installed)
    command -v dpkg-query > /dev/null 2>&1 || exit 1
    dpkg-query -W -f='${Package}\t${Version}\t${db:Status-Abbrev}\n' 2> /dev/null \
      | while IFS=$'\t' read -r package version status; do
        case "$status" in
          ii*) printf '%s\t%s\n' "$package" "$version" ;;
        esac
      done
    ;;
  --manual)
    command -v apt-mark > /dev/null 2>&1 || exit 1
    apt-mark showmanual 2> /dev/null
    ;;
  *)
    exit 1
    ;;
esac
