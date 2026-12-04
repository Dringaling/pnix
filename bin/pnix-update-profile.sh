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
# shellcheck source=../utils/profile.sh
. "${PNIX_ROOT}/utils/profile.sh"

pnix_detect_env
pnix_trap_errors
pnix_header_show "$@"
pnix_self_update_autocheck "$@"

REPLACE=0
PACKAGES=""
FROM_FILE=""
ALLOW_EMPTY=0
ASSUME_YES=0
DRY_RUN=0
NO_BACKUP=0
NO_INSTALL=0
POSITIONAL=()

while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    --replace)
      REPLACE=1
      shift
      ;;
    --packages)
      PACKAGES="${2:-}"
      shift 2
      ;;
    --from-file)
      FROM_FILE="${2:-}"
      shift 2
      ;;
    --allow-empty)
      ALLOW_EMPTY=1
      shift
      ;;
    -y | --yes | --assume-yes | --no-confirm)
      ASSUME_YES=1
      shift
      ;;
    -n | --dry-run)
      DRY_RUN=1
      shift
      ;;
    --no-backup)
      NO_BACKUP=1
      shift
      ;;
    --no-install)
      NO_INSTALL=1
      shift
      ;;
    --)
      shift
      POSITIONAL+=("$@")
      break
      ;;
    -*)
      log_err_t msg.unknown_option "$1"
      exit 1
      ;;
    *)
      POSITIONAL+=("$1")
      shift
      ;;
  esac
done

NAME="${POSITIONAL[0]:-}"
[ -n "$NAME" ] || {
  log_err_t msg.profile_missing_name
  exit 1
}

PACKAGE_LIST=()
if [ ${#POSITIONAL[@]} -gt 1 ]; then
  PACKAGE_LIST+=("${POSITIONAL[@]:1}")
fi
if [ -n "$PACKAGES" ]; then
  while IFS= read -r package || [ -n "$package" ]; do
    [ -n "$package" ] && PACKAGE_LIST+=("$package")
  done < <(printf '%s\n' "$PACKAGES" | tr ',' '\n')
fi
if [ -n "$FROM_FILE" ]; then
  [ -f "$FROM_FILE" ] || {
    log_err_t msg.profile_bad_file "$FROM_FILE"
    exit 1
  }
  while IFS= read -r package || [ -n "$package" ]; do
    package="${package%%#*}"
    package="${package#"${package%%[![:space:]]*}"}"
    package="${package%"${package##*[![:space:]]}"}"
    [ -n "$package" ] && PACKAGE_LIST+=("$package")
  done < "$FROM_FILE"
fi

if [ ${#PACKAGE_LIST[@]} -eq 0 ] && [ "$ALLOW_EMPTY" -eq 0 ]; then
  log_err_t msg.profile_no_packages
  exit 1
fi

pnix_profile_resolve_writable "$NAME" > /dev/null || {
  log_err_t msg.profile_not_writable "$NAME"
  exit 1
}

export PNIX_APPLY_YES="$ASSUME_YES"
export PNIX_APPLY_DRY_RUN="$DRY_RUN"
export PNIX_APPLY_NO_BACKUP="$NO_BACKUP"
MODE="merge"
[ "$REPLACE" -eq 1 ] && MODE="replace"
pnix_profile_apply "$MODE" "$NAME" "${PACKAGE_LIST[@]}" || exit 1

if [ "$DRY_RUN" -eq 1 ] || [ "$NO_INSTALL" -eq 1 ]; then
  exit 0
fi
if [ "$ASSUME_YES" -eq 1 ] || pnix_ui_confirm --default no --prompt "$(pnix_msg msg.profile_install_after "$NAME")"; then
  "${PNIX_INSTALL_BIN:-${PNIX_ROOT}/bin/pnix-install.sh}" -y "$NAME"
fi
