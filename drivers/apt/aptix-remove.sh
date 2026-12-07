#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

# ------------------------------------------------------------------------------
# 1. LOCATE PROJECT ROOT & LOAD LIBRARIES
# ------------------------------------------------------------------------------
SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
  DIR="$(cd -P "$(dirname "$SOURCE")" > /dev/null 2>&1 && pwd)"
  SOURCE="$(readlink "$SOURCE")"
  [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
PNIX_ROOT="$(cd -P "$(dirname "$SOURCE")/../.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

. "${PNIX_ROOT}/utils/detect.sh"
. "${PNIX_ROOT}/utils/common.sh"

pnix_detect_env
pnix_trap_errors
pnix_mark_backend_called "$(basename "$0" .sh)"

# ------------------------------------------------------------------------------
# 2. HELP
# ------------------------------------------------------------------------------
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help "$(basename "$0")"
  exit 0
fi

# ------------------------------------------------------------------------------
# 3. ARGUMENT PARSING
# ------------------------------------------------------------------------------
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

pnix_reject_recursive_flags apt "${BACKEND_FLAGS[@]}" || exit 1

# ------------------------------------------------------------------------------
# 4. LOAD PROFILE
# ------------------------------------------------------------------------------
unset -f post_remove 2> /dev/null || true

HOOKS=""
HOOKS_DISABLE=""
NAME=""

. "$CONF_FILE"

# Hooks: --no-hooks wins over HOOKS=false; missing/empty keeps them enabled.
HOOKS_DISABLED_REASON=""
if ! pnix_hooks_setting_valid "${HOOKS:-}"; then
  log_warn_t msg.invalid_hooks_in_hooks_stay_enabled "${HOOKS}" "$CONF_FILE"
fi
if ! pnix_hooks_enabled "${HOOKS:-true}"; then
  if [ "${PNIX_NO_HOOKS:-0}" = "1" ]; then
    HOOKS_DISABLED_REASON="--no-hooks"
  else
    HOOKS_DISABLED_REASON="HOOKS=false"
  fi
  if pnix_conf_has_hooks "$CONF_FILE"; then
    log_warn_t msg.hooks_disabled_for_post_remove_will "${HOOKS_DISABLED_REASON}" "${NAME:-$CONF_FILE}"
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

pkg_is_installed() {
  local target="$1" p="" st=""
  while IFS=$'\t' read -r p st; do
    st="${st// /}"
    if [ "$p" = "$target" ] && [ "$st" = "ii" ]; then
      return 0
    fi
  done < <(dpkg-query -W -f='${Package}\t${db:Status-Abbrev}\n' 2> /dev/null || true)
  return 1
}

# Block Case C/D before running hooks or touching system state.
check_other_user_remove() {
  local p="" st=""
  if pkg_is_installed "$PKG_NAME" && pnix_pkg_is_other_user "$PKG_NAME"; then
    pnix_log_other_user_refusal "$PKG_NAME"
    exit 1
  fi
  while IFS=$'\t' read -r p st; do
    st="${st// /}"
    [ -n "$p" ] && [ "$st" = "ii" ] || continue
    case "$p" in
      "${PKG_NAME}-r"[0-9]*)
        if pnix_pkg_is_other_user "$p"; then
          pnix_log_other_user_refusal "$p"
          exit 1
        fi
        ;;
    esac
  done < <(dpkg-query -W -f='${Package}\t${db:Status-Abbrev}\n' 2> /dev/null || true)
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    case "$p" in
      "${PKG_NAME}-r"[0-9]*)
        if pnix_pkg_is_other_user "$p"; then
          pnix_log_other_user_refusal "$p"
          exit 1
        fi
        ;;
    esac
  done < <(apt-mark showmanual 2> /dev/null || true)
}

check_other_user_remove

log_info_t msg.profile_metapackage "$(basename "$CONF_FILE")" "$PKG_NAME"

# final_cleanup runs on every exit; the composed trap also removes TMP_DIR.
trap pnix_hook_exit_trap EXIT
trap 'exit 130' INT TERM HUP

pnix_hook_run pre_remove remove remove

# ------------------------------------------------------------------------------
# 5. REMOVE METAPACKAGE
# ------------------------------------------------------------------------------
if pkg_is_installed "$PKG_NAME"; then
  log_info_t msg.removing_metapackage "$PKG_NAME"
  elevate apt-get purge -y "${BACKEND_FLAGS[@]}" "$PKG_NAME"
  log_info_t msg.removed "$PKG_NAME"
else
  log_info_t msg.metapackage_is_not_installed_skipping_removal "$PKG_NAME"
fi

# Pre-requisite helpers are installed stage 1..N, so remove them in reverse
# order. Discover them by name: the profile may have changed since install.
while IFS= read -r helper; do
  [ -n "$helper" ] || continue
  if pnix_pkg_is_other_user "$helper"; then
    pnix_log_other_user_refusal "$helper"
    exit 1
  fi
  log_info_t msg.removing_pre_requisite_metapackage "$helper"
  elevate apt-get purge -y "${BACKEND_FLAGS[@]}" "$helper" || {
    log_err_t msg.failed_to_remove_pre_requisite_metapackage "$helper"
    exit 1
  }
  pnix_record_del "$helper" || log_warn_t msg.cannot_drop_the_build_record_for "$helper"
done < <(
  apt-mark showmanual 2> /dev/null | while IFS= read -r pkg; do
    [ -n "$pkg" ] || continue
    case "$pkg" in
      "$PKG_NAME"-r[0-9]*)
        printf '%s\t%s\n' "${pkg##*-r}" "$pkg"
        ;;
    esac
  done | sort -rn | cut -f2
)

pnix_record_del "$PKG_NAME" || log_warn_t msg.cannot_drop_the_build_record_for "$PKG_NAME"

# ------------------------------------------------------------------------------
# 6. POST-REMOVE HOOK
# ------------------------------------------------------------------------------
pnix_hook_run post_remove remove remove

log_info_t msg.profile_removed_successfully "${PKG_NAME}"
