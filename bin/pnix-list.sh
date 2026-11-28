#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

# ------------------------------------------------------------------------------
# 1. LOCATE PROJECT ROOT (resolve symlinks)
# ------------------------------------------------------------------------------
SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
  DIR="$(cd -P "$(dirname "$SOURCE")" > /dev/null 2>&1 && pwd)"
  SOURCE="$(readlink "$SOURCE")"
  [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
PNIX_ROOT="$(cd -P "$(dirname "$SOURCE")/.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

# ------------------------------------------------------------------------------
# 2. LOAD SHARED LIBRARIES
# ------------------------------------------------------------------------------
# shellcheck source=../utils/detect.sh
. "${PNIX_ROOT}/utils/detect.sh"
# shellcheck source=../utils/common.sh
. "${PNIX_ROOT}/utils/common.sh"
# shellcheck source=../utils/list.sh
. "${PNIX_ROOT}/utils/list.sh"

# ------------------------------------------------------------------------------
# 3. DETECT ENVIRONMENT
# ------------------------------------------------------------------------------
pnix_detect_env
pnix_trap_errors
pnix_header_show "$@"
pnix_self_update_autocheck "$@"

# ------------------------------------------------------------------------------
# 4. ARGUMENT PARSING
# ------------------------------------------------------------------------------
INSTALLED=0
DETAILS=""
SOURCE_FILTER="available"
LONG=0
NAMES=0
ALL=0
QUERY=""

need_value() {
  [ "$#" -ge 2 ] || {
    log_err_t msg.list_missing_value "$1"
    exit 1
  }
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    -i | --installed)
      INSTALLED=1
      shift
      ;;
    -d | --details)
      need_value "$@"
      DETAILS="$2"
      shift 2
      ;;
    -s | --source)
      need_value "$@"
      SOURCE_FILTER="$2"
      shift 2
      ;;
    --long)
      LONG=1
      shift
      ;;
    --names)
      NAMES=1
      shift
      ;;
    -a | --all)
      ALL=1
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

case "$SOURCE_FILTER" in
  available | all | enabled | cached | template | unused) ;;
  *)
    log_err_t msg.list_bad_source "$SOURCE_FILTER"
    exit 1
    ;;
esac

if [ "$INSTALLED" -eq 1 ] && [ -n "$DETAILS" ]; then
  log_err_t msg.list_mode_conflict
  exit 1
fi

# ------------------------------------------------------------------------------
# 5. INSTALLED MODE (backend driver, existing behaviour)
# ------------------------------------------------------------------------------
if [ "$INSTALLED" -eq 1 ]; then
  DRIVER="${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-list.sh"
  if [ ! -x "$DRIVER" ]; then
    log_err_t msg.backend_driver_not_found_or_not "$DRIVER"
    exit 1
  fi
  exec "$DRIVER"
fi

# ------------------------------------------------------------------------------
# 6. AVAILABLE MODE / DETAILS
# ------------------------------------------------------------------------------
if [ -n "$DETAILS" ]; then
  pnix_list_details "$PNIX_DISTRO" "$DETAILS" "$SOURCE_FILTER" "$ALL"
  exit $?
fi

if [ "$NAMES" -eq 0 ]; then
  if [ "$LONG" -eq 1 ]; then
    printf "%-24s %-10s %-10s %-6s %-40s %s\n" "NAME" "SOURCE" "VERSION" "DEPS" "DESC" "PATH"
    printf "%-24s %-10s %-10s %-6s %-40s %s\n" "----" "------" "-------" "----" "----" "----"
  else
    printf "%-24s %-10s %-10s %-6s %-40s\n" "NAME" "SOURCE" "VERSION" "DEPS" "DESC"
    printf "%-24s %-10s %-10s %-6s %-40s\n" "----" "------" "-------" "----" "----"
  fi
fi

pnix_list_table "$PNIX_DISTRO" "$SOURCE_FILTER" "$ALL" "$QUERY" "$LONG" "$NAMES"
