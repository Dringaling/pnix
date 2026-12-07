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

# Block Case C/D before running hooks or touching system state.
_pnix_check_other_user_remove() {
  local pkg=""
  if backend_pkg_is_installed "$PKG_NAME" && pnix_pkg_is_other_user "$PKG_NAME"; then
    pnix_log_other_user_refusal "$PKG_NAME"
    exit 1
  fi
  while IFS= read -r pkg; do
    [ -n "$pkg" ] || continue
    case "$pkg" in
      "${PKG_NAME}-r"[0-9]*)
        if pnix_pkg_is_other_user "$pkg"; then
          pnix_log_other_user_refusal "$pkg"
          exit 1
        fi
        ;;
    esac
  done < <(
    {
      backend_manual_pkg_names
      backend_installed_pkg_names
    } | sort -u
  )
}

pnix_driver_remove_main() {
  local backend="$1"
  shift

  if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    show_help "$(basename "$0")"
    return 0
  fi

  CONF_FILE=""
  BACKEND_FLAGS=()

  while [[ $# -gt 0 ]]; do
    case "$1" in
      -h | --help)
        show_help "$(basename "$0")"
        return 0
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
    return 1
  fi

  if [ ! -f "$CONF_FILE" ]; then
    log_err_t msg.profile_not_found_2 "$CONF_FILE"
    return 1
  fi

  pnix_reject_recursive_flags "$backend" "${BACKEND_FLAGS[@]}" || return 1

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
    return 1
  fi

  PKG_TOKEN="$(pnix_token)" || {
    log_err_t msg.no_ownership_token_in_run_pnix "$(pnix_state_file)"
    return 1
  }
  PKG_NAME="$(pnix_pkg_name "$NAME" "$PKG_TOKEN")" || {
    log_err_t msg.has_an_invalid_name_use_lowercase "$CONF_FILE"
    return 1
  }

  _pnix_check_other_user_remove

  log_info_t msg.profile_metapackage "$(basename "$CONF_FILE")" "$PKG_NAME"

  # final_cleanup runs on every exit; the composed trap also removes TMP_DIR.
  trap pnix_hook_exit_trap EXIT
  trap 'exit 130' INT TERM HUP

  pnix_hook_run pre_remove remove remove

  # Test hook: simulate a backend failure.
  if [ "${MOCK_BACKEND_FAIL:-0}" = "1" ]; then
    log_err_t msg.simulated_backend_failure_mock_backend_fail
    return 1
  fi

  if backend_pkg_is_installed "$PKG_NAME"; then
    log_info_t msg.removing_metapackage "$PKG_NAME"
    backend_remove_pkgs "${BACKEND_FLAGS[@]}" "$PKG_NAME"
    log_info_t msg.removed "$PKG_NAME"
  else
    log_info_t msg.metapackage_is_not_installed_skipping_removal "$PKG_NAME"
  fi

  # Pre-requisite helpers are installed stage 1..N, so remove them in reverse
  # order. Discover them by name: the profile may have changed since install.
  local helper pkg
  while IFS= read -r helper; do
    [ -n "$helper" ] || continue
    if pnix_pkg_is_other_user "$helper"; then
      pnix_log_other_user_refusal "$helper"
      return 1
    fi
    log_info_t msg.removing_pre_requisite_metapackage "$helper"
    backend_remove_pkgs "${BACKEND_FLAGS[@]}" "$helper" || {
      log_err_t msg.failed_to_remove_pre_requisite_metapackage "$helper"
      return 1
    }
    pnix_record_del "$helper" || log_warn_t msg.cannot_drop_the_build_record_for "$helper"
  done < <(
    backend_manual_pkg_names | while IFS= read -r pkg; do
      [ -n "$pkg" ] || continue
      case "$pkg" in
        "$PKG_NAME"-r[0-9]*)
          printf '%s\t%s\n' "${pkg##*-r}" "$pkg"
          ;;
      esac
    done | sort -rn | cut -f2
  )

  pnix_record_del "$PKG_NAME" || log_warn_t msg.cannot_drop_the_build_record_for "$PKG_NAME"

  pnix_hook_run post_remove remove remove

  log_info_t msg.profile_removed_successfully "${PKG_NAME}"
}
