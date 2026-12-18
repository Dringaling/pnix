#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# scripts/reconfig-views.sh - Copy, edit, and validate user ~/.config/pnix/views.tsv.
set -Eeuo pipefail

PNIX_ROOT="${PNIX_ROOT:-$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." > /dev/null 2>&1 && pwd)}"
export PNIX_ROOT

# shellcheck source=../utils/common.sh
. "${PNIX_ROOT}/utils/common.sh"
pnix_trap_errors

CHECK_ONLY=0

usage() {
  cat << 'EOF'
Usage: reconfig-views.sh [OPTIONS]

Create ${XDG_CONFIG_HOME:-~/.config}/pnix/views.tsv from the default template
if it does not exist yet (never overwriting an existing user file), open it
in PNIX_EDITOR, and validate the result with libexec/pnix-core.

Options:
  --check      Validate views.tsv without opening an editor.
  -h, --help   Show this help.
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --check)
      CHECK_ONLY=1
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

choose_editor() {
  local candidate
  candidate="${PNIX_EDITOR:-}"
  [ -n "$candidate" ] || candidate="$(pnix_setting PNIX_EDITOR "")"
  if [ "$candidate" = "@bundled" ]; then
    candidate="$(pnix_bundled_micro)" || return 1
    printf '%s\n' "$candidate"
    return 0
  fi
  if [ -n "$candidate" ]; then
    printf '%s\n' "$candidate"
    return 0
  fi
  if [ -n "${VISUAL:-}" ]; then
    printf '%s\n' "$VISUAL"
    return 0
  fi
  if [ -n "${EDITOR:-}" ]; then
    printf '%s\n' "$EDITOR"
    return 0
  fi
  candidate="$(pnix_setting PNIX_MICRO_BIN "")"
  if [ -n "$candidate" ] && [ -x "$candidate" ]; then
    printf '%s\n' "$candidate"
    return 0
  fi
  if candidate="$(pnix_bundled_micro)" && "$candidate" --version > /dev/null 2>&1; then
    printf '%s\n' "$candidate"
    return 0
  fi
  for candidate in micro nano vi; do
    if command -v "$candidate" > /dev/null 2>&1; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

validate_view_modes() {
  local file="$1" display_file="$1" line_no=0 line trimmed mode _rest
  while IFS= read -r line || [ -n "$line" ]; do
    line_no=$((line_no + 1))
    trimmed="${line#"${line%%[![:space:]]*}"}"
    [ -n "$trimmed" ] || continue
    case "$trimmed" in
      '#'*) continue ;;
    esac
    IFS=$'\t' read -r mode _rest <<< "$line"
    mode="${mode#"${mode%%[![:space:]]*}"}"
    mode="${mode%"${mode##*[![:space:]]}"}"
    case "$mode" in
      fzf_list | fzf_preview | plain | plain_long) ;;
      *)
        log_err_t msg.reconfig_views_invalid_mode "$display_file" "$line_no" "$mode"
        return 1
        ;;
    esac
  done < "$file"
  return 0
}

TEMPLATE="${PNIX_ROOT}/views.tsv"
if [ ! -f "$TEMPLATE" ]; then
  log_err_t msg.reconfig_views_template_missing "$TEMPLATE"
  exit 1
fi

CONFIG_HOME="${XDG_CONFIG_HOME:-${HOME}/.config}"
TARGET="${CONFIG_HOME%/}/pnix/views.tsv"

if [ ! -f "$TARGET" ]; then
  mkdir -p "$(dirname "$TARGET")"
  cp "$TEMPLATE" "$TARGET"
  log_info_t msg.reconfig_views_created "$TARGET" "$TEMPLATE"
else
  log_info_t msg.reconfig_views_existing "$TARGET"
fi

if [ "$CHECK_ONLY" -eq 0 ]; then
  EDITOR_CMD="$(choose_editor)" || {
    log_err_t msg.no_editor_found
    log_err_t msg.set_pnix_editor_or_install_micro "${PNIX_ROOT}"
    exit 1
  }
  read -r -a EDITOR_ARGV <<< "$EDITOR_CMD"
  set +e
  "${EDITOR_ARGV[@]}" "$TARGET"
  EDITOR_RC=$?
  set -e
  if [ "$EDITOR_RC" -ne 0 ]; then
    log_err_t msg.editor_exited_with_status_file_left "${EDITOR_RC}"
    exit "$EDITOR_RC"
  fi
fi

if ! validate_view_modes "$TARGET"; then
  log_err_t msg.reconfig_views_validate_failed "$TARGET"
  exit 1
fi

CORE_BIN="${PNIX_ROOT}/libexec/pnix-core"
if [ ! -x "$CORE_BIN" ]; then
  log_err_t msg.reconfig_views_core_missing "$CORE_BIN"
  exit 1
fi

if ! PNIX_ROOT="$PNIX_ROOT" "$CORE_BIN" query \
  --distro "${PNIX_DISTRO:-void}" \
  --scope profile \
  --source local \
  --format table \
  --width 80 > /dev/null; then
  log_err_t msg.reconfig_views_validate_failed "$TARGET"
  exit 1
fi

log_info_t msg.reconfig_views_valid "$TARGET"
