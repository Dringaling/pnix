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
# shellcheck source=../utils/cart.sh
. "${PNIX_ROOT}/utils/cart.sh"

unset PNIX_FLOW_CART_FILE PNIX_FLOW_DRAFT_FILE
pnix_detect_env
pnix_trap_errors
pnix_header_show "$@"
pnix_self_update_autocheck "$@"

CMD="list"
YES=0
TSV=0
NAMES=()

while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    list | path | clear | remove | prune)
      CMD="$1"
      shift
      ;;
    --tsv)
      TSV=1
      shift
      ;;
    -y | --yes | --assume-yes | --no-confirm)
      YES=1
      shift
      ;;
    --)
      shift
      NAMES+=("$@")
      break
      ;;
    -*)
      log_err_t msg.unknown_option "$1"
      exit 1
      ;;
    *)
      NAMES+=("$1")
      shift
      ;;
  esac
done

pnix_workspace_ensure --best-effort

case "$CMD" in
  list)
    file="$(pnix_cart_file 2> /dev/null || true)"
    [ -n "$file" ] && [ -f "$file" ] || exit 0
    pnix_cart_validate_file "$file" || exit 1
    if [ "$TSV" -eq 1 ]; then
      cat "$file"
    else
      cut -f1 "$file"
    fi
    ;;
  path)
    file="$(pnix_cart_file 2> /dev/null || true)"
    if [ -z "$file" ]; then
      log_err_t msg.cart_no_file
      exit 1
    fi
    printf '%s\n' "$file"
    ;;
  clear)
    file="$(pnix_cart_file 2> /dev/null || true)"
    if [ -z "$file" ]; then
      log_err_t msg.cart_no_file
      exit 1
    fi
    if [ "$YES" -ne 1 ]; then
      if [ "${PNIX_NO_PROMPT:-0}" = "1" ]; then
        log_err_t msg.cart_clear_needs_yes
        exit 1
      fi
      pnix_ui_flow_confirm --default no --prompt "$(pnix_msg msg.cart_clear_confirm)" || exit 0
    fi
    pnix_cart_clear_target "$file"
    ;;
  remove)
    [ ${#NAMES[@]} -gt 0 ] || {
      log_err_t msg.cart_missing_name
      exit 1
    }
    for name in "${NAMES[@]}"; do
      pnix_cart_remove "$name" || exit 1
      log_info_t msg.cart_removed "$name"
    done
    ;;
  prune)
    file="$(pnix_cart_file 2> /dev/null || true)"
    [ -n "$file" ] || exit 0
    pnix_cart_prune "$file"
    ;;
esac
