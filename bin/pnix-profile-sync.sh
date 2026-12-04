#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix-profile-sync - compare local profile forks with upstream.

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
# shellcheck source=../utils/profile.sh
. "${PNIX_ROOT}/utils/profile.sh"
# shellcheck source=../utils/profile-sync.sh
. "${PNIX_ROOT}/utils/profile-sync.sh"

pnix_detect_env
pnix_trap_errors
pnix_header_show "$@"
pnix_self_update_autocheck "$@"
pnix_require_nonroot || exit 1

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help "$(basename "$0")"
  exit 0
fi

CHECK=0
DIFF=0
TAKE=0
ALL=0
ASSUME_YES=0
ASSUME_NO=0
NAMES=()

while [ "$#" -gt 0 ]; do
  case "$1" in
    --check) CHECK=1 ;;
    --diff) DIFF=1 ;;
    --take-upstream) TAKE=1 ;;
    -a | --all) ALL=1 ;;
    -y | --yes | --assume-yes | --no-confirm) ASSUME_YES=1 ;;
    --assume-no) ASSUME_NO=1 ;;
    --keep-local) ;;
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    -*)
      log_err_t msg.unknown_option "$1"
      exit 1
      ;;
    *)
      NAMES+=("$1")
      ;;
  esac
  shift
done

if [ "$ASSUME_YES" -eq 1 ] && [ "$ASSUME_NO" -eq 1 ]; then
  log_warn_t msg.y_yes_assume_yes_no_confirm
fi
if [ "$ASSUME_NO" -eq 1 ]; then
  ASSUME_YES=0
fi
if [ "$TAKE" -eq 1 ] && [ ${#NAMES[@]} -eq 0 ] && [ "$ALL" -eq 0 ]; then
  log_err_t msg.sync_requires_selection
  exit 1
fi
if [ ${#NAMES[@]} -eq 0 ] || [ "$ALL" -eq 1 ]; then
  mapfile -t NAMES < <(pnix_sync_local_names)
fi
if [ ${#NAMES[@]} -eq 0 ]; then
  log_info_t msg.sync_no_profiles
  exit 0
fi

sync_status_label() {
  local name="$1" status="$2"
  case "$status" in
    up-to-date) pnix_msg msg.sync_up_to_date "$name" ;;
    local-changed) pnix_msg msg.sync_local_changed "$name" ;;
    upstream-changed) pnix_msg msg.sync_upstream_changed "$name" ;;
    both-changed) pnix_msg msg.sync_both_changed "$name" ;;
    removed) pnix_msg msg.sync_removed "$name" ;;
    unknown) pnix_msg msg.sync_unknown "$name" ;;
    *) pnix_msg msg.sync_skipped "$name" ;;
  esac
}

ACTIONABLE=0
ERRORS=0
for name in "${NAMES[@]}"; do
  local_dir="$(pnix_sync_local_dir "$name")"
  if [ ! -d "$local_dir" ]; then
    log_err_t msg.sync_invalid_name "$name"
    ERRORS=1
    continue
  fi
  status="$(pnix_sync_classify "$name" || true)"
  [ -n "$status" ] || status="unknown"
  label="$(sync_status_label "$name" "$status")"

  if [ "$CHECK" -eq 1 ]; then
    printf '%s\t%s\n' "$name" "$label"
    case "$status" in
      upstream-changed | both-changed | removed) ACTIONABLE=1 ;;
    esac
    continue
  fi

  if [ "$DIFF" -eq 1 ]; then
    case "$status" in
      upstream-changed | both-changed)
        log_info_t msg.sync_diff_header "$name"
        pnix_sync_diff "$name"
        ;;
      removed)
        log_info_t msg.sync_removed "$name"
        ;;
      *)
        log_info_t "$label"
        ;;
    esac
    continue
  fi

  if [ "$TAKE" -eq 1 ]; then
    case "$status" in
      upstream-changed | both-changed) ;;
      *)
        log_info_t "$label"
        continue
        ;;
    esac
    if [ "$ASSUME_NO" -eq 1 ]; then
      log_info_t msg.sync_skipped "$name"
      continue
    fi
    if [ "$ASSUME_YES" -ne 1 ]; then
      pnix_ui_confirm --default no --prompt "$(pnix_msg msg.sync_take_confirm "$name" "$label")" || {
        log_info_t msg.sync_skipped "$name"
        continue
      }
    fi
    if ! pnix_sync_take_upstream "$name"; then
      ERRORS=1
    fi
    continue
  fi

  log_info_t "$label"
done

if [ "$CHECK" -eq 1 ] && [ "$ACTIONABLE" -eq 1 ]; then
  exit 1
fi
[ "$ERRORS" -eq 0 ] || exit 1
exit 0
