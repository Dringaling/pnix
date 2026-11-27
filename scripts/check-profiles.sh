#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# scripts/check-profiles.sh - Validate profile directories before release/CI.
#
# Checks cached_profiles/<distro>/<name>/ and local/cached_profiles/<distro>/<name>/
# for text-only content, NAME/directory/file consistency, symlinks, and origin
# metadata. Read-only: never modifies profiles.

set -Eeuo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PNIX_ROOT="$(cd -P "${SCRIPT_DIR}/.." && pwd)"
export PNIX_ROOT

# shellcheck source=../utils/common.sh
. "${PNIX_ROOT}/utils/common.sh"

target="${1:-${PNIX_PROFILES_ROOT:-}}"
[ -n "$target" ] || {
  log_err_t msg.check_profiles_root_missing "(empty)"
  exit 1
}
[ -d "$target" ] || {
  log_err_t msg.check_profiles_root_missing "$target"
  exit 1
}

count=0
bad=0
for base in "${target}/cached_profiles" "${target}/local/cached_profiles"; do
  [ -d "$base" ] || continue
  while IFS= read -r -d '' dir; do
    if pnix_profile_validate "$dir"; then
      count=$((count + 1))
    else
      log_err_t msg.check_profiles_invalid "$dir"
      bad=1
    fi
  done < <(find "$base" -mindepth 2 -maxdepth 2 -type d -print0 | LC_ALL=C sort -z)
done

if [ "$bad" -ne 0 ]; then
  exit 1
fi
log_info_t msg.check_profiles_ok "$count"
