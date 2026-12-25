#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

# ------------------------------------------------------------------------------
# 1. LOCATE PROJECT ROOT (resolve symlinks)
# ------------------------------------------------------------------------------
PNIX_ROOT="$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

# ------------------------------------------------------------------------------
# 2. LOAD SHARED LIBRARIES
# ------------------------------------------------------------------------------
# shellcheck source=../utils/bootstrap.sh
. "${PNIX_ROOT}/utils/bootstrap.sh"
pnix_bootstrap_frontend
# shellcheck source=../utils/profile.sh
. "${PNIX_ROOT}/utils/profile.sh"
# shellcheck source=../utils/profile-picker.sh
. "${PNIX_ROOT}/utils/profile-picker.sh"
# shellcheck source=../utils/tag-picker.sh
. "${PNIX_ROOT}/utils/tag-picker.sh"

pnix_header_show "$@"
pnix_self_update_autocheck "$@"
pnix_require_nonroot || exit 1

PROFILES_DIR="$(pnix_local_profiles_dir)"
CACHED_DIR="$(pnix_local_cached_dir)"
UPSTREAM_CACHED_DIR="$(pnix_upstream_cached_dir)"

# ------------------------------------------------------------------------------
# 3. HELP & ARGUMENTS
# ------------------------------------------------------------------------------
SHOW_KEYMAP=true
NO_INSTALL=0
TAGS_ONLY=0
NO_TAGS=0
TARGET_ARG=""

for arg in "$@"; do
  case "$arg" in
    -n | --no-help)
      SHOW_KEYMAP=false
      ;;
    --no-install)
      NO_INSTALL=1
      ;;
    --tags)
      TAGS_ONLY=1
      ;;
    --no-tags)
      NO_TAGS=1
      ;;
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    -*)
      log_err_t msg.unknown_option "$arg"
      show_help "$(basename "$0")"
      exit 1
      ;;
    *)
      if [ -z "$TARGET_ARG" ]; then
        TARGET_ARG="$arg"
      else
        log_err_t msg.only_one_profile_can_be_edited
        exit 1
      fi
      ;;
  esac
done

pnix_workspace_ensure || exit 1

INTERACTIVE=0
if pnix_is_interactive; then
  INTERACTIVE=1
fi

if [ -z "$TARGET_ARG" ]; then
  if [ "$INTERACTIVE" = "1" ] && pnix_ui_enabled; then
    if PICKED="$(pnix_pick_profiles --source available --frontend edit --single \
      --prompt "$(pnix_msg msg.ui_pick_edit_profile)" \
      --header "$(pnix_msg msg.list_pick_header)")"; then
      TARGET_ARG="$PICKED"
    else
      PICK_RC=$?
      if [ "$PICK_RC" -eq 2 ]; then
        log_info_t msg.ui_cancelled
        exit 0
      fi
      show_help "$(basename "$0")"
      exit 1
    fi
  else
    show_help "$(basename "$0")"
    exit 1
  fi
fi

KEYMAP_ENABLED="$(pnix_setting PNIX_EDIT_HELP 1)"
HOOKS_ENABLED="$(pnix_setting PNIX_EDIT_HOOKS 1)"
[ "$SHOW_KEYMAP" = true ] || KEYMAP_ENABLED=0

# ------------------------------------------------------------------------------
# 5. TARGET RESOLUTION
# ------------------------------------------------------------------------------
TARGET=""
MODE="conf"

# Fork an upstream profile into local/cached_profiles before editing.
# Sets FORKED_CONF to the writable .conf path.
fork_if_upstream() {
  local conf="$1" err_arg="$2" stem
  if pnix_profile_is_upstream "$conf"; then
    stem="$(pnix_conf_stem "$conf")"
    if ! conf="$(pnix_profile_fork "$stem")"; then
      log_err_t msg.profile_not_writable "$err_arg"
      return 1
    fi
    log_info_t msg.profile_forked "$stem" "$(dirname "$conf")"
  fi
  FORKED_CONF="$conf"
}

if conf="$(pnix_resolve_conf "$TARGET_ARG" "$PROFILES_DIR" "$CACHED_DIR" "$UPSTREAM_CACHED_DIR" 2> /dev/null)"; then
  PICKED_TAGS=""
  if [ "$INTERACTIVE" = "1" ] && pnix_ui_enabled && [ "$NO_TAGS" -eq 0 ] \
    && pnix_taxonomy_file > /dev/null 2>&1; then
    cur_tags="$(pnix_conf_field "$conf" TAGS 2> /dev/null || true)"
    if ! PICKED_TAGS="$(pnix_pick_tags --current "$cur_tags")"; then
      log_info_t msg.cancelled
      exit 0
    fi
  fi
  fork_if_upstream "$conf" "$TARGET_ARG" || exit 1
  TARGET="$FORKED_CONF"
  MODE="conf"
  if [ -n "$PICKED_TAGS" ]; then
    _pnix_profile_set_field "$TARGET" TAGS "${PICKED_TAGS//,/ }"
  fi
  if [ "$TAGS_ONLY" -eq 1 ]; then
    exit 0
  fi
