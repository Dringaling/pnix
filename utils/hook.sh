#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/hook.sh - Stable facade for profile hooks.
#
# Hooks are sourced into the driver process. They must not call gum/fzf,
# pnix_ui_* or log_*_t directly; this file is the only supported surface.
# The UI wrappers inherit PNIX_UI, PNIX_UI_PICKER and PNIX_NO_PROMPT.

# Per-profile hook catalogue: <name>-hooks.<lang>.log next to the hooks file.
declare -gA PNIX_HOOK_MSG_CUR=()
declare -gA PNIX_HOOK_MSG_EN=()
PNIX_HOOK_MSG_LANG=""

# Resolve the hook language: env > .pnix.config > PNIX_LANG > en.
pnix_hook_lang() {
  local lang="${PNIX_HOOK_LANG:-}"
  [ -n "$lang" ] || lang="$(pnix_setting PNIX_HOOK_LANG "")"
  [ -n "$lang" ] || lang="$(pnix_setting PNIX_LANG en)"
  printf '%s\n' "${lang:-en}"
}

_pnix_hook_load_into() {
  local arr="$1" file="$2" line key text
  local -n target="$arr"
  [ -f "$file" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      '' | '#'*) continue ;;
    esac
    case "$line" in
      *'|'*) ;;
      *) continue ;;
    esac
    key="${line%%|*}"
    text="${line#*|}"
    case "$key" in
      hook.*) ;;
      *) continue ;;
    esac
    case "$key" in
      *[!A-Za-z0-9_.-]*) continue ;;
    esac
    # shellcheck disable=SC2034 # assigned through the nameref
    target["$key"]="$text"
  done < "$file"
  return 0
}

# Load the profile catalogue. Called before a hook runs and lazily by
# pnix_hook_msg when a hook is sourced directly.
pnix_hook_catalog_load() {
  local conf="${1:-${PNIX_CONF_FILE:-${CONF_FILE:-}}}" dir stem lang
  [ -n "$conf" ] || return 0
  dir="$(dirname "$conf")"
  stem="$(pnix_conf_stem "$conf")"
  lang="$(pnix_hook_lang)"
  PNIX_HOOK_MSG_CUR=()
  PNIX_HOOK_MSG_EN=()
  _pnix_hook_load_into PNIX_HOOK_MSG_EN "${dir}/${stem}-hooks.en.log" || true
  if [ "$lang" != "en" ]; then
    _pnix_hook_load_into PNIX_HOOK_MSG_CUR "${dir}/${stem}-hooks.${lang}.log" || true
  fi
  PNIX_HOOK_MSG_LANG="$lang"
}

# Format a hook message from the profile catalogue, then English, then the
# caller's default.
# Usage: pnix_hook_msg <key> <default> [printf args...]
pnix_hook_msg() {
  local key="${1:-}" default="${2:-}" out text
  [ -n "$key" ] || return 1
  if [ "$#" -ge 2 ]; then
    shift 2
  else
    shift "$#"
  fi
  if [ -z "${PNIX_HOOK_MSG_LANG:-}" ]; then
    pnix_hook_catalog_load || true
  fi
  text="${PNIX_HOOK_MSG_CUR[$key]-}"
  [ -n "$text" ] || text="${PNIX_HOOK_MSG_EN[$key]-}"
  [ -n "$text" ] || text="$default"
  # shellcheck disable=SC2059 # catalogue/default is a printf template
  if printf -v out -- "$text" "$@" 2> /dev/null; then
    printf '%s\n' "$out"
  else
    printf '%s\n' "$text"
  fi
}

# Export the contract hooks may rely on. CONF_FILE is the driver variable.
pnix_hook_begin() {
  local hook="${1:-}" phase="${2:-}" reason="${3:-}" conf
  PNIX_HOOK="$hook"
  PNIX_HOOK_PHASE="$phase"
  PNIX_HOOK_REASON="$reason"
  conf="${PNIX_CONF_FILE:-${CONF_FILE:-}}"
  if [ -n "$conf" ]; then
    PNIX_CONF_FILE="$conf"
    PNIX_PROFILE_DIR="$(dirname "$conf")"
    export PNIX_CONF_FILE PNIX_PROFILE_DIR
  fi
  export PNIX_HOOK PNIX_HOOK_PHASE PNIX_HOOK_REASON
}

