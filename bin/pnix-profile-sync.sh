#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix-profile-sync - compare local profile forks with upstream.

set -Eeuo pipefail

PNIX_ROOT="$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

# shellcheck source=../utils/bootstrap.sh
. "${PNIX_ROOT}/utils/bootstrap.sh"
pnix_bootstrap_frontend
# shellcheck source=../utils/profile.sh
. "${PNIX_ROOT}/utils/profile.sh"
# shellcheck source=../utils/profile-sync.sh
. "${PNIX_ROOT}/utils/profile-sync.sh"
# shellcheck source=../utils/profile-picker.sh
. "${PNIX_ROOT}/utils/profile-picker.sh"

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
PLAIN=0
NO_INSTALL=0
ASSUME_YES=0
ASSUME_NO=0
NAMES=()

while [ "$#" -gt 0 ]; do
  case "$1" in
    --check) CHECK=1 ;;
    --diff) DIFF=1 ;;
    --take-upstream) TAKE=1 ;;
    --plain) PLAIN=1 ;;
    --no-install) NO_INSTALL=1 ;;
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

if [ "$CHECK" -eq 1 ] || [ "$DIFF" -eq 1 ]; then
  pnix_workspace_ensure --best-effort --no-token
else
  pnix_workspace_ensure || exit 1
fi

pnix_cli_resolve_yes_no ASSUME_YES ASSUME_NO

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

sync_reinstall_enabled_batch() {
  local -a enabled_names=("$@")
  local csv install_bin
  [ "${#enabled_names[@]}" -gt 0 ] || return 0
  [ "$NO_INSTALL" -eq 0 ] || return 0
  [ "$ASSUME_NO" -eq 0 ] || return 0
  pnix_is_interactive || return 0

  if [ "${#enabled_names[@]}" -eq 1 ]; then
    pnix_profile_prompt_install "${enabled_names[0]}" "msg.tip_run_pnix_install_to_apply" || return 1
    return 0
  fi

  csv="$(printf '%s\n' "${enabled_names[@]}" | paste -sd, - | sed 's/,/, /g')"
  if ! pnix_ui_confirm --default no \
    --prompt "$(pnix_msg msg.sync_reinstall_confirm "$csv")"; then
    return 0
  fi
  install_bin="${PNIX_INSTALL_BIN:-${PNIX_ROOT}/bin/pnix-install.sh}"
  "$install_bin" -y "${enabled_names[@]}"
}

