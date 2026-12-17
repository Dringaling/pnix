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
# shellcheck source=../utils/search.sh
. "${PNIX_ROOT}/utils/search.sh"
# shellcheck source=../utils/profile-picker.sh
. "${PNIX_ROOT}/utils/profile-picker.sh"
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
EXPLAIN_SCORE=0
NO_MAP=0
NO_INSTALL=0
ASSUME_YES=0
SELECT_TSV=0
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
    --explain-score)
      EXPLAIN_SCORE=1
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
    -y | --yes | --assume-yes | --no-confirm)
      ASSUME_YES=1
      shift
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

pnix_workspace_ensure --best-effort

if [ -z "$QUERY" ] && [ "$PLAIN" -eq 0 ] && [ "$NAMES" -eq 0 ] && [ "$EXPLAIN_SCORE" -eq 0 ]; then
  show_help "$(basename "$0")"
  exit 1
fi

CORE_BIN="$(pnix_core_bin)"
INST_FILE="$(mktemp "${TMPDIR:-/tmp}/pnix-search-inst.XXXXXX")"
trap 'rm -f "${INST_FILE:-}"' EXIT
pnix_installed_state_file "$INST_FILE" || true

if [ "$ALL" -eq 1 ] && [ "$SRC_FILTER" = "available" ]; then
  SRC_FILTER="all"
fi

if [ "$EXPLAIN" -eq 1 ]; then
  EXPLAIN_ARGS=(query --distro "$PNIX_DISTRO" --query "$QUERY" --explain)
  [ "$NO_MAP" -eq 1 ] && EXPLAIN_ARGS+=(--no-map)
  "$CORE_BIN" "${EXPLAIN_ARGS[@]}"
fi

_search_payloads_to_tsv() {
  local payload scope rest name extra
  while IFS= read -r payload; do
    [ -n "$payload" ] || continue
    case "$payload" in
      other:*) continue ;;
      profile:*)
        rest="${payload#profile:}"
        name="${rest%%:*}"
        [ -n "$name" ] && printf 'profile\t%s\t-\t-\t-\t-\n' "$name"
        ;;
      community:*)
        rest="${payload#community:}"
        name="${rest%%:*}"
        extra="${rest#*:}"
        [ "$extra" = "$rest" ] && extra="-"
        [ -n "$name" ] && printf 'community\t%s\t-\t-\t-\t%s\n' "$name" "$extra"
        ;;
      *:*)
        scope="${payload%%:*}"
        rest="${payload#*:}"
        name="${rest%%:*}"
        [ -n "$name" ] && printf 'catalog\t%s\t-\t-\t-\t%s\n' "$name" "$scope"
        ;;
      *)
        printf 'catalog\t%s\t-\t-\t-\t-\n' "$payload"
        ;;
    esac
  done
}

_search_expand_terms() {
  local terms=""
  if [ "$NO_MAP" -eq 0 ] && [ -n "$QUERY" ]; then
    terms="$("$CORE_BIN" query --distro "$PNIX_DISTRO" --query "$QUERY" --expand-terms 2> /dev/null || true)"
  fi
  printf '%s' "$terms"
}

