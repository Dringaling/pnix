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
# shellcheck source=../utils/recommend.sh
. "${PNIX_ROOT}/utils/recommend.sh"
# shellcheck source=../utils/profile-picker.sh
. "${PNIX_ROOT}/utils/profile-picker.sh"

pnix_detect_env
pnix_trap_errors
pnix_header_show "$@"
pnix_self_update_autocheck "$@"

LIMIT=5
DEPTH=1
KIND="all"
INCLUDE_INSTALLED=0
NO_FALLBACK=0
TSV=0
NAMES=0
PLAIN=0
SELECT=0
EXPLAIN=0
PROFILES=()

need_value() {
  [ "$#" -ge 2 ] || {
    log_err_t msg.unknown_option "$1"
    exit 1
  }
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    --limit)
      need_value "$@"
      LIMIT="$2"
      shift 2
      ;;
    --depth)
      need_value "$@"
      DEPTH="$2"
      shift 2
      ;;
    --kind)
      need_value "$@"
      KIND="$2"
      shift 2
      ;;
    --include-installed)
      INCLUDE_INSTALLED=1
      shift
      ;;
    --no-fallback)
      NO_FALLBACK=1
      shift
      ;;
    --tsv)
      TSV=1
      shift
      ;;
    --names)
      NAMES=1
      shift
      ;;
    --plain)
      PLAIN=1
      shift
      ;;
    --select)
      SELECT=1
      shift
      ;;
    --explain)
      EXPLAIN=1
      shift
      ;;
    --file)
      need_value "$@"
      export PNIX_RECOMMEND_FILE="$2"
      shift 2
      ;;
    --)
      shift
      PROFILES+=("$@")
      break
      ;;
    -*)
      log_err_t msg.unknown_option "$1"
      exit 1
      ;;
    *)
      PROFILES+=("$1")
      shift
      ;;
  esac
done

pnix_workspace_ensure --best-effort

case "$LIMIT" in
  '' | *[!0-9]* | 0)
    log_err_t msg.recommend_bad_limit "$LIMIT"
    exit 1
    ;;
esac
case "$DEPTH" in
  1 | 2) ;;
  *)
    log_err_t msg.recommend_bad_depth "$DEPTH"
    exit 1
    ;;
esac
case "$KIND" in
  all | profile | package) ;;
  *)
    log_err_t msg.recommend_bad_kind "$KIND"
    exit 1
    ;;
esac
if [ "$SELECT" -eq 1 ] && { [ "$TSV" -eq 1 ] || [ "$NAMES" -eq 1 ] || [ "$PLAIN" -eq 1 ]; }; then
  log_err_t msg.recommend_select_conflict
  exit 1
fi
if [ "$TSV" -eq 1 ] && [ "$NAMES" -eq 1 ]; then
  log_err_t msg.recommend_output_conflict
  exit 1
fi
if [ ${#PROFILES[@]} -eq 0 ]; then
  if [ "$TSV" -eq 0 ] && [ "$NAMES" -eq 0 ] && [ "$PLAIN" -eq 0 ] \
    && pnix_is_interactive && pnix_ui_enabled; then
    if PICKED="$(pnix_pick_profiles --source available --single \
      --prompt "$(pnix_msg msg.ui_pick_recommend_profile)" \
      --header "$(pnix_msg msg.list_pick_header)")"; then
      PROFILES=("$PICKED")
    else
      PICK_RC=$?
      if [ "$PICK_RC" -eq 2 ]; then
        exit 0
      fi
      show_help "$(basename "$0")"
      exit 1
    fi
  else
    show_help "$(basename "$0")"
    exit 1
  fi
fi
if [ "$SELECT" -eq 1 ] && ! pnix_ui_capture_enabled; then
  log_err_t msg.recommend_select_needs_ui
  exit 1
fi

CREATED_INSTALLED_CACHE=0
if [ -z "${PNIX_RECOMMEND_INSTALLED_CACHE:-}" ]; then
  PNIX_RECOMMEND_INSTALLED_CACHE="$(mktemp "${TMPDIR:-/tmp}/pnix-recommend-installed.XXXXXX")"
  CREATED_INSTALLED_CACHE=1
fi
export PNIX_RECOMMEND_INSTALLED_CACHE
if [ "$CREATED_INSTALLED_CACHE" -eq 1 ]; then
  trap 'rm -f "$PNIX_RECOMMEND_INSTALLED_CACHE"' EXIT
fi
if pnix_recommend_installed_cache; then
  export PNIX_RECOMMEND_INSTALLED_KNOWN=1
else
  export PNIX_RECOMMEND_INSTALLED_KNOWN=0
fi

ROWS=""
for profile in "${PROFILES[@]}"; do
  OUT="$(pnix_recommend_chain "$profile" "$DEPTH" "$LIMIT" "$KIND" "$INCLUDE_INSTALLED" "$NO_FALLBACK")" || exit 1
  [ -n "$OUT" ] && ROWS="${ROWS}${OUT}"$'\n'
done
if [ -n "$ROWS" ]; then
  ROWS="$(printf '%s' "$ROWS" | awk -F'\t' 'NF && !seen[$1 FS $2]++')"
fi

[ "$EXPLAIN" -eq 1 ] && printf '%s\n' "$(pnix_msg msg.recommend_explain_header "$(printf '%s' "${PROFILES[*]}")")" >&2

if [ -z "$ROWS" ]; then
  exit 0
fi

if [ "$NAMES" -eq 1 ]; then
  printf '%s\n' "$ROWS" | cut -f2
  exit 0
fi
if [ "$TSV" -eq 1 ]; then
  printf '%s\n' "$ROWS"
  exit 0
fi
if [ "$SELECT" -eq 1 ]; then
  printf '%s\n' "$ROWS" | pnix_ui_flow_select --multi \
    --header "$(pnix_msg msg.recommend_select_header)" \
    --instruction "$(pnix_msg msg.recommend_select_instruction)" || exit 0
  exit 0
fi
printf '%s\n' "$ROWS" | pnix_recommend_format_table
