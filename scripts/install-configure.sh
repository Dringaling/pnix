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

if [ -z "${PNIX_ROOT:-}" ]; then
  SOURCE="${BASH_SOURCE[0]}"
  while [ -L "$SOURCE" ]; do
    DIR="$(cd -P "$(dirname "$SOURCE")" > /dev/null 2>&1 && pwd)"
    SOURCE="$(readlink "$SOURCE")"
    [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
  done
  PNIX_ROOT="$(cd -P "$(dirname "$SOURCE")/.." > /dev/null 2>&1 && pwd)"
fi
export PNIX_ROOT

# shellcheck source=../utils/common.sh
. "${PNIX_ROOT}/utils/common.sh"
pnix_trap_errors

CONFIG_FILE="$(pnix_config_file)"
LANG_OVERRIDE=""
EDITOR_OVERRIDE=""
LANG_GIVEN=0
EDITOR_GIVEN=0
ASSUME_TTY="${PNIX_ASSUME_TTY:-0}"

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
  --list-editors    Print installed editors as command|label|note.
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
    --list-editors)
      pnix_detect_editors
      exit $?
      ;;
    --list-languages)
      pnix_languages
      exit 0
      ;;
    -n | --no-prompt)
      PNIX_NO_PROMPT=1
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

_interactive() {
  if [ "${PNIX_NO_PROMPT:-0}" = "1" ]; then
    return 1
  fi
  if [ "$ASSUME_TTY" = "1" ]; then
    return 0
  fi
  [ -t 0 ]
}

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

prompt_language() {
  local code label current choice i=0
  local -a codes=() labels=()
  current="$(_current_lang)"

  printf '\n==> Display language / Ngôn ngữ hiển thị\n'
  while IFS='|' read -r code label; do
    i=$((i + 1))
    codes+=("$code")
    labels+=("$label")
    printf '  %2d) %s (%s)\n' "$i" "$label" "$code"
  done < <(pnix_languages)
  printf 'Current: %s. Enter keeps it, or type a code.\n> ' "$current"
  read -r choice || choice=""
  [ -n "$choice" ] || return 0

  case "$choice" in
    *[!0-9]*)
      set_language "$choice" || true
      ;;
    *)
      if [ "$choice" -ge 1 ] && [ "$choice" -le "${#codes[@]}" ]; then
        set_language "${codes[$((choice - 1))]}" || true
      else
        log_warn_t msg.invalid_choice_keeping "$choice" "$current"
      fi
      ;;
  esac
}

prompt_editor() {
  local cmd label note current choice selection bundled i=0
  local -a values=() labels=() notes=()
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

  printf '\n==> Default editor for pnix-edit / Editor mặc định\n'
  i=0
  for label in "${labels[@]}"; do
    i=$((i + 1))
    printf '  %2d) %s - %s\n' "$i" "$label" "${notes[$((i - 1))]}"
  done
  printf 'Current: %s. Enter keeps it.\n> ' "$current"
  read -r choice || choice=""
  [ -n "$choice" ] || return 0

  case "$choice" in
    a | A | auto)
      selection=""
      ;;
    *[!0-9]*)
      selection="$choice"
      ;;
    *)
      if [ "$choice" -ge 1 ] && [ "$choice" -le "${#values[@]}" ]; then
        selection="${values[$((choice - 1))]}"
      else
        log_warn_t msg.invalid_choice_keeping "$choice" "$current"
        return 0
      fi
      ;;
  esac
  set_editor "$selection" || true
}

# When install runs through sudo, the config file would stay owned by root.
_give_back_config() {
  [ "$(id -u)" -eq 0 ] || return 0
  [ -n "${SUDO_USER:-}" ] || return 0
  [ -f "$CONFIG_FILE" ] || return 0
  chown "${SUDO_USER}:" "$CONFIG_FILE" 2> /dev/null \
    || log_warn_t msg.could_not_give_back_to "$CONFIG_FILE" "${SUDO_USER}"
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
  if _interactive; then
    prompt_language
    prompt_editor
  else
    log_info_t msg.non_interactive_install_keeping_pnix_lang "$(_current_lang)" "$(_current_editor)"
    log_info_t msg.run_make_configure_later_to_change
  fi
fi

_give_back_config