_search_run_repo_mode() {
  local terms="$1" core_tsv="" repo_rows="" merged="" selected=""
  local -a core_args=(
    query
    --distro "$PNIX_DISTRO"
    --scope "$SCOPE_FILTER"
    --source "$SRC_FILTER"
    --state "$STATE_FILTER"
    --format tsv
    --installed-file "$INST_FILE"
  )
  [ "$NO_MAP" -eq 1 ] && core_args+=(--no-map)
  [ -n "$QUERY" ] && core_args+=(--query "$QUERY")
  core_tsv="$("$CORE_BIN" "${core_args[@]}" 2> /dev/null || true)"

  mapfile -t TERM_ARRAY <<< "$terms"
  repo_rows="$(pnix_search_repo_rows "${TERM_ARRAY[@]}")" || return 1
  merged="$(printf '%s\n%s\n' "$core_tsv" "$repo_rows" | pnix_search_merge)"
  if [ -n "$LIMIT" ]; then
    merged="$(printf '%s\n' "$merged" | head -n "$LIMIT")"
  fi
  if [ -z "$merged" ]; then
    log_err_t msg.search_no_results "$QUERY"
    return 1
  fi
  if [ "$EXPLAIN_SCORE" -eq 1 ]; then
    SCORE_OUT="$("$CORE_BIN" "${BASE_CORE_ARGS[@]}" --explain-score)"
    if [ -z "$SCORE_OUT" ]; then
      log_err_t msg.search_no_results "$QUERY"
      exit 1
    fi
    if [ -n "$LIMIT" ]; then
      printf '%s\n' "$SCORE_OUT" | head -n "$LIMIT"
    else
      printf '%s\n' "$SCORE_OUT"
    fi
    exit 0
  fi

  if [ "$NAMES" -eq 1 ]; then
    printf '%s\n' "$merged" | cut -f2 | sort -u
    return 0
  fi
  if [ "$PLAIN" -eq 1 ] || { [ "$SELECT_TSV" -eq 0 ] && ! pnix_ui_enabled; }; then
    printf '%-12s %-24s %-40s %s\n' \
      "$(pnix_msg msg.search_col_source)" \
      "$(pnix_msg msg.search_col_name)" \
      "$(pnix_msg msg.search_col_desc)" \
      "$(pnix_msg msg.search_col_tags)"
    while IFS=$'\t' read -r src name desc tags _ _; do
      [ -n "$name" ] || continue
      printf '%-12s %-24s %-40s %s\n' "$src" "$name" "${desc:--}" "${tags:--}"
    done <<< "$merged"
    return 0
  fi
  [ "$SELECT_TSV" -eq 0 ] && pnix_ui_banner "pnix-search" "$QUERY"
  if ! selected="$(printf '%s\n' "$merged" | pnix_ui_pick --multi --delimiter $'\t' --with-nth '1,2,3' --prompt "${QUERY:-search}> ")"; then
    return 0
  fi
  [ -n "$selected" ] || return 0
  if [ "$SELECT_TSV" -eq 1 ]; then
    printf '%s\n' "$selected"
    return 0
  fi
  _search_dispatch_tsv "$selected"
}

