#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/msg.sh - Message catalog loader and localized logging helpers.
#
# Messages live in lang/<lang>/log/*.log (and lang/<lang>/log/drivers/<backend>/*.log)
# as `key|printf-template` lines. The loader reads every file for the current
# PNIX_LANG (resolved like help: env > .pnix.local.config > template > en) and
# falls back to English per key. Catalogs are trusted project data, not shell code.
#
#   log_info_t msg.installing_profile "$stem"
#   src_warn_t msg.source_lock_busy "$SRC_DIR"
#
# Only the *_t helpers and pnix_msg write catalogued output; literal log
# helpers do not exist.

declare -gA PNIX_MSG_CUR=()
declare -gA PNIX_MSG_EN=()
PNIX_MSG_LANG=""
PNIX_MSG_BACKEND="__unset__"
PNIX_MSG_EN_LOADED=0

# Directory holding the language catalogs (works even when PNIX_ROOT is unset).
_pnix_msg_root() {
  if [ -n "${PNIX_ROOT:-}" ]; then
    printf '%s\n' "$PNIX_ROOT"
    return 0
  fi
  local self
  self="$(readlink -f "${BASH_SOURCE[0]}")"
  cd "$(dirname "$self")/.." && pwd
}

# Load one catalog file into an associative array.
# Usage: _pnix_msg_load_file <array_name> <file>
_pnix_msg_load_file() {
  local arr_name="$1" file="$2" line key text
  local -n target="$arr_name"
  [ -f "$file" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      '' | '#'*) continue ;;
    esac
    case "$line" in
      *'|'*) ;;
      *) continue ;;
    esac
    # Split on the first '|': keys never contain it, text may.
    key="${line%%|*}"
    text="${line#*|}"
    [ -n "$key" ] || continue
    case "$key" in
      *[!A-Za-z0-9_.-]*) continue ;;
    esac
    # shellcheck disable=SC2034 # assigned through the nameref
    target["$key"]="$text"
  done < "$file"
}

# Load one language's message catalogs into an associative array.
# Loads shared lang/<lang>/log/*.log plus lang/<lang>/log/drivers/<backend>/*.log
# when a backend is active (or all driver catalogs when backend is empty).
# Usage: _pnix_msg_load_into <array_name> <lang> [backend]
_pnix_msg_load_into() {
  local arr_name="$1" lang="$2" backend="${3:-}" dir file
  dir="$(_pnix_msg_root)/lang/${lang}/log"
  [ -d "$dir" ] || return 1
  for file in "$dir"/*.log; do
    [ -f "$file" ] || continue
    _pnix_msg_load_file "$arr_name" "$file"
  done
  if [ -n "$backend" ]; then
    if [ -d "$dir/drivers/${backend}" ]; then
      for file in "$dir/drivers/${backend}"/*.log; do
        [ -f "$file" ] || continue
        _pnix_msg_load_file "$arr_name" "$file"
      done
    fi
  elif [ -d "$dir/drivers" ]; then
    for file in "$dir/drivers"/*/*.log; do
      [ -f "$file" ] || continue
      _pnix_msg_load_file "$arr_name" "$file"
    done
  fi
  return 0
}

# Drop the in-process catalog cache. Needed only when a catalog file is edited
# from the same shell; a new pnix process loads the files again by itself.
pnix_msg_reload() {
  PNIX_MSG_CUR=()
  PNIX_MSG_EN=()
  PNIX_MSG_LANG=""
  PNIX_MSG_BACKEND="__unset__"
  PNIX_MSG_EN_LOADED=0
}

_pnix_msg_ensure() {
  local lang backend="${PNIX_BACKEND:-}"
  lang="$(_pnix_help_lang)"
  if [ "${PNIX_MSG_LANG:-}" = "$lang" ] \
    && [ "${PNIX_MSG_BACKEND:-__unset__}" = "$backend" ] \
    && [ "$PNIX_MSG_EN_LOADED" -eq 1 ]; then
    return 0
  fi
  if [ "$PNIX_MSG_EN_LOADED" -ne 1 ] || [ "${PNIX_MSG_BACKEND:-__unset__}" != "$backend" ]; then
    PNIX_MSG_EN=()
    _pnix_msg_load_into PNIX_MSG_EN en "$backend" || true
    PNIX_MSG_EN_LOADED=1
  fi
  PNIX_MSG_CUR=()
  if [ "$lang" = "en" ]; then
    _pnix_msg_load_into PNIX_MSG_CUR en "$backend" || true
  else
    _pnix_msg_load_into PNIX_MSG_CUR "$lang" "$backend" || true
  fi
  PNIX_MSG_LANG="$lang"
  PNIX_MSG_BACKEND="$backend"
}

# Print a catalogued message, formatted with printf-style arguments.
# Missing key in the active language falls back to English; a key missing from
# both prints ??key?? so tests and users can spot the defect.
# Usage: pnix_msg <key> [printf args...]
pnix_msg() {
  local key="${1:-}"
  shift || true
  [ -n "$key" ] || return 1
  _pnix_msg_ensure
  local text="${PNIX_MSG_CUR[$key]-}"
  [ -n "$text" ] || text="${PNIX_MSG_EN[$key]-}"
  if [ -z "$text" ]; then
    printf '??%s??' "$key"
    return 1
  fi
  local out
  # shellcheck disable=SC2059
  printf -v out -- "$text" "$@"
  printf '%s\n' "$out"
}

# Print the resolved message for a key, useful for tests and diagnostics.
# Usage: pnix_msg_get <key>
pnix_msg_get() {
  pnix_msg "${1:-}"
}

_pnix_log_t() {
  local level="$1" tag="$2"
  shift 2
  local text
  text="$(pnix_msg "$@")"
  case "$level" in
    INFO) printf '[INFO]%s %s\n' "$tag" "$text" ;;
    WARN) printf '[WARN]%s %s\n' "$tag" "$text" >&2 ;;
    ERROR) printf '[ERROR]%s %s\n' "$tag" "$text" >&2 ;;
    *) return 1 ;;
  esac
}

log_info_t() { _pnix_log_t INFO "" "$@"; }
log_warn_t() { _pnix_log_t WARN "" "$@"; }
log_err_t() { _pnix_log_t ERROR "" "$@"; }
src_info_t() { _pnix_log_t INFO "[pnix:src]" "$@"; }
src_warn_t() { _pnix_log_t WARN "[pnix:src]" "$@"; }
src_err_t() { _pnix_log_t ERROR "[pnix:src]" "$@"; }
