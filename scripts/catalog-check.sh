#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# scripts/catalog-check.sh - Validate pnix catalog data files.
set -Eeuo pipefail

SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
  DIR="$(cd -P "$(dirname "$SOURCE")" > /dev/null 2>&1 && pwd)"
  SOURCE="$(readlink "$SOURCE")"
  [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
PNIX_ROOT="$(cd -P "$(dirname "$SOURCE")/.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

# shellcheck source=../utils/detect.sh
. "${PNIX_ROOT}/utils/detect.sh"
# shellcheck source=../utils/common.sh
. "${PNIX_ROOT}/utils/common.sh"
# shellcheck source=../utils/catalog.sh
. "${PNIX_ROOT}/utils/catalog.sh"
# shellcheck source=../utils/keyword.sh
. "${PNIX_ROOT}/utils/keyword.sh"

pnix_detect_env
pnix_trap_errors

usage() {
  cat << 'HELP'
Usage: catalog-check.sh [--strict]

Validate catalog/<distro>-catalog.tsv and catalog/keyword-map.tsv files under
PNIX_PROFILES_ROOT.

Options:
  --strict   Fail when no catalog files are found.
  -h, --help Show this help.
HELP
}

STRICT=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help)
      usage
      exit 0
      ;;
    --strict)
      STRICT=1
      shift
      ;;
    *)
      log_err_t msg.unknown_option "$1"
      exit 1
      ;;
  esac
done

CATALOG_DIR="${PNIX_PROFILES_ROOT}/catalog"
shopt -s nullglob
FILES=("${CATALOG_DIR}"/*-catalog.tsv)
shopt -u nullglob

if [ ${#FILES[@]} -eq 0 ]; then
  log_warn_t msg.catalog_no_files "$CATALOG_DIR"
  [ "$STRICT" -eq 1 ] && exit 1
fi

for file in "${FILES[@]}"; do
  rows="$(pnix_catalog_rows "$file")" || exit 1
  count=0
  if [ -n "$rows" ]; then
    count="$(printf '%s\n' "$rows" | wc -l)"
  fi
  dup_line="$(awk -F'\t' '
    /^[[:space:]]*#/ { next }
    NF == 0 { next }
    {
      if (seen[$2]++) {
        print NR ":" $2
        exit
      }
    }
  ' "$file")"
  if [ -n "$dup_line" ]; then
    log_err_t msg.catalog_duplicate_package "$file" "${dup_line%%:*}" "${dup_line#*:}"
    exit 1
  fi
  log_info_t msg.catalog_checked "$file" "$count"
done

MAP_FILE="${CATALOG_DIR}/keyword-map.tsv"
if [ -f "$MAP_FILE" ]; then
  map_rows="$(pnix_keyword_map_rows "$MAP_FILE")" || exit 1
  map_count=0
  if [ -n "$map_rows" ]; then
    map_count="$(printf '%s\n' "$map_rows" | wc -l)"
  fi
  log_info_t msg.keyword_checked "$MAP_FILE" "$map_count"
fi
