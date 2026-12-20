#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix - render the localized README.md (or fallback README.md) in the terminal.

set -Eeuo pipefail

# ------------------------------------------------------------------------------
# 1. LOCATE PROJECT ROOT (resolve symlinks)
# ------------------------------------------------------------------------------
PNIX_ROOT="$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

# ------------------------------------------------------------------------------
# 2. LOAD SHARED LIBRARIES
# ------------------------------------------------------------------------------
# shellcheck source=../utils/detect.sh
. "${PNIX_ROOT}/utils/detect.sh"
# shellcheck source=../utils/common.sh
. "${PNIX_ROOT}/utils/common.sh"

pnix_trap_errors
pnix_header_show "$@"

# ------------------------------------------------------------------------------
# 3. ARGUMENT PARSING
# ------------------------------------------------------------------------------
PLAIN=0
LANG_OVERRIDE=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    --plain)
      PLAIN=1
      shift
      ;;
    --lang)
      if [ "$#" -lt 2 ] || [ -z "${2:-}" ]; then
        log_err_t msg.lang_needs_a_value
        exit 1
      fi
      LANG_OVERRIDE="$2"
      shift 2
      ;;
    -*)
      log_err_t msg.unknown_option "$1"
      exit 1
      ;;
    *)
      log_err_t msg.unknown_option "$1"
      exit 1
      ;;
  esac
done

# ------------------------------------------------------------------------------
# 4. RESOLVE LOCALIZED README (WITH FALLBACK TO README.md)
# ------------------------------------------------------------------------------
resolve_readme_lang() {
  local lang="${LANG_OVERRIDE:-}"
  if [ -z "$lang" ]; then
    lang="$(_pnix_help_lang)"
  else
    lang="${lang%%.*}"
    lang="${lang%%_*}"
    lang="${lang,,}"
    [ -n "$lang" ] || lang="en"
  fi
  printf '%s\n' "$lang"
}

resolve_readme_file() {
  local lang="$1" candidate
  if [ "$lang" != "en" ]; then
    candidate="${PNIX_ROOT}/README.${lang}.md"
    if [ -f "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  elif [ -f "${PNIX_ROOT}/README.en.md" ]; then
    printf '%s\n' "${PNIX_ROOT}/README.en.md"
    return 0
  fi
  if [ -f "${PNIX_ROOT}/README.md" ]; then
    printf '%s\n' "${PNIX_ROOT}/README.md"
    return 0
  fi
  return 1
}

LANG_CODE="$(resolve_readme_lang)"
pnix_detect_env > /dev/null 2>&1 || true
pnix_workspace_ensure --best-effort
README_FILE="$(resolve_readme_file "$LANG_CODE")" || {
  log_err_t msg.readme_missing "$PNIX_ROOT"
  exit 1
}

# ------------------------------------------------------------------------------
# 5. RENDER README & OPTIONAL INTERACTIVE COMMAND MENU
# ------------------------------------------------------------------------------
pnix_show_launcher_menu() {
  local choice exit_label target
  pnix_ui_capture_enabled && pnix_ui_use_tool_capture fzf || return 0
  exit_label="$(pnix_msg msg.pnix_menu_exit)"
  choice="$(pnix_ui_menu --with-desc \
    --header "$(pnix_msg msg.pnix_menu_header)" -- \
    "pnix-list"$'\t'"$(pnix_msg msg.pnix_menu_list_desc)" \
    "pnix-flow"$'\t'"$(pnix_msg msg.pnix_menu_flow_desc)" \
    "pnix-install"$'\t'"$(pnix_msg msg.pnix_menu_install_desc)" \
    "pnix-profile-sync"$'\t'"$(pnix_msg msg.pnix_menu_profile_sync_desc)" \
    "pnix-recover"$'\t'"$(pnix_msg msg.pnix_menu_recover_desc)" \
    "pnix-edit"$'\t'"$(pnix_msg msg.pnix_menu_edit_desc)" \
    "pnix-remove"$'\t'"$(pnix_msg msg.pnix_menu_remove_desc)" \
    "pnix-contribute"$'\t'"$(pnix_msg msg.pnix_menu_contribute_desc)" \
    "$exit_label"$'\t'"$(pnix_msg msg.pnix_menu_exit_desc)")" || return 0
  [ -n "$choice" ] || return 0
  [ "$choice" = "$exit_label" ] && return 0
  target="${PNIX_ROOT}/bin/${choice}.sh"
  [ -x "$target" ] || return 0
  exec "$target"
}

if [ "$PLAIN" -eq 1 ]; then
  cat "$README_FILE"
  exit 0
fi

pnix_ui_markdown "$README_FILE" || cat "$README_FILE"
pnix_show_launcher_menu