else
  case "$TARGET_ARG" in
    *-hooks | *-hooks.sh)
      base="${TARGET_ARG%.sh}"
      base="${base%-hooks}"
      if ! conf="$(pnix_resolve_conf "$base" "$PROFILES_DIR" "$CACHED_DIR" "$UPSTREAM_CACHED_DIR" 2> /dev/null)"; then
        log_err_t msg.profile_not_found_cannot_create_or "$base"
        exit 1
      fi
      fork_if_upstream "$conf" "$base" || exit 1
      conf="$FORKED_CONF"
      TARGET="$(pnix_conf_hooks "$conf")"
      MODE="hooks"
      if [ ! -f "$TARGET" ]; then
        pnix_profile_create_hooks "$(pnix_conf_stem "$conf")" "$TARGET"
        log_info_t msg.created_hooks_file "$TARGET"
      fi
      ;;
    *)
      log_err_t msg.profile_not_found_in_or "$TARGET_ARG" "${PROFILES_DIR}" "${CACHED_DIR}"
      exit 1
      ;;
  esac
fi

# ------------------------------------------------------------------------------
# 6. EDITOR SELECTION
# ------------------------------------------------------------------------------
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

# ------------------------------------------------------------------------------
# 7. KEYMAP SCREEN
# ------------------------------------------------------------------------------
show_keymap() {
  cat << 'EOF'
micro - quick keys
  Save             Ctrl+S        Exit              Ctrl+Q
  Copy/Paste/Cut   Ctrl+C/V/X    Undo/Redo         Ctrl+Z / Ctrl+Y
  Find / next      Ctrl+F / Ctrl+N                Command palette  Ctrl+E
  Help             Ctrl+G        Toggle comment    Ctrl+/
  Indent           Tab / Shift+Tab

Press Enter to open, n to cancel.
EOF
}

if [ "$KEYMAP_ENABLED" = "1" ] && [ "$INTERACTIVE" = "1" ]; then
  show_keymap
  printf '> '
  read -r answer || answer=""
  case "$answer" in
    n | N)
      log_info_t msg.cancelled
      exit 0
      ;;
  esac
fi

# ------------------------------------------------------------------------------
# 8. RUN EDITOR
# ------------------------------------------------------------------------------
EDITOR_CMD="$(choose_editor)" || {
  log_err_t msg.no_editor_found
  log_err_t msg.set_pnix_editor_or_install_micro "${PNIX_ROOT}"
  exit 1
}

log_info_t msg.editing "$TARGET"
read -r -a EDITOR_ARGV <<< "$EDITOR_CMD"
"${EDITOR_ARGV[@]}" "$TARGET"
EDITOR_RC=$?
if [ "$EDITOR_RC" -ne 0 ]; then
  log_err_t msg.editor_exited_with_status_file_left "${EDITOR_RC}"
  exit "$EDITOR_RC"
fi

if ! pnix_bash_syntax_ok "$TARGET"; then
  log_err_t msg.syntax_error_in_bash_n_failed "$TARGET"
  log_err_t msg.run_pnix_edit_again_to_fix "$(basename "$TARGET")"
  exit 1
fi

if [ "$MODE" = "conf" ]; then
  edited_tags="$(pnix_conf_field "$TARGET" TAGS 2> /dev/null || true)"
  if ! pnix_tags_validate "$edited_tags" 1 6 2> /dev/null; then
    log_warn_t msg.edit_tags_lint_warn "$TARGET"
  fi
fi

STEM="$(pnix_conf_stem "$TARGET")"
if [ "$MODE" = "hooks" ]; then
  STEM="${STEM%.sh}"
  STEM="${STEM%-hooks}"
fi

# ------------------------------------------------------------------------------
# 9. OFFER HOOKS AFTER EDITING THE CONF
# ------------------------------------------------------------------------------
if [ "$MODE" = "conf" ] && [ "$HOOKS_ENABLED" = "1" ] && [ "$INTERACTIVE" = "1" ]; then
  HOOKS_FILE="$(pnix_conf_hooks "$TARGET")"
  if [ -f "$HOOKS_FILE" ]; then
    PROMPT="$(pnix_msg msg.ui_edit_hooks)"
  else
    PROMPT="$(pnix_msg msg.ui_create_hooks)"
  fi
  if pnix_ui_confirm --default no --prompt "$PROMPT"; then
    HOOKS_ARGS=()
    [ "$SHOW_KEYMAP" = false ] && HOOKS_ARGS+=(-n)
    [ "$NO_INSTALL" -eq 1 ] && HOOKS_ARGS+=(--no-install)
    exec "${PNIX_ROOT}/bin/pnix-edit.sh" "${HOOKS_ARGS[@]}" "${STEM}-hooks"
  fi
fi

TIP_KEY="msg.tip_run_pnix_install_to_apply"
[ "$MODE" = "hooks" ] && TIP_KEY="msg.tip_hooks_are_loaded_on_the"
if [ "$NO_INSTALL" -eq 0 ] && [ "$INTERACTIVE" = "1" ]; then
  pnix_profile_prompt_install "$STEM" "$TIP_KEY"
else
  log_info_t "$TIP_KEY" "$STEM"
fi
