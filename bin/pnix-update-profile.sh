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

PROFILE_MODE="${PNIX_PROFILE_MODE:-}"

pnix_header_show "$@"
pnix_self_update_autocheck "$@"
unset PNIX_PROFILE_MODE

REPLACE=0
PACKAGES=""
REPOS_RAW=""
HAS_REPOS=0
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
      if [ "$PROFILE_MODE" = "add" ]; then
        show_help "pnix-add-profile.sh"
      else
        show_help "$(basename "$0")"
      fi
      exit 0
      ;;
    --replace)
      if [ "$PROFILE_MODE" = "add" ]; then
        log_err_t msg.unknown_option "$1"
        exit 1
      fi
      REPLACE=1
      shift
      ;;
    --packages)
      pnix_cli_require_arg "$@"
      PACKAGES="${2:-}"
      shift 2
      ;;
    --repos)
      pnix_cli_require_arg "$@"
      HAS_REPOS=1
      REPOS_RAW="${REPOS_RAW:+$REPOS_RAW$'\n'}${2:-}"
      shift 2
      ;;
    --from-file)
      pnix_cli_require_arg "$@"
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

if [ "$DRY_RUN" -eq 1 ]; then
  pnix_workspace_ensure --best-effort --no-token
else
  pnix_workspace_ensure || exit 1
fi

NAME="${POSITIONAL[0]:-}"
[ -n "$NAME" ] || {
  log_err_t msg.profile_missing_name
  exit 1
}

PACKAGE_LIST=()
pnix_cli_collect_packages PACKAGE_LIST "$PACKAGES" "$FROM_FILE" "${POSITIONAL[@]:1}" || exit 1

if [ ${#PACKAGE_LIST[@]} -eq 0 ] && [ "$ALLOW_EMPTY" -eq 0 ]; then
  log_err_t msg.profile_no_packages
  exit 1
fi

export PNIX_APPLY_YES="$ASSUME_YES"
export PNIX_APPLY_DRY_RUN="$DRY_RUN"
export PNIX_APPLY_NO_BACKUP="$NO_BACKUP"
export PNIX_APPLY_HAS_REPOS="$HAS_REPOS"
export PNIX_APPLY_REPOS="$REPOS_RAW"
MODE="merge"
[ "$REPLACE" -eq 1 ] && MODE="replace"
pnix_profile_apply "$MODE" "$NAME" "${PACKAGE_LIST[@]}" || exit 1

if [ "$DRY_RUN" -eq 0 ] && [ "$NO_INSTALL" -eq 0 ]; then
  if [ "$ASSUME_YES" -eq 1 ]; then
    pnix_profile_prompt_install --yes "$NAME" || exit 1
  else
    pnix_profile_prompt_install "$NAME" || exit 1
  fi
fi
