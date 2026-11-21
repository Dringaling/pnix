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
    --yes)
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
export PNIX_SEARCH_CACHE
trap 'rm -f "$PNIX_SEARCH_CACHE"' EXIT
pnix_search_installed_cache "$PNIX_SEARCH_CACHE"

ROWS=""
if [ "$SRC_FILTER" = "all" ] || [ "$SRC_FILTER" = "catalog" ]; then
  CATALOG_ROWS="$(pnix_search_catalog_rows "")" || exit 1
  [ -n "$CATALOG_ROWS" ] && ROWS="${ROWS}${CATALOG_ROWS}"$'\n'
fi
if [ "$SRC_FILTER" = "all" ] || [ "$SRC_FILTER" = "profiles" ]; then
  for dir in \
    "${PNIX_PROFILES_ROOT}/profiles/${PNIX_DISTRO}" \
    "${PNIX_PROFILES_ROOT}/cached_profiles/${PNIX_DISTRO}"; do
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
  if command -v xbps-query > /dev/null 2>&1; then
    while IFS= read -r package; do
      [ -n "$package" ] && ROWS="${ROWS}repo"$'\t'"${package}"$'\t'"installed"$'\t'"-"$'\t'"yes"$'\t'"-"$'\n'
    done < <(xbps-query -m 2> /dev/null || true)
  fi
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

PICKER="$(pnix_setting PNIX_UI_PICKER gum)"
SELECTED_TSV=""
if [ "$PICKER" = "fzf" ]; then
  DISPLAY="$(printf '%s\n' "$MERGED" | pnix_search_format_rows)"
  SELECTED_TSV="$(printf '%s\n' "$DISPLAY" | pnix_ui_pick --multi --tool fzf \
    --delimiter $'\t' --with-nth '1,2,3,4,5,6' \
    --header "$(pnix_msg msg.search_header)" \
    --preview "${PNIX_ROOT}/bin/pnix-search.sh --preview-row {}")" || exit 0
else
  mapfile -t MERGED_ROWS <<< "$MERGED"
  DISPLAY="$(printf '%s\n' "${MERGED_ROWS[@]}" | pnix_search_pick_rows)"
  SELECTED="$(printf '%s\n' "$DISPLAY" | pnix_ui_pick --multi --tool gum \
    --header "$(pnix_msg msg.search_header)")" || exit 0
  while IFS= read -r line; do
    read -r idx _ <<< "$line"
    case "$idx" in
      '' | *[!0-9]*) continue ;;
    esac
    row="${MERGED_ROWS[idx - 1]:-}"
    [ -n "$row" ] && SELECTED_TSV+="$row"$'\n'
  done <<< "$SELECTED"
  SELECTED_TSV="${SELECTED_TSV%$'\n'}"
fi
[ -n "$SELECTED_TSV" ] || exit 0

mapfile -t ROWS_SELECTED <<< "$SELECTED_TSV"
pnix_actions_menu "$ASSUME_YES" "$NO_INSTALL" "${ROWS_SELECTED[@]}"
