#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# drivers/xbps/xbpsix-search.sh - Repository search for pnix-search.
set -Eeuo pipefail

SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
  DIR="$(cd -P "$(dirname "$SOURCE")" > /dev/null 2>&1 && pwd)"
  SOURCE="$(readlink "$SOURCE")"
  [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
PNIX_ROOT="$(cd -P "$(dirname "$SOURCE")/../.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

# shellcheck source=../../utils/detect.sh
. "${PNIX_ROOT}/utils/detect.sh"
# shellcheck source=../../utils/common.sh
. "${PNIX_ROOT}/utils/common.sh"

pnix_detect_env
pnix_trap_errors

TERM=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    --term)
      TERM="${2:-}"
      shift 2
      ;;
    *)
      log_err_t msg.unknown_option "$1"
      exit 1
      ;;
  esac
done

[ -n "$TERM" ] || {
  log_err_t msg.search_repo_needs_english
  exit 1
}
command -v xbps-query > /dev/null 2>&1 || {
  log_err_t msg.search_xbps_missing
  exit 1
}

declare -A SEEN=()
while IFS= read -r line; do
  [ -n "$line" ] || continue
  status="${line:1:1}"
  case "$status" in
    '*' | '-') ;;
    *) continue ;;
  esac
  rest="${line:4}"
  pkgver="${rest%% *}"
  desc="${rest#* }"
  [ "$desc" = "$rest" ] && desc="-"
  if [[ "$pkgver" =~ ^(.+)-([0-9][^-]*)$ ]]; then
    package="${BASH_REMATCH[1]}"
  else
    package="$pkgver"
  fi
  [ -n "${SEEN[$package]:-}" ] && continue
  SEEN["$package"]=1
  if [ "$status" = "*" ]; then
    installed="yes"
  else
    installed="no"
  fi
  printf 'repo\t%s\t%s\t-\t%s\t-\n' "$package" "$desc" "$installed"
done < <(xbps-query -Rs "$TERM" 2> /dev/null || true)