# Derive the phase from the hook name when the caller did not pass one.
pnix_hook_phase_for() {
  case "${1:-}" in
    pre_install | post_install) printf 'install\n' ;;
    pre_remove | post_remove) printf 'remove\n' ;;
    pre_upgrade | post_upgrade) printf 'upgrade\n' ;;
    prune) printf 'prune\n' ;;
    final_cleanup) printf 'cleanup\n' ;;
    *) printf 'install\n' ;;
  esac
}

# Derive a human-readable reason from the hook name.
pnix_hook_reason_for() {
  case "${1:-}" in
    pre_remove | post_remove) printf 'remove\n' ;;
    pre_upgrade | post_upgrade) printf 'upgrade\n' ;;
    prune) printf 'prune\n' ;;
    final_cleanup) printf 'cleanup\n' ;;
    *) printf 'fresh\n' ;;
  esac
}

# Return 0 when the hook name is one pnix understands.
pnix_hook_name_valid() {
  case "${1,,}" in
    pre_install | post_install | pre_remove | post_remove | pre_upgrade | post_upgrade | prune | final_cleanup) return 0 ;;
  esac
  return 1
}

# Return 0 when HOOKS_DISABLE lists the hook. Names are case-insensitive and
# may be written as post_install().
pnix_hook_disabled() {
  local hook="${1:-}" entry
  [ -n "$hook" ] || return 1
  hook="${hook,,}"
  hook="${hook%()}"
  for entry in ${HOOKS_DISABLE:-}; do
    entry="${entry,,}"
    entry="${entry%()}"
    [ "$entry" = "$hook" ] && return 0
  done
  return 1
}

# Warn once per run about unknown names in HOOKS_DISABLE.
pnix_hook_check_disable_list() {
  local entry
  [ "${PNIX_HOOK_DISABLE_CHECKED:-0}" = "1" ] && return 0
  PNIX_HOOK_DISABLE_CHECKED=1
  for entry in ${HOOKS_DISABLE:-}; do
    entry="${entry,,}"
    entry="${entry%()}"
    pnix_hook_name_valid "$entry" || log_warn_t msg.hook_unknown "$entry"
  done
}

# Run one hook when it is defined and hooks are enabled.
# Usage: pnix_hook_run <hook> [phase] [reason]
pnix_hook_run() {
  local hook="${1:-}" phase="${2:-}" reason="${3:-}" rc=0
  [ -n "$hook" ] || return 1
  pnix_hooks_enabled "${HOOKS:-true}" || return 0
  pnix_hook_check_disable_list
  if pnix_hook_disabled "$hook"; then
    if declare -f "$hook" > /dev/null 2>&1; then
      log_warn_t msg.hook_disabled_by_list "$hook"
    fi
    return 0
  fi
  declare -f "$hook" > /dev/null 2>&1 || return 0
  [ -n "$phase" ] || phase="$(pnix_hook_phase_for "$hook")"
  [ -n "$reason" ] || reason="$(pnix_hook_reason_for "$hook")"
  pnix_hook_begin "$hook" "$phase" "$reason"
  pnix_hook_catalog_load || true
  log_info_t msg.hook_running "$hook" "${PKG_NAME:-${NAME:-}}"
  if "$hook"; then
    rc=0
  else
    rc=$?
  fi
  unset -f "$hook" 2> /dev/null || true
  return "$rc"
}

