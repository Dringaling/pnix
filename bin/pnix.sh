#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix - render the localized README.md (or fallback README.md) in the terminal.

set -Eeuo pipefail

# ------------------------------------------------------------------------------
# 1. LOCATE PROJECT ROOT (resolve symlinks)
# ------------------------------------------------------------------------------
SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
  DIR="$(cd -P "$(dirname "$SOURCE")" > /dev/null 2>&1 && pwd)"
  SOURCE="$(readlink "$SOURCE")"
  [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
PNIX_ROOT="$(cd -P "$(dirname "$SOURCE")/.." > /dev/null 2>&1 && pwd)"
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

if [ "$PLAIN" -eq 1 ]; then
  cat "$README_FILE"
  exit 0
fi

if pnix_ui_markdown "$README_FILE"; then
  exit 0
fi
cat "$README_FILE"
