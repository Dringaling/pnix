#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Fail when frontend/shared code calls backend-specific package tools.
set -Eeuo pipefail

root="${PNIX_NEUTRAL_SCAN_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
status=0

check_file() {
  local file="$1" line text code
  while IFS=: read -r line text; do
    code="${text%%#*}"
    case "$code" in
      *xbps-query* | *xbps-install* | *xbps-remove* | *dpkg-query* | \
        *apt-get* | *apt-mark* | *pacman\ * | *makepkg* | *equivs-build*)
        printf '%s:%s:%s\n' "$file" "$line" "$text" >&2
        status=1
        ;;
    esac
  done < <(grep -n '' "$file" 2> /dev/null || true)
}

for dir in "$root/bin" "$root/utils"; do
  [ -d "$dir" ] || continue
  for file in "$dir"/*; do
    [ -f "$file" ] || continue
    case "$file" in
      */utils/detect.sh | *.help | *.md) continue ;;
    esac
    check_file "$file"
  done
done

exit "$status"
