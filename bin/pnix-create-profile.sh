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
# shellcheck source=../utils/tag-picker.sh
. "${PNIX_ROOT}/utils/tag-picker.sh"

pnix_header_show "$@"
pnix_self_update_autocheck "$@"

DESC=""
TAGS=""
HAS_TAGS=0
PACKAGES=""
REPOS_RAW=""
FROM_FILE=""
TEMPLATE=""
HOOKS_TEMPLATE=""
VARIANT="full"
NO_ENABLE=0
LOCAL_LINK=""
ALLOW_EMPTY=0
EDIT=0
QUIET=0
ASSUME_YES=0
DRY_RUN=0
NO_INSTALL=0
POSITIONAL=()

while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    --desc)
      pnix_cli_require_arg "$@"
      DESC="${2:-}"
      shift 2
      ;;
    --tags)
      pnix_cli_require_arg "$@"
      HAS_TAGS=1
      TAGS="${2:-}"
      shift 2
      ;;
    --packages)
      pnix_cli_require_arg "$@"
      PACKAGES="${2:-}"
      shift 2
      ;;
    --repos)
      pnix_cli_require_arg "$@"
      REPOS_RAW="${REPOS_RAW:+$REPOS_RAW$'\n'}${2:-}"
      shift 2
      ;;
    --from-file)
      pnix_cli_require_arg "$@"
      FROM_FILE="${2:-}"
      shift 2
      ;;
    --template)
      pnix_cli_require_arg "$@"
      TEMPLATE="${2:-}"
      shift 2
      ;;
    --hooks-template)
      pnix_cli_require_arg "$@"
      HOOKS_TEMPLATE="${2:-}"
      shift 2
      ;;
    --full)
      VARIANT="full"
      shift
      ;;
    --min | --minimal)
      VARIANT="minimal"
      shift
      ;;
    --no-enable)
      NO_ENABLE=1
      shift
      ;;
    --local-link)
      pnix_cli_require_arg "$@"
      LOCAL_LINK="${2:-}"
      shift 2
      ;;
    --allow-empty)
      ALLOW_EMPTY=1
      shift
      ;;
    --edit)
      EDIT=1
      shift
      ;;
    -q | --quiet)
      QUIET=1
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
if [ -z "$NAME" ]; then
  if [ "${PNIX_NO_PROMPT:-0}" = "1" ]; then
    log_err_t msg.profile_missing_name
    exit 1
  fi
  NAME="$(pnix_ui_ask --prompt "$(pnix_msg msg.profile_name_prompt)")" || exit 1
fi

conf_name_is_valid "$NAME" || {
  log_err_t msg.profile_invalid_name "$NAME"
  exit 1
}

PACKAGE_LIST=()
pnix_cli_collect_packages PACKAGE_LIST "$PACKAGES" "$FROM_FILE" "${POSITIONAL[@]:1}" || exit 1

if [ ${#PACKAGE_LIST[@]} -eq 0 ] && [ "$ALLOW_EMPTY" -eq 0 ]; then
  log_err_t msg.profile_no_packages
  exit 1
fi

REPO_LIST=()
if [ -n "$REPOS_RAW" ]; then
  mapfile -t REPO_LIST < <(pnix_profile_normalize_repos "$REPOS_RAW")
fi

if [ "$HAS_TAGS" -eq 1 ]; then
  if [ -z "${TAGS//[[:space:],]/}" ]; then
    log_err_t msg.profile_tags_required
    exit 1
  fi
  pnix_tags_validate "$TAGS" 1 6 || exit 1
else
  if pnix_is_interactive && pnix_ui_enabled; then
    TAGS="$(pnix_pick_tags)" || {
      log_info_t msg.ui_cancelled
      exit 1
    }
    pnix_tags_validate "$TAGS" 1 6 || exit 1
  else
    log_err_t msg.profile_tags_required
    exit 1
  fi
fi

CONF="$(pnix_profile_conf "$NAME")"
HOOKS="$(pnix_profile_hooks "$NAME")"
LINK="$(pnix_local_profiles_dir)/${NAME}"

if [ "$DRY_RUN" -eq 1 ]; then
  log_info_t msg.profile_dry_run "$CONF"
  printf '%s\n' "${PACKAGE_LIST[@]}"
  if [ "${#REPO_LIST[@]}" -gt 0 ]; then
    printf 'REPOS: %s\n' "${REPO_LIST[*]}"
  fi
  exit 0
fi

pnix_profile_create "$NAME" "$DESC" "$TAGS" "$TEMPLATE" "$HOOKS_TEMPLATE" "$VARIANT" "$NO_ENABLE" "$LOCAL_LINK" || exit 1
if [ ${#PACKAGE_LIST[@]} -gt 0 ]; then
  pnix_profile_write_deps "$CONF" replace "${PACKAGE_LIST[@]}" || exit 1
fi
if [ ${#REPO_LIST[@]} -gt 0 ]; then
  pnix_profile_write_repos "$CONF" replace "${REPO_LIST[@]}" || exit 1
fi

if [ "$QUIET" -eq 0 ]; then
  log_info_t msg.profile_created "$CONF"
  log_info_t msg.profile_hooks "$HOOKS"
  [ "$NO_ENABLE" -eq 0 ] && log_info_t msg.profile_linked "$LINK"
  [ ${#PACKAGE_LIST[@]} -gt 0 ] && log_info_t msg.profile_written "${#PACKAGE_LIST[@]}" "$CONF"
fi

if [ "$EDIT" -eq 1 ]; then
  "${PNIX_ROOT}/bin/pnix-edit.sh" --no-install "$NAME" || log_warn_t msg.editor_exited_with_an_error
fi

if [ "$NO_INSTALL" -eq 0 ]; then
  if [ "$ASSUME_YES" -eq 1 ]; then
    pnix_profile_prompt_install --yes "$NAME" || exit 1
  else
    pnix_profile_prompt_install "$NAME" || exit 1
  fi
fi
