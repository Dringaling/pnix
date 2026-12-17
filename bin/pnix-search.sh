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
# shellcheck source=../utils/catalog.sh
. "${PNIX_ROOT}/utils/catalog.sh"
# shellcheck source=../utils/keyword.sh
. "${PNIX_ROOT}/utils/keyword.sh"
# shellcheck source=../utils/search.sh
. "${PNIX_ROOT}/utils/search.sh"
# shellcheck source=../utils/actions.sh
. "${PNIX_ROOT}/utils/actions.sh"

pnix_header_show "$@"
pnix_self_update_autocheck "$@"

PLAIN=0
NAMES=0
REPO=0
NO_REPO=0
ALL=0
SCOPE_FILTER="all"
SRC_FILTER="available"
STATE_FILTER="all"
LIMIT=""
EXPLAIN=0
NO_MAP=0
NO_INSTALL=0
ASSUME_YES=0
SELECT_TSV=0
REFRESH_INDEX=0
PREVIEW_ROW=""
PREVIEW_PICK=""
QUERY=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    --plain)
      PLAIN=1
      shift
      ;;
    --names)
      NAMES=1
      shift
      ;;
    --repo)
      REPO=1
      NO_REPO=0
      shift
      ;;
    --no-repo)
      NO_REPO=1
      REPO=0
      shift
      ;;
    -a | --all)
      ALL=1
      shift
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
    --limit)
      pnix_cli_require_arg "$@"
      LIMIT="${2:-}"
      shift 2
      ;;
    --explain)
      EXPLAIN=1
      shift
      ;;
    --no-map)
      NO_MAP=1
      shift
      ;;
    --map-file)
      pnix_cli_require_arg "$@"
      export PNIX_KEYWORD_MAP_FILE="${2:-}"
      shift 2
      ;;
    --no-install)
      NO_INSTALL=1
      shift
      ;;
    --select-tsv)
      SELECT_TSV=1
      shift
      ;;
    --refresh-index)
      REFRESH_INDEX=1
      shift
      ;;
    -y | --yes | --assume-yes | --no-confirm)
      ASSUME_YES=1
      shift
      ;;
    --preview-row)
      pnix_cli_require_arg "$@"
      PREVIEW_ROW="${2:-}"
      shift 2
      ;;
    --preview-pick)
      pnix_cli_require_arg "$@"
      PREVIEW_PICK="${2:-}"
      shift 2
      ;;
    --)
      shift
      QUERY="${QUERY:+$QUERY }$*"
      break
      ;;
    -*)
      log_err_t msg.unknown_option "$1"
      exit 1
      ;;
    *)
      QUERY="${QUERY:+$QUERY }$1"
      shift
      ;;
  esac
done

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

if [ "$SELECT_TSV" -eq 1 ] && { [ "$PLAIN" -eq 1 ] || [ "$NAMES" -eq 1 ]; }; then
  log_err_t msg.search_select_conflict
  exit 1
fi
if [ "$SELECT_TSV" -eq 1 ] && ! pnix_ui_capture_enabled; then
  log_err_t msg.search_select_needs_ui
  exit 1
fi
if [ "$REFRESH_INDEX" -eq 1 ]; then
  pnix_index_refresh > /dev/null || true
fi

if [ -z "${PNIX_SEARCH_DEPS_CACHE:-}" ]; then
  PNIX_SEARCH_DEPS_CACHE="$(mktemp "${TMPDIR:-/tmp}/pnix-search-deps.XXXXXX")"
  export PNIX_SEARCH_DEPS_CACHE
  trap 'rm -f "$PNIX_SEARCH_DEPS_CACHE"' EXIT
fi

if [ -n "$PREVIEW_PICK" ]; then
  idx="${PREVIEW_PICK%% *}"
  case "$idx" in
    '' | *[!0-9]*) exit 1 ;;
  esac
  row="$(sed -n "${idx}p" "${PNIX_SEARCH_ROWS_FILE:-/dev/null}" 2> /dev/null || true)"
  [ -n "$row" ] || exit 1
  pnix_search_preview "$row"
  exit 0
fi

if [ -n "$PREVIEW_ROW" ]; then
  pnix_search_preview "$PREVIEW_ROW"
  exit 0
fi

pnix_workspace_ensure --best-effort

if [ -z "$QUERY" ] && [ "$PLAIN" -eq 0 ] && [ "$NAMES" -eq 0 ]; then
  show_help "$(basename "$0")"
  exit 1
fi

pnix_search_session_init search
trap 'pnix_search_session_cleanup' EXIT

ROWS=""
if [ "$SCOPE_FILTER" = "all" ] || [ "$SCOPE_FILTER" = "profile" ]; then
  PROFILE_ROWS="$(pnix_search_profile_rows "$QUERY" "$ALL")" || exit 1
  [ -n "$PROFILE_ROWS" ] && ROWS="${ROWS}${PROFILE_ROWS}"$'\n'
