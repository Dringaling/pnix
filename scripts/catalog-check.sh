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
# shellcheck source=../utils/recommend.sh
. "${PNIX_ROOT}/utils/recommend.sh"

pnix_detect_env
pnix_trap_errors

usage() {
  cat << 'HELP'
Usage: catalog-check.sh [--strict] [--distro <name>]

Validate catalog/<distro>-catalog.tsv and catalog/keyword-map.tsv files under
PNIX_PROFILES_ROOT.

Options:
  --strict         Fail when no catalog files are found.
  --distro <name>  Validate only <name>-catalog.tsv plus shared keyword/recommend TSVs.
  -h, --help       Show this help.
HELP
}

STRICT=0
DISTRO=""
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
    --distro)
      [ "$#" -ge 2 ] || {
        log_err_t msg.list_missing_value "--distro"
        exit 1
      }
      DISTRO="$2"
      shift 2
      ;;
    --distro=*)
      DISTRO="${1#*=}"
      shift
      ;;
    *)
      log_err_t msg.unknown_option "$1"
      exit 1
      ;;
  esac
done

if [ -n "$DISTRO" ]; then
  case "$DISTRO" in
    */* | *..*)
      log_err_t msg.state_distro_invalid "$DISTRO"
      exit 1
      ;;
  esac
fi

CATALOG_DIR="${PNIX_PROFILES_ROOT}/catalog"
shopt -s nullglob
if [ -n "$DISTRO" ]; then
  FILES=("${CATALOG_DIR}/${DISTRO}-catalog.tsv")
  [ -f "${FILES[0]}" ] || FILES=()
else
  FILES=("${CATALOG_DIR}"/*-catalog.tsv)
fi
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

RECOMMEND_FILE="${CATALOG_DIR}/recommend.tsv"
if [ -f "$RECOMMEND_FILE" ]; then
  rec_rows="$(pnix_recommend_rows "$RECOMMEND_FILE")" || exit 1
  rec_count=0
  if [ -n "$rec_rows" ]; then
    rec_count="$(printf '%s\n' "$rec_rows" | wc -l)"
  fi
  log_info_t msg.recommend_checked "$RECOMMEND_FILE" "$rec_count"
  if [ "$STRICT" -eq 1 ] && [ -z "$DISTRO" ]; then
    while IFS=$'\t' read -r _ _ target_kind target _ _; do
      [ -n "$target" ] || continue
      case "$target_kind" in
        package)
          found=0
          for file in "${FILES[@]}"; do
            if awk -F'\t' -v pkg="$target" '$2 == pkg { found = 1 } END { exit !found }' "$file"; then
              found=1
              break
            fi
          done
          if [ "$found" -ne 1 ]; then
            log_err_t msg.recommend_missing_target "$RECOMMEND_FILE" "$target" "$target_kind"
            exit 1
          fi
          ;;
        profile)
          if ! pnix_resolve_conf "$target" > /dev/null 2>&1; then
            log_warn_t msg.recommend_missing_target "$RECOMMEND_FILE" "$target" "$target_kind"
          fi
          ;;
      esac
    done <<< "$rec_rows"
  fi
fi
