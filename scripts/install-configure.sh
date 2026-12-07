#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# scripts/install-configure.sh - Pick the display language and default editor.
#
# Run by install.sh and `make install` after the symlinks are created, and
# available on its own to reconfigure later (`make configure`). Prompts only
# when stdin is a terminal; CI and piped installs are left untouched unless
# --lang/--editor are given explicitly.
set -Eeuo pipefail

PNIX_ROOT="${PNIX_ROOT:-$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." > /dev/null 2>&1 && pwd)}"
export PNIX_ROOT

# shellcheck source=../utils/common.sh
. "${PNIX_ROOT}/utils/common.sh"
pnix_trap_errors

CONFIG_FILE="$(pnix_config_file)"
LANG_OVERRIDE=""
EDITOR_OVERRIDE=""
LANG_GIVEN=0
EDITOR_GIVEN=0

usage() {
  cat << 'EOF'
Usage: install-configure.sh [OPTIONS]

Choose the display language and the default editor, then write them to
.pnix.local.config (created from the tracked .pnix.config template). Without
options the choices are asked on a terminal; when stdin is not a terminal
(CI, piped install) the current settings are kept.

Options:
  --lang CODE       Set PNIX_LANG without asking (e.g. en, vi, zh).
  --editor CMD      Set PNIX_EDITOR without asking. Use @bundled for the
                    bundled micro, "auto" to clear the key, or a command name.
  --list-languages  Print the offered languages as code|label.
  -n, --no-prompt   Do not ask; keep the current settings.
  -h, --help        Show this help.
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --lang)
      [ "$#" -ge 2 ] || {
        log_err_t msg.lang_needs_a_value
        exit 2
      }
      LANG_OVERRIDE="$2"
      LANG_GIVEN=1
      shift 2
      ;;
    --editor)
      [ "$#" -ge 2 ] || {
        log_err_t msg.editor_needs_a_value
        exit 2
      }
      EDITOR_OVERRIDE="$2"
      EDITOR_GIVEN=1
      shift 2
      ;;
    --list-languages)
      pnix_languages
      exit 0
      ;;
    -n | --no-prompt)
      export PNIX_NO_PROMPT=1
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      log_err_t msg.unknown_option "$1"
      usage >&2
      exit 2
      ;;
  esac
done

pnix_config_ensure

_valid_lang_code() {
  [[ "${1:-}" =~ ^[A-Za-z]{2,3}([_-][A-Za-z0-9]+)?$ ]]
}

_current_lang() {
  local lang
  lang="$(pnix_config_get PNIX_LANG || true)"
  printf '%s\n' "${lang:-en}"
}

_current_editor() {
  local editor
  editor="$(pnix_config_get PNIX_EDITOR || true)"
  if [ -z "$editor" ]; then
    printf '%s\n' "auto"
  elif [ "$editor" = "@bundled" ]; then
    printf '%s\n' "@bundled"
  else
    printf '%s\n' "$editor"
  fi
}

set_language() {
  local code="${1:-}"
  if ! _valid_lang_code "$code"; then
    log_warn_t msg.invalid_language_code_expected_something_like "$code"
    return 1
  fi
  pnix_config_set PNIX_LANG "$code" "$CONFIG_FILE"
  log_info_t msg.pnix_lang "$code"
}

set_editor() {
  local choice="${1:-}"
  if [ "$choice" = "auto" ]; then
    choice=""
  fi
  if [ -n "$choice" ] && [ "$choice" != "@bundled" ] && ! command -v "$choice" > /dev/null 2>&1; then
    log_warn_t msg.editor_is_not_on_path "$choice"
    return 1
  fi
  pnix_config_set PNIX_EDITOR "$choice" "$CONFIG_FILE"
  log_info_t msg.pnix_editor "${choice:-auto}"
}

_PROMPT_VAL=""

# Print a numbered menu, read user input, and resolve numeric indices against
# the provided values. Sets _PROMPT_VAL and returns 0 when a selection is made;
# returns 1 when the user presses Enter or enters an out-of-range number.
_prompt_numbered_choice() {
  local header="$1" prompt_line="$2" current="$3" count="$4"
  shift 4
  local -a displays=("${@:1:count}")
  local -a values=("${@:count+1:count}")
  local i choice

  printf '\n==> %s\n' "$header"
  for ((i = 0; i < count; i++)); do
    printf '  %2d) %s\n' "$((i + 1))" "${displays[$i]}"
  done
  printf '%s\n> ' "$prompt_line"
  read -r choice || choice=""
  [ -n "$choice" ] || return 1

  case "$choice" in
    *[!0-9]*)
      _PROMPT_VAL="$choice"
      return 0
      ;;
    *)
      if [ "$choice" -ge 1 ] && [ "$choice" -le "$count" ]; then
        _PROMPT_VAL="${values[$((choice - 1))]}"
        return 0
      fi
      log_warn_t msg.invalid_choice_keeping "$choice" "$current"
      return 1
      ;;
  esac
}

prompt_language() {
  local code label current
  local -a codes=() displays=()
  current="$(_current_lang)"

  while IFS='|' read -r code label; do
    codes+=("$code")
    displays+=("${label} (${code})")
  done < <(pnix_languages)

  _prompt_numbered_choice \
    "Display language / Ngôn ngữ hiển thị" \
    "Current: ${current}. Enter keeps it, or type a code." \
    "$current" "${#codes[@]}" "${displays[@]}" "${codes[@]}" || return 0
  set_language "$_PROMPT_VAL" || true
}

prompt_editor() {
  local cmd label note current bundled i
  local -a values=() labels=() notes=() displays=()
  current="$(_current_editor)"
  bundled="$(pnix_bundled_micro || true)"

  values+=("@bundled")
  labels+=("micro (bundled)")
  if [ -n "$bundled" ]; then
    notes+=("recommended; ships with pnix")
  else
    notes+=("binary not found under vendor/micro")
  fi
  while IFS='|' read -r cmd label note; do
    values+=("$cmd")
    labels+=("$label")
    notes+=("$note")
  done < <(pnix_detect_editors)
  values+=("")
  labels+=("Auto: micro, nano or vi")
  notes+=("config stays empty")

  for ((i = 0; i < ${#labels[@]}; i++)); do
    displays+=("${labels[$i]} - ${notes[$i]}")
  done
  _prompt_numbered_choice \
    "Default editor for pnix-edit / Editor mặc định" \
    "Current: ${current}. Enter keeps it." \
    "$current" "${#values[@]}" "${displays[@]}" "${values[@]}" || return 0
  case "$_PROMPT_VAL" in
    a | A | auto) _PROMPT_VAL="" ;;
  esac
  set_editor "$_PROMPT_VAL" || true
}

handled=0
if [ "$LANG_GIVEN" -eq 1 ]; then
  handled=1
  set_language "$LANG_OVERRIDE"
fi
if [ "$EDITOR_GIVEN" -eq 1 ]; then
  handled=1
  set_editor "$EDITOR_OVERRIDE"
fi

if [ "$handled" -eq 0 ]; then
  if pnix_is_interactive; then
    prompt_language
    prompt_editor
  else
    log_info_t msg.non_interactive_install_keeping_pnix_lang "$(_current_lang)" "$(_current_editor)"
    log_info_t msg.run_make_configure_later_to_change
  fi
fi
