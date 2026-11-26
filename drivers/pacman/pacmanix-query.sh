#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# drivers/pacman/pacmanix-query.sh - Installed package queries for pacman.
set -Eeuo pipefail

case "${1:-}" in
  --installed)
    command -v pacman > /dev/null 2>&1 || exit 1
    pacman -Q 2> /dev/null | awk '{ print $1 "\t" $2 }'
    ;;
  --manual)
    command -v pacman > /dev/null 2>&1 || exit 1
    pacman -Qeq 2> /dev/null
    ;;
  *)
    exit 1
    ;;
esac
