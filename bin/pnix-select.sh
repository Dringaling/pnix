#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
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
# shellcheck source=../utils/list.sh
. "${PNIX_ROOT}/utils/list.sh"
# shellcheck source=../utils/catalog.sh
. "${PNIX_ROOT}/utils/catalog.sh"
# shellcheck source=../utils/keyword.sh
. "${PNIX_ROOT}/utils/keyword.sh"
# shellcheck source=../utils/profile.sh
. "${PNIX_ROOT}/utils/profile.sh"
# shellcheck source=../utils/search.sh
. "${PNIX_ROOT}/utils/search.sh"
# shellcheck source=../utils/actions.sh
. "${PNIX_ROOT}/utils/actions.sh"

pnix_detect_env
pnix_trap_errors
pnix_header_show "$@"
pnix_self_update_autocheck "$@"

SRC_FILTER="all"
NO_INSTALL=0
ASSUME_YES=0
PLAIN=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    --source)
      SRC_FILTER="${2:-}"
      shift 2
      ;;
    --installed)
      SRC_FILTER="installed"
      shift
      ;;
    --no-install)
      NO_INSTALL=1
      shift
      ;;
    -y | --yes | --assume-yes | --no-confirm)
      ASSUME_YES=1
      shift
      ;;
    --plain)
      PLAIN=1
      shift
      ;;
    -*)
      log_err_t msg.unknown_option "$1"
      exit 1
      ;;
    *)
      log_err_t msg.unknown_option "$1"
      exit 1
      ;;
  esac
done

case "$SRC_FILTER" in
  all | catalog | profiles | installed) ;;
  *)
    log_err_t msg.unknown_option "--source $SRC_FILTER"
    exit 1
    ;;
esac

PNIX_SEARCH_CACHE="$(mktemp "${TMPDIR:-/tmp}/pnix-select-installed.XXXXXX")"
PNIX_SEARCH_ROWS_FILE="$(mktemp "${TMPDIR:-/tmp}/pnix-select-rows.XXXXXX")"
PNIX_SEARCH_DEPS_CACHE="$(mktemp "${TMPDIR:-/tmp}/pnix-select-deps.XXXXXX")"
export PNIX_SEARCH_CACHE PNIX_SEARCH_ROWS_FILE PNIX_SEARCH_DEPS_CACHE
trap 'rm -f "$PNIX_SEARCH_CACHE" "$PNIX_SEARCH_ROWS_FILE" "$PNIX_SEARCH_DEPS_CACHE"' EXIT
if pnix_search_installed_cache "$PNIX_SEARCH_CACHE"; then
  export PNIX_SEARCH_INSTALLED_KNOWN=1
else
  export PNIX_SEARCH_INSTALLED_KNOWN=0
fi

ROWS=""
if [ "$SRC_FILTER" = "all" ] || [ "$SRC_FILTER" = "catalog" ]; then
  CATALOG_ROWS="$(pnix_search_catalog_rows "")" || exit 1
  [ -n "$CATALOG_ROWS" ] && ROWS="${ROWS}${CATALOG_ROWS}"$'\n'
fi
if [ "$SRC_FILTER" = "all" ] || [ "$SRC_FILTER" = "profiles" ]; then
  for dir in \
    "$(pnix_local_profiles_dir)" \
    "$(pnix_local_cached_dir)" \
    "$(pnix_upstream_cached_dir)"; do
    while IFS= read -r conf; do
      [ -n "$conf" ] || continue
      name="$(pnix_conf_stem "$conf")"
      while IFS= read -r package; do
        [ -n "$package" ] && ROWS="${ROWS}catalog"$'\t'"${package}"$'\t'"from profile ${name}"$'\t'"-"$'\t'"-"$'\t'"profiles:${name}"$'\n'
      done < <(pnix_list_block "$conf" DEPS | sed -e 's/#.*//' -e '/^[[:space:]]*$/d' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
    done < <(pnix_profile_confs "$dir")
  done
fi
if [ "$SRC_FILTER" = "all" ] || [ "$SRC_FILTER" = "installed" ]; then
  while IFS= read -r package; do
    [ -n "$package" ] && ROWS="${ROWS}repo"$'\t'"${package}"$'\t'"installed"$'\t'"-"$'\t'"yes"$'\t'"-"$'\n'
  done < <(pnix_search_installed_manual || true)
fi

MERGED="$(printf '%s' "$ROWS" | pnix_search_merge)"
if [ -z "$MERGED" ]; then
  log_err_t msg.search_no_results "*"
  exit 1
fi

if [ "$PLAIN" -eq 1 ] || ! pnix_ui_enabled; then
  printf '%s\n' "$MERGED" | pnix_search_display_plain
  exit 0
fi

printf '%s\n' "$MERGED" > "$PNIX_SEARCH_ROWS_FILE"
RESULT_COUNT="$(printf '%s\n' "$MERGED" | wc -l | tr -d ' ')"
RESULT_SOURCES="$(printf '%s\n' "$MERGED" | cut -f1 | sed 's/+.*//' | sort -u | paste -sd, -)"
pnix_ui_flow_begin "pnix-select" \
  "$(pnix_msg msg.ui_banner_subtitle "*" "$RESULT_COUNT" "$RESULT_SOURCES")"
PICKER="$(pnix_search_choose_picker)" || exit 0
[ -n "$PICKER" ] || exit 0
DISPLAY="$(pnix_search_pick_rows < "$PNIX_SEARCH_ROWS_FILE")"
SELECTED="$(printf '%s\n' "$DISPLAY" | pnix_ui_flow_select --multi --tool "$PICKER" \
  --instruction "$(pnix_msg msg.ui_pick_multi_title)" \
  --header "$(pnix_msg msg.search_header)" \
  --preview "${PNIX_ROOT}/bin/pnix-search.sh --preview-pick {}")" || exit 0
SELECTED_TSV="$(printf '%s\n' "$SELECTED" | pnix_search_map_selected "$PNIX_SEARCH_ROWS_FILE")"
[ -n "$SELECTED_TSV" ] || exit 0

mapfile -t ROWS_SELECTED <<< "$SELECTED_TSV"
pnix_actions_menu "$ASSUME_YES" "$NO_INSTALL" "${ROWS_SELECTED[@]}"
