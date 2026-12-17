#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

PNIX_ROOT="$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

# shellcheck source=../utils/bootstrap.sh
. "${PNIX_ROOT}/utils/bootstrap.sh"
pnix_bootstrap_frontend
# shellcheck source=../utils/list.sh
. "${PNIX_ROOT}/utils/list.sh"
# shellcheck source=../utils/profile.sh
. "${PNIX_ROOT}/utils/profile.sh"
# shellcheck source=../utils/search.sh
. "${PNIX_ROOT}/utils/search.sh"
# shellcheck source=../utils/actions.sh
. "${PNIX_ROOT}/utils/actions.sh"

pnix_header_show "$@"
pnix_self_update_autocheck "$@"

SCOPE_FILTER="all"
SRC_FILTER="available"
STATE_FILTER="all"
NO_INSTALL=0
ASSUME_YES=0
PLAIN=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    --scope)
      pnix_cli_require_arg "$@"
      SCOPE_FILTER="${2:-}"
      shift 2
      ;;
    --source)
      pnix_cli_require_arg "$@"
      SRC_FILTER="${2:-}"
      shift 2
      ;;
    --state)
      pnix_cli_require_arg "$@"
      STATE_FILTER="${2:-}"
      shift 2
      ;;
    --installed)
      STATE_FILTER="installed"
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
    *)
      log_err_t msg.unknown_option "$1"
      exit 1
      ;;
  esac
done

pnix_workspace_ensure --best-effort

DISTRO_SCOPE="${PNIX_DISTRO:-void}"
case "$SCOPE_FILTER" in
  all | profile | community | "$DISTRO_SCOPE") ;;
  *)
    log_err_t msg.unknown_option "--scope $SCOPE_FILTER"
    exit 1
    ;;
esac

case "$SRC_FILTER" in
  local | cached | template | unused | available | all) ;;
  *)
    log_err_t msg.unknown_option "--source $SRC_FILTER"
    exit 1
    ;;
esac

case "$STATE_FILTER" in
  legacy-token | old-token | installed | enabled | all) ;;
  *)
    log_err_t msg.unknown_option "--state $STATE_FILTER"
    exit 1
    ;;
esac

pnix_search_session_init select
trap 'pnix_search_session_cleanup' EXIT

ROWS=""
if [ "$STATE_FILTER" != "installed" ] && { [ "$SCOPE_FILTER" = "all" ] || [ "$SCOPE_FILTER" = "$DISTRO_SCOPE" ] || [ "$SCOPE_FILTER" = "community" ]; }; then
  CATALOG_ROWS="$(pnix_search_catalog_rows "")" || exit 1
  if [ "$SCOPE_FILTER" = "community" ]; then
    CATALOG_ROWS="$(printf '%s\n' "$CATALOG_ROWS" | awk -F'\t' '$1 == "community"')"
  elif [ "$SCOPE_FILTER" = "$DISTRO_SCOPE" ]; then
    CATALOG_ROWS="$(printf '%s\n' "$CATALOG_ROWS" | awk -F'\t' '$1 != "community"')"
  fi
  [ -n "$CATALOG_ROWS" ] && ROWS="${ROWS}${CATALOG_ROWS}"$'\n'
fi
if [ "$STATE_FILTER" != "installed" ] && { [ "$SCOPE_FILTER" = "all" ] || [ "$SCOPE_FILTER" = "profile" ]; }; then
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
if [ "$STATE_FILTER" = "installed" ] || { [ "$STATE_FILTER" = "all" ] && [ "$SCOPE_FILTER" = "all" ]; }; then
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

SELECTED_TSV=""
pnix_search_pick_interactive SELECTED_TSV "pnix-select" "*" "$MERGED" 1 || exit 0

mapfile -t ROWS_SELECTED <<< "$SELECTED_TSV"
pnix_actions_menu "$ASSUME_YES" "$NO_INSTALL" "${ROWS_SELECTED[@]}"