# Interactive --take-upstream without explicit profile names on a TTY.
if [ "$TAKE" -eq 1 ] && [ ${#NAMES[@]} -eq 0 ] && [ "$ALL" -eq 0 ]; then
  if pnix_is_interactive && pnix_ui_enabled; then
    mapfile -t ALL_LOCAL < <(pnix_sync_local_names)
    if [ ${#ALL_LOCAL[@]} -eq 0 ]; then
      log_info_t msg.sync_no_profiles
      exit 0
    fi
    ACTIONABLE_NAMES=()
    SYNC_STATE_FILE="$(mktemp "${TMPDIR:-/tmp}/pnix-sync-states.XXXXXX")"
    SYNC_CAND_FILE="$(mktemp "${TMPDIR:-/tmp}/pnix-sync-cands.XXXXXX")"
    trap 'rm -f "${SYNC_CAND_FILE:-}" "${SYNC_STATE_FILE:-}"' EXIT
    for name in "${ALL_LOCAL[@]}"; do
      st="$(pnix_sync_classify "$name" || true)"
      [ -n "$st" ] || st="unknown"
      printf '%s\t%s\n' "$name" "$st" >> "$SYNC_STATE_FILE"
      case "$st" in
        upstream-changed | both-changed) ACTIONABLE_NAMES+=("$name") ;;
      esac
    done
    if [ ${#ACTIONABLE_NAMES[@]} -eq 0 ]; then
      log_info_t msg.sync_nothing_actionable
      exit 0
    fi
    printf '%s\n' "${ACTIONABLE_NAMES[@]}" > "$SYNC_CAND_FILE"
    if PICKED="$(pnix_pick_profiles --candidates-file "$SYNC_CAND_FILE" --sync-state-file "$SYNC_STATE_FILE" --frontend profile-sync --multi \
      --prompt "$(pnix_msg msg.sync_pick_take_prompt)")"; then
      mapfile -t NAMES <<< "$PICKED"
    else
      PICK_RC=$?
      rm -f "$SYNC_CAND_FILE" "$SYNC_STATE_FILE"
      if [ "$PICK_RC" -eq 2 ]; then
        log_info_t msg.ui_cancelled
        exit 0
      fi
      exit 0
    fi
    rm -f "$SYNC_CAND_FILE" "$SYNC_STATE_FILE"
  else
    log_err_t msg.sync_requires_selection
    exit 1
  fi
fi

# Interactive bare mode (no --check, --diff, --take-upstream, --plain) on a TTY.
INTERACTIVE_MENU=0
if [ "$CHECK" -eq 0 ] && [ "$DIFF" -eq 0 ] && [ "$TAKE" -eq 0 ] \
  && [ "$PLAIN" -eq 0 ] && pnix_is_interactive && pnix_ui_enabled; then
  INTERACTIVE_MENU=1
fi

if [ "$INTERACTIVE_MENU" -eq 1 ]; then
  if [ ${#NAMES[@]} -eq 0 ] || [ "$ALL" -eq 1 ]; then
    mapfile -t ALL_LOCAL < <(pnix_sync_local_names)
    if [ ${#ALL_LOCAL[@]} -eq 0 ]; then
      log_info_t msg.sync_no_profiles
      exit 0
    fi
    SYNC_STATE_FILE="$(mktemp "${TMPDIR:-/tmp}/pnix-sync-states.XXXXXX")"
    trap 'rm -f "${SYNC_STATE_FILE:-}"' EXIT
    for name in "${ALL_LOCAL[@]}"; do
      st="$(pnix_sync_classify "$name" || true)"
      [ -n "$st" ] || st="unknown"
      printf '%s\t%s\n' "$name" "$st" >> "$SYNC_STATE_FILE"
      log_info_t msg.message_2 "$(sync_status_label "$name" "$st")"
    done
    if PICKED="$(pnix_pick_profiles --source local --sync-state-file "$SYNC_STATE_FILE" --frontend profile-sync --multi \
      --prompt "$(pnix_msg msg.sync_pick_prompt)" \
      --header "$(pnix_msg msg.list_pick_header)")"; then
      rm -f "$SYNC_STATE_FILE"
      mapfile -t NAMES <<< "$PICKED"
    else
      PICK_RC=$?
      rm -f "$SYNC_STATE_FILE"
      if [ "$PICK_RC" -eq 2 ]; then
        log_info_t msg.ui_cancelled
        exit 0
      fi
      log_info_t msg.sync_no_profiles
      exit 0
    fi
  fi

  act_diff="$(pnix_msg msg.sync_action_diff)"
  act_take="$(pnix_msg msg.sync_action_take)"
  act_edit="$(pnix_msg msg.sync_action_edit)"
  act_cancel="$(pnix_msg msg.sync_action_cancel)"
  choice="$(pnix_ui_menu --with-desc \
    --header "$(pnix_msg msg.sync_action_header "${#NAMES[@]}")" \
    -- \
    "${act_diff}"$'\t'"$(pnix_msg msg.sync_action_diff_desc)" \
    "${act_take}"$'\t'"$(pnix_msg msg.sync_action_take_desc)" \
    "${act_edit}"$'\t'"$(pnix_msg msg.sync_action_edit_desc)" \
    "${act_cancel}"$'\t'"$(pnix_msg msg.sync_action_cancel_desc)")" || exit 0
  case "$choice" in
    "$act_diff") DIFF=1 ;;
    "$act_take") TAKE=1 ;;
    "$act_edit")
      edit_bin="${PNIX_EDIT_BIN:-${PNIX_ROOT}/bin/pnix-edit.sh}"
      rc=0
      if [ ${#NAMES[@]} -eq 1 ]; then
        "$edit_bin" "${NAMES[0]}" || rc=$?
      else
        for name in "${NAMES[@]}"; do
          "$edit_bin" --no-install "$name" || rc=1
        done
      fi
      exit "$rc"
      ;;
    *)
      exit 0
      ;;
  esac
fi

if [ ${#NAMES[@]} -eq 0 ] || [ "$ALL" -eq 1 ]; then
  mapfile -t NAMES < <(pnix_sync_local_names)
fi
if [ ${#NAMES[@]} -eq 0 ]; then
  log_info_t msg.sync_no_profiles
  exit 0
fi

ACTIONABLE=0
ERRORS=0
TAKEN_ENABLED=()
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
        log_info_t msg.message_2 "$label"
        ;;
    esac
    continue
  fi

  if [ "$TAKE" -eq 1 ]; then
    case "$status" in
      upstream-changed | both-changed) ;;
      *)
        log_info_t msg.message_2 "$label"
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
    if pnix_sync_take_upstream "$name"; then
      if pnix_profile_is_enabled "$name"; then
        TAKEN_ENABLED+=("$name")
      fi
    else
      ERRORS=1
    fi
    continue
  fi

  log_info_t msg.message_2 "$label"
done

if [ "$TAKE" -eq 1 ] && [ "${#TAKEN_ENABLED[@]}" -gt 0 ]; then
  if ! sync_reinstall_enabled_batch "${TAKEN_ENABLED[@]}"; then
    ERRORS=1
  fi
fi

if [ "$CHECK" -eq 1 ] && [ "$ACTIONABLE" -eq 1 ]; then
  exit 1
fi
[ "$ERRORS" -eq 0 ] || exit 1
exit 0
