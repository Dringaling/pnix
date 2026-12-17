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
# shellcheck source=../utils/profile-picker.sh
. "${PNIX_ROOT}/utils/profile-picker.sh"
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

CORE_BIN="$(pnix_core_bin)"
INST_FILE="$(mktemp "${TMPDIR:-/tmp}/pnix-select-inst.XXXXXX")"
trap 'rm -f "${INST_FILE:-}"' EXIT
pnix_installed_state_file "$INST_FILE" || true

if [ "$STATE_FILTER" = "installed" ] && [ "$SRC_FILTER" = "available" ]; then
  SRC_FILTER="all"
fi

if [ "$PLAIN" -eq 1 ] || ! pnix_ui_enabled; then
  TABLE_OUT="$("$CORE_BIN" query \
    --distro "$PNIX_DISTRO" \
    --scope "$SCOPE_FILTER" \
    --source "$SRC_FILTER" \
    --state "$STATE_FILTER" \
    --frontend select \
    --mode plain \
    --format table \
    --width "${COLUMNS:-120}" \
    --installed-file "$INST_FILE")"
  ROW_LINES="$(printf '%s\n' "$TABLE_OUT" | awk 'NF { c++ } END { print c + 0 }')"
  if [ "$ROW_LINES" -le 1 ]; then
    log_err_t msg.search_no_results "*"
    exit 1
  fi
  printf '%s\n' "$TABLE_OUT"
  exit 0
fi

pnix_ui_banner "pnix-select" "*"

SELECTED_PAYLOADS=""
if SELECTED_PAYLOADS="$(pnix_pick_profiles \
  --frontend select \
  --scope "$SCOPE_FILTER" \
  --source "$SRC_FILTER" \
  --state "$STATE_FILTER" \
  --installed-file "$INST_FILE" \
  --multi \
  --output payload \
  --instruction "$(pnix_msg msg.ui_pick_multi_title)" \
  --prompt "select> ")"; then
  PICK_RC=0
else
  PICK_RC=$?
fi
case "$PICK_RC" in
  0) ;;
  2) exit 0 ;;
  *)
    log_err_t msg.search_no_results "*"
    exit 1
    ;;
esac

ROWS_SELECTED=()
while IFS= read -r payload; do
  [ -n "$payload" ] || continue
  case "$payload" in
    other:*)
      # Read-only other-user packages are ignored by pnix-select actions.
      continue
      ;;
    profile:*)
      rest="${payload#profile:}"
      name="${rest%%:*}"
      [ -n "$name" ] && ROWS_SELECTED+=("profile"$'\t'"${name}"$'\t'"-"$'\t'"-"$'\t'"-"$'\t'"-")
      ;;
    community:*)
      rest="${payload#community:}"
      name="${rest%%:*}"
      repo="${rest#*:}"
      [ "$repo" = "$rest" ] && repo="-"
      [ -n "$name" ] && ROWS_SELECTED+=("community"$'\t'"${name}"$'\t'"-"$'\t'"-"$'\t'"-"$'\t'"${repo}")
      ;;
    *:*)
      scope="${payload%%:*}"
      rest="${payload#*:}"
      name="${rest%%:*}"
      [ -n "$name" ] && ROWS_SELECTED+=("catalog"$'\t'"${name}"$'\t'"-"$'\t'"-"$'\t'"-"$'\t'"${scope}")
      ;;
    *)
      ROWS_SELECTED+=("catalog"$'\t'"${payload}"$'\t'"-"$'\t'"-"$'\t'"-"$'\t'"-")
      ;;
  esac
done <<< "$SELECTED_PAYLOADS"

[ "${#ROWS_SELECTED[@]}" -gt 0 ] || exit 0
pnix_actions_menu "$ASSUME_YES" "$NO_INSTALL" "${ROWS_SELECTED[@]}"
