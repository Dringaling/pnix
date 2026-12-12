#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Shared backend-neutral driver logic for *ix-remove.sh.

[ -n "${_PNIX_DRIVER_REMOVE_LOADED:-}" ] && return 0
_PNIX_DRIVER_REMOVE_LOADED=1

# shellcheck source=ownership.sh
. "${BASH_SOURCE[0]%/*}/ownership.sh"
# shellcheck source=hook.sh
. "${BASH_SOURCE[0]%/*}/hook.sh"

# Print installed "<pkg>-rN" stage helpers of <pkg>, highest stage first.
# Both manual and automatic packages are scanned: the backend can flag a
# helper automatic, and a manual-only scan would leave it behind.
_pnix_installed_stage_helpers() {
  local pkg="${1:-}" helper
  [ -n "$pkg" ] || return 0
  {
    backend_manual_pkg_names
    backend_installed_pkg_names
  } | sort -u | while IFS= read -r helper; do
    case "$helper" in
      "$pkg"-r[0-9]*) printf '%s\t%s\n' "${helper##*-r}" "$helper" ;;
    esac
  done | sort -rn | cut -f2
}

# Block Case C/D before running hooks or touching system state.
_pnix_check_other_user_remove() {
  local pkg=""
  if backend_pkg_is_installed "$PKG_NAME" && pnix_pkg_is_other_user "$PKG_NAME"; then
    pnix_log_other_user_refusal "$PKG_NAME"
    exit 1
  fi
  while IFS= read -r pkg; do
    [ -n "$pkg" ] || continue
    if pnix_pkg_is_other_user "$pkg"; then
      pnix_log_other_user_refusal "$pkg"
      exit 1
    fi
  done < <(_pnix_installed_stage_helpers "$PKG_NAME")
}

pnix_driver_remove_main() {
  local backend="$1"
  shift

  if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    show_help "$(basename "$0")"
    exit 0
  fi

  CONF_FILE=""
  BACKEND_FLAGS=()

  while [[ $# -gt 0 ]]; do
    case "$1" in
      -h | --help)
        show_help "$(basename "$0")"
        exit 0
        ;;
      --no-hooks)
        export PNIX_NO_HOOKS=1
        shift
        ;;
      --)
        shift
        BACKEND_FLAGS=("$@")
        break
        ;;
      -*)
        BACKEND_FLAGS+=("$1")
        shift
        ;;
      *)
        if [ -z "$CONF_FILE" ]; then
          CONF_FILE="$1"
        else
          BACKEND_FLAGS+=("$1")
        fi
        shift
        ;;
    esac
  done

  if [ -z "$CONF_FILE" ]; then
    log_err_t msg.no_profile_given
    exit 1
  fi

  if [ ! -f "$CONF_FILE" ]; then
    log_err_t msg.profile_not_found_2 "$CONF_FILE"
    exit 1
  fi

  pnix_reject_recursive_flags "$backend" "${BACKEND_FLAGS[@]}" || exit 1

  unset -f post_remove 2> /dev/null || true

  HOOKS=""
  # shellcheck disable=SC2034
  HOOKS_DISABLE=""
  NAME=""

  # shellcheck source=/dev/null
  . "$CONF_FILE"

  # Hooks: --no-hooks wins over HOOKS=false; missing/empty keeps them enabled.
  local hooks_disabled_reason=""
  if ! pnix_hooks_setting_valid "${HOOKS:-}"; then
    log_warn_t msg.invalid_hooks_in_hooks_stay_enabled "${HOOKS}" "$CONF_FILE"
  fi
  if ! pnix_hooks_enabled "${HOOKS:-true}"; then
    if [ "${PNIX_NO_HOOKS:-0}" = "1" ]; then
      hooks_disabled_reason="--no-hooks"
    else
      hooks_disabled_reason="HOOKS=false"
    fi
    if pnix_conf_has_hooks "$CONF_FILE"; then
      log_warn_t msg.hooks_disabled_for_post_remove_will "${hooks_disabled_reason}" "${NAME:-$CONF_FILE}"
    fi
  else
    # Optional hooks live next to the profile: <name>-hooks.sh.
    pnix_load_conf_hooks "$CONF_FILE" || true
  fi

  if [ -z "${NAME:-}" ]; then
    log_err_t msg.is_missing_name "$CONF_FILE"
    exit 1
  fi

  PKG_TOKEN="$(pnix_token)" || {
    log_err_t msg.no_ownership_token_in_run_pnix "$(pnix_state_file)"
    exit 1
  }
  PKG_NAME="$(pnix_pkg_name "$NAME" "$PKG_TOKEN")" || {
    log_err_t msg.has_an_invalid_name_use_lowercase "$CONF_FILE"
    exit 1
  }

  _pnix_check_other_user_remove

  local main_installed=0
  if backend_pkg_is_installed "$PKG_NAME"; then
    main_installed=1
  fi

  local -a stage_helpers=()
  mapfile -t stage_helpers < <(_pnix_installed_stage_helpers "$PKG_NAME")

  # Orphan cleanup: the main metapackage is gone but stage helpers survived a
  # failed install. Remove them without the profile's hooks, which may tear down
  # state the profile never finished installing.
  local run_hooks=true
  if [ "$main_installed" -eq 0 ] && [ "${#stage_helpers[@]}" -gt 0 ]; then
    run_hooks=false
    unset -f pre_remove post_remove final_cleanup 2> /dev/null || true
    log_warn_t msg.removing_orphan_stages_skipping_hooks "$NAME" "${stage_helpers[*]}"
  fi

  log_info_t msg.profile_metapackage "$(basename "$CONF_FILE")" "$PKG_NAME"

  # final_cleanup runs on every exit; the composed trap also removes TMP_DIR.
  trap pnix_hook_exit_trap EXIT
  trap 'exit 130' INT TERM HUP

  if [ "$run_hooks" = true ]; then
    pnix_hook_run pre_remove remove remove
  fi

  # Test hook: simulate a backend failure.
  if [ "${MOCK_BACKEND_FAIL:-0}" = "1" ]; then
    log_err_t msg.simulated_backend_failure_mock_backend_fail
    exit 1
  fi

  if [ "$main_installed" -eq 1 ]; then
    log_info_t msg.removing_metapackage "$PKG_NAME"
    backend_remove_pkgs "${BACKEND_FLAGS[@]}" "$PKG_NAME"
    log_info_t msg.removed "$PKG_NAME"
  else
    log_info_t msg.metapackage_is_not_installed_skipping_removal "$PKG_NAME"
  fi

  # Pre-requisite helpers are installed stage 1..N, so remove them in reverse
  # order. Discover them by name: the profile may have changed since install.
  local helper
  for helper in "${stage_helpers[@]}"; do
    [ -n "$helper" ] || continue
    if pnix_pkg_is_other_user "$helper"; then
      pnix_log_other_user_refusal "$helper"
      exit 1
    fi
    log_info_t msg.removing_pre_requisite_metapackage "$helper"
    backend_remove_pkgs "${BACKEND_FLAGS[@]}" "$helper" || {
      log_err_t msg.failed_to_remove_pre_requisite_metapackage "$helper"
      exit 1
    }
    pnix_record_del "$helper" || log_warn_t msg.cannot_drop_the_build_record_for "$helper"
  done

  pnix_record_del "$PKG_NAME" || log_warn_t msg.cannot_drop_the_build_record_for "$PKG_NAME"

  if [ "$run_hooks" = true ]; then
    pnix_hook_run post_remove remove remove
  fi

  log_info_t msg.profile_removed_successfully "${PKG_NAME}"
}