# EXIT trap for install/remove drivers: run final_cleanup even on failure,
# then clean the build directory. The hook must never change the exit status.
pnix_hook_exit_trap() {
  local rc=$?
  set +e
  if [ "${PNIX_HOOK_EXITING:-0}" = "1" ]; then
    pnix_cleanup_tmpdir "${TMP_DIR:-}"
    exit "$rc"
  fi
  PNIX_HOOK_EXITING=1
  if [ "$rc" -eq 0 ]; then
    PNIX_HOOK_RESULT=ok
  else
    PNIX_HOOK_RESULT="failed:$rc"
  fi
  export PNIX_HOOK_RESULT
  local hook_rc=0
  pnix_hook_run final_cleanup || hook_rc=$?
  if [ "$hook_rc" -ne 0 ]; then
    log_warn_t msg.hook_final_cleanup_failed "$hook_rc"
  fi
  pnix_cleanup_tmpdir "${TMP_DIR:-}"
  exit "$rc"
}

# final_cleanup must not block on a prompt. Return 0 when the guard applies.
pnix_hook_no_prompt_guard() {
  [ "${PNIX_HOOK:-}" = "final_cleanup" ] || return 1
  if [ "${PNIX_HOOK_NO_PROMPT_WARNED:-0}" != "1" ]; then
    log_warn_t msg.hook_no_prompt_final_cleanup
    PNIX_HOOK_NO_PROMPT_WARNED=1
  fi
  return 0
}

# --- UI facade ---------------------------------------------------------------
# Hooks call these instead of pnix_ui_* so ui.sh can change without breaking
# third-party hooks.

pnix_hook_banner() {
  pnix_ui_banner "$@"
}

pnix_hook_ok() {
  pnix_ui_ok "$@"
}

pnix_hook_err() {
  pnix_ui_err "$@"
}

# Return 0 when the frontend asked to assume yes for confirmations.
pnix_hook_assume_yes() {
  [ "${PNIX_ASSUME_YES:-0}" = "1" ]
}

# Return 0 when the frontend asked to assume no for confirmations.
pnix_hook_assume_no() {
  [ "${PNIX_ASSUME_NO:-0}" = "1" ]
}

# Confirm through the UI, honoring the frontend assume flags first.
pnix_hook_confirm() {
  if pnix_hook_assume_no; then
    return 1
  fi
  if pnix_hook_assume_yes; then
    return 0
  fi
  if pnix_hook_no_prompt_guard; then
    PNIX_NO_PROMPT=1 pnix_ui_confirm "$@"
    return $?
  fi
  pnix_ui_confirm "$@"
}

pnix_hook_ask() {
  if pnix_hook_no_prompt_guard; then
    PNIX_NO_PROMPT=1 pnix_ui_ask "$@"
    return $?
  fi
  pnix_ui_ask "$@"
}

# Interactive menus are never allowed to block a non-interactive run.
pnix_hook_interactive() {
  [ "${PNIX_NO_PROMPT:-0}" = "1" ] && return 1
  [ "${PNIX_ASSUME_TTY:-0}" = "1" ] && return 0
  [ -t 0 ] && [ -t 1 ]
}

pnix_hook_menu() {
  pnix_hook_interactive || return 1
  pnix_ui_menu "$@"
}

pnix_hook_pick() {
  local picker
  pnix_hook_interactive || return 1
  picker="$(pnix_setting PNIX_UI_PICKER fzf)"
  case "$picker" in
    fzf | gum | auto) ;;
    *) picker="fzf" ;;
  esac
  if [ "$(pnix_ui_mode)" = "plain" ]; then
    pnix_ui_pick --plain "$@"
  else
    pnix_ui_pick --tool "$picker" "$@"
  fi
}

pnix_hook_spin() {
  pnix_ui_spin "$@"
}

# Literal hook text still goes through the catalogue so the [INFO]/[WARN]/
# [ERROR] prefixes and streams stay consistent.
pnix_hook_info() {
  log_info_t msg.hook_text "$*"
}

pnix_hook_warn() {
  log_warn_t msg.hook_text "$*"
}

pnix_hook_error() {
  log_err_t msg.hook_text "$*"
}
