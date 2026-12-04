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

DESC=""
TAGS=""
PACKAGES=""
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
      DESC="${2:-}"
      shift 2
      ;;
    --tags)
      TAGS="${2:-}"
      shift 2
      ;;
    --packages)
      PACKAGES="${2:-}"
      shift 2
      ;;
    --from-file)
      FROM_FILE="${2:-}"
      shift 2
      ;;
    --template)
      TEMPLATE="${2:-}"
      shift 2
      ;;
    --hooks-template)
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

CONF="$(pnix_profile_conf "$NAME")"
HOOKS="$(pnix_profile_hooks "$NAME")"
LINK="$(pnix_local_profiles_dir)/${NAME}"

if [ "$DRY_RUN" -eq 1 ]; then
  log_info_t msg.profile_dry_run "$CONF"
  printf '%s\n' "${PACKAGE_LIST[@]}"
  exit 0
fi

CREATE_ARGS=("$NAME")
[ -n "$DESC" ] && CREATE_ARGS+=(--desc "$DESC")
[ -n "$TAGS" ] && CREATE_ARGS+=(--tags "$TAGS")
[ -n "$TEMPLATE" ] && CREATE_ARGS+=(--template "$TEMPLATE")
[ -n "$HOOKS_TEMPLATE" ] && CREATE_ARGS+=(--hooks-template "$HOOKS_TEMPLATE")
[ "$VARIANT" != "full" ] && CREATE_ARGS+=(--variant "$VARIANT")
[ "$NO_ENABLE" -eq 1 ] && CREATE_ARGS+=(--no-enable)
[ -n "$LOCAL_LINK" ] && CREATE_ARGS+=(--local-link "$LOCAL_LINK")

pnix_profile_create "${CREATE_ARGS[@]}" || exit 1
if [ ${#PACKAGE_LIST[@]} -gt 0 ]; then
  pnix_profile_write_deps "$CONF" replace "${PACKAGE_LIST[@]}" || exit 1
fi

if [ "$QUIET" -eq 0 ]; then
  log_info_t msg.profile_created "$CONF"
  log_info_t msg.profile_hooks "$HOOKS"
  [ "$NO_ENABLE" -eq 0 ] && log_info_t msg.profile_linked "$LINK"
  [ ${#PACKAGE_LIST[@]} -gt 0 ] && log_info_t msg.profile_written "${#PACKAGE_LIST[@]}" "$CONF"
fi

if [ "$EDIT" -eq 1 ]; then
  "${PNIX_ROOT}/bin/pnix-edit.sh" "$NAME" || log_warn_t msg.editor_exited_with_an_error
fi

if [ "$NO_INSTALL" -eq 0 ]; then
  if [ "$ASSUME_YES" -eq 1 ] || pnix_ui_confirm --default no --prompt "$(pnix_msg msg.profile_install_now "$NAME")"; then
    "${PNIX_INSTALL_BIN:-${PNIX_ROOT}/bin/pnix-install.sh}" -y "$NAME"
  fi
fi