fi
if [ "$SCOPE_FILTER" = "all" ] || [ "$SCOPE_FILTER" = "$DISTRO_SCOPE" ] || [ "$SCOPE_FILTER" = "community" ]; then
  CATALOG_ROWS="$(pnix_search_catalog_rows "$QUERY")" || exit 1
  if [ "$SCOPE_FILTER" = "community" ]; then
    CATALOG_ROWS="$(printf '%s\n' "$CATALOG_ROWS" | awk -F'\t' '$1 == "community"')"
  elif [ "$SCOPE_FILTER" = "$DISTRO_SCOPE" ]; then
    CATALOG_ROWS="$(printf '%s\n' "$CATALOG_ROWS" | awk -F'\t' '$1 != "community"')"
  fi
  [ -n "$CATALOG_ROWS" ] && ROWS="${ROWS}${CATALOG_ROWS}"$'\n'
fi

TERMS=""
if [ "$NO_MAP" -eq 0 ] && [ -n "$QUERY" ]; then
  TERMS="$(pnix_keyword_expand "$QUERY" 2> /dev/null || true)"
fi

WANT_REPO=0
[ "$REPO" -eq 1 ] && WANT_REPO=1
if [ "$WANT_REPO" -eq 1 ] && [ -z "$TERMS" ]; then
  log_err_t msg.search_repo_needs_english
  exit 1
fi
if [ "$NO_REPO" -eq 0 ] && [ -z "$ROWS" ] && [ "$WANT_REPO" -eq 0 ]; then
  if [ -z "$TERMS" ] && [ -n "$QUERY" ]; then
    query_lc="${QUERY,,}"
    if [[ "$query_lc" =~ ^[a-z0-9][a-z0-9+._-]*$ ]]; then
      TERMS="$query_lc"
    fi
  fi
  if [ -n "$TERMS" ]; then
    if [ "$ASSUME_YES" -eq 1 ] || pnix_ui_confirm --default no --prompt "$(pnix_msg msg.search_repo_confirm "$(printf '%s' "$TERMS" | paste -sd, -)")"; then
      WANT_REPO=1
    fi
  fi
fi
if [ "$WANT_REPO" -eq 1 ] && [ "$NO_REPO" -eq 0 ]; then
  mapfile -t TERM_ARRAY <<< "$TERMS"
  REPO_ROWS="$(pnix_search_repo_rows "${TERM_ARRAY[@]}")" || exit 1
  [ -n "$REPO_ROWS" ] && ROWS="${ROWS}${REPO_ROWS}"$'\n'
fi

[ "$EXPLAIN" -eq 1 ] && pnix_keyword_explain "$QUERY"

MERGED="$(printf '%s' "$ROWS" | pnix_search_merge)"
if [ -n "$LIMIT" ]; then
  MERGED="$(printf '%s\n' "$MERGED" | head -n "$LIMIT")"
fi

if [ -z "$MERGED" ]; then
  log_err_t msg.search_no_results "$QUERY"
  exit 1
fi

if [ "$NAMES" -eq 1 ]; then
  printf '%s\n' "$MERGED" | cut -f2 | sort -u
  exit 0
fi

if [ "$PLAIN" -eq 1 ] || { [ "$SELECT_TSV" -eq 0 ] && ! pnix_ui_enabled; }; then
  if [ "$WANT_REPO" -eq 0 ] && [ -z "$LIMIT" ]; then
    CORE_BIN="$(pnix_core_bin)"
    CORE_ARGS=(
      query
      --distro "$PNIX_DISTRO"
      --scope "$SCOPE_FILTER"
      --frontend pnix-search
      --mode plain
      --format table
      --width "${COLUMNS:-120}"
    )
    [ -n "$QUERY" ] && CORE_ARGS+=(--query "$QUERY")
    "$CORE_BIN" "${CORE_ARGS[@]}"
  else
    printf '%s\n' "$MERGED" | pnix_search_display_plain
  fi
  exit 0
fi

SHOW_BANNER=1
SEARCH_FE="pnix-search"
if [ "$SELECT_TSV" -eq 1 ]; then
  SHOW_BANNER=0
  SEARCH_FE="pnix-flow"
fi
SELECTED_TSV=""
pnix_search_pick_interactive SELECTED_TSV "$SEARCH_FE" "$QUERY" "$MERGED" "$SHOW_BANNER" "$SCOPE_FILTER" "$WANT_REPO" || exit 0
if [ "$SELECT_TSV" -eq 1 ]; then
  printf '%s\n' "$SELECTED_TSV"
  exit 0
fi

PROFILE_NAMES=()
PACKAGE_NAMES=()
# shellcheck disable=SC2034
while IFS=$'\t' read -r source name desc tags installed extra; do
  [ -n "$name" ] || continue
  source="${source#[}"
  source="${source%]}"
  case "$source" in
    profile) PROFILE_NAMES+=("$name") ;;
    catalog | catalog+repo | repo) PACKAGE_NAMES+=("$name") ;;
  esac
done <<< "$SELECTED_TSV"

if [ ${#PACKAGE_NAMES[@]} -gt 0 ]; then
  mapfile -t SELECTED_ROWS <<< "$SELECTED_TSV"
  pnix_actions_menu "$ASSUME_YES" "$NO_INSTALL" "${SELECTED_ROWS[@]}"
  exit $?
fi

if [ "$NO_INSTALL" -eq 1 ]; then
  printf '%s\n' "${PROFILE_NAMES[@]}"
  exit 0
fi

pnix_search_install_profiles "$ASSUME_YES" "${PROFILE_NAMES[@]}"