_search_dispatch_tsv() {
  local selected_tsv="$1"
  local -a profile_names=() package_names=() selected_rows=()
  local source name
  while IFS=$'\t' read -r source name _; do
    [ -n "$name" ] || continue
    source="${source#[}"
    source="${source%]}"
    case "$source" in
      profile) profile_names+=("$name") ;;
      *) package_names+=("$name") ;;
    esac
  done <<< "$selected_tsv"

  if [ ${#package_names[@]} -gt 0 ]; then
    mapfile -t selected_rows <<< "$selected_tsv"
    pnix_actions_menu "$ASSUME_YES" "$NO_INSTALL" "${selected_rows[@]}"
    return $?
  fi
  if [ ${#profile_names[@]} -eq 0 ]; then
    return 0
  fi
  if [ "$NO_INSTALL" -eq 1 ]; then
    printf '%s\n' "${profile_names[@]}"
    return 0
  fi
  pnix_search_install_profiles "$ASSUME_YES" "${profile_names[@]}"
}

_search_maybe_repo_fallback() {
  [ "$NO_REPO" -eq 0 ] || return 1
  local terms query_lc
  terms="$(_search_expand_terms)"
  if [ -z "$terms" ] && [ -n "$QUERY" ]; then
    query_lc="${QUERY,,}"
    if [[ "$query_lc" =~ ^[a-z0-9][a-z0-9+._-]*$ ]]; then
      terms="$query_lc"
    fi
  fi
  [ -n "$terms" ] || return 1
  if [ "$ASSUME_YES" -eq 1 ] \
    || pnix_ui_confirm --default no --prompt "$(pnix_msg msg.search_repo_confirm "$(printf '%s' "$terms" | paste -sd, -)")"; then
    _search_run_repo_mode "$terms"
    return $?
  fi
  return 1
}

# Explicit --repo mode uses backend repo search driver.
if [ "$REPO" -eq 1 ] && [ "$NO_REPO" -eq 0 ]; then
  TERMS="$(_search_expand_terms)"
  if [ -z "$TERMS" ]; then
    log_err_t msg.search_repo_needs_english
    exit 1
  fi
  _search_run_repo_mode "$TERMS"
  exit $?
fi

# Standard mode: single pnix-core query call (no double/triple query).
BASE_CORE_ARGS=(
  query
  --distro "$PNIX_DISTRO"
  --scope "$SCOPE_FILTER"
  --source "$SRC_FILTER"
  --state "$STATE_FILTER"
  --installed-file "$INST_FILE"
)
[ "$NO_MAP" -eq 1 ] && BASE_CORE_ARGS+=(--no-map)
[ -n "$QUERY" ] && BASE_CORE_ARGS+=(--query "$QUERY")

if [ "$EXPLAIN_SCORE" -eq 1 ]; then
  SCORE_OUT="$("$CORE_BIN" "${BASE_CORE_ARGS[@]}" --explain-score)"
  if [ -z "$SCORE_OUT" ]; then
    log_err_t msg.search_no_results "$QUERY"
    exit 1
  fi
  if [ -n "$LIMIT" ]; then
    printf '%s\n' "$SCORE_OUT" | head -n "$LIMIT"
  else
    printf '%s\n' "$SCORE_OUT"
  fi
  exit 0
fi

if [ "$NAMES" -eq 1 ]; then
  TSV_OUT="$("$CORE_BIN" "${BASE_CORE_ARGS[@]}" --format tsv)"
  if [ -n "$LIMIT" ]; then
    TSV_OUT="$(printf '%s\n' "$TSV_OUT" | head -n "$LIMIT")"
  fi
  if [ -z "$TSV_OUT" ]; then
    if _search_maybe_repo_fallback; then
      exit 0
    fi
    log_err_t msg.search_no_results "$QUERY"
    exit 1
  fi
  printf '%s\n' "$TSV_OUT" | cut -f2 | sort -u
  exit 0
fi

if [ "$PLAIN" -eq 1 ] || { [ "$SELECT_TSV" -eq 0 ] && ! pnix_ui_enabled; }; then
  TABLE_OUT="$("$CORE_BIN" "${BASE_CORE_ARGS[@]}" --frontend search --mode plain --format table --width "${COLUMNS:-120}")"
  ROW_LINES="$(printf '%s\n' "$TABLE_OUT" | awk 'NF { c++ } END { print c + 0 }')"
  if [ "$ROW_LINES" -le 1 ]; then
    if _search_maybe_repo_fallback; then
      exit 0
    fi
    log_err_t msg.search_no_results "$QUERY"
    exit 1
  fi
  if [ -n "$LIMIT" ]; then
    printf '%s\n' "$TABLE_OUT" | head -n "$((LIMIT + 1))"
  else
    printf '%s\n' "$TABLE_OUT"
  fi
  exit 0
fi

# Interactive picker via unified utils/profile-picker.sh gateway.
SEARCH_FE="search"
if [ "$SELECT_TSV" -eq 1 ]; then
  SEARCH_FE="flow"
else
  pnix_ui_banner "pnix-search" "$QUERY"
fi

PICK_ARGS=(
  --frontend "$SEARCH_FE"
  --scope "$SCOPE_FILTER"
  --source "$SRC_FILTER"
  --state "$STATE_FILTER"
  --installed-file "$INST_FILE"
  --multi
  --output payload
  --instruction "$(pnix_msg msg.ui_pick_multi_title)"
  --prompt "${QUERY:-search}> "
)
[ -n "$QUERY" ] && PICK_ARGS+=(--query "$QUERY")

SELECTED_PAYLOADS=""
if SELECTED_PAYLOADS="$(pnix_pick_profiles "${PICK_ARGS[@]}")"; then
  PICK_RC=0
else
  PICK_RC=$?
fi
case "$PICK_RC" in
  0) ;;
  2) exit 0 ;;
  *)
    if _search_maybe_repo_fallback; then
      exit 0
    fi
    log_err_t msg.search_no_results "$QUERY"
    exit 1
    ;;
esac

SELECTED_TSV="$(printf '%s\n' "$SELECTED_PAYLOADS" | _search_payloads_to_tsv)"
[ -n "$SELECTED_TSV" ] || exit 0
if [ "$SELECT_TSV" -eq 1 ]; then
  printf '%s\n' "$SELECTED_TSV"
  exit 0
fi

_search_dispatch_tsv "$SELECTED_TSV"
