#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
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
# shellcheck source=../utils/profile.sh
. "${PNIX_ROOT}/utils/profile.sh"

pnix_detect_env
pnix_trap_errors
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
TARGET_ARG=""

for arg in "$@"; do
  case "$arg" in
    -n | --no-help)
      SHOW_KEYMAP=false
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

if [ -z "$TARGET_ARG" ]; then
  show_help "$(basename "$0")"
  exit 1
fi

# Read a setting from the environment, then .pnix.local.config, then the default.
pnix_edit_cfg() {
  pnix_setting "${1:-}" "${2:-}"
}

INTERACTIVE=0
if [ "${PNIX_NO_PROMPT:-0}" != "1" ]; then
  if [ "${PNIX_ASSUME_TTY:-0}" = "1" ] || [ -t 0 ]; then
    INTERACTIVE=1
  fi
fi

KEYMAP_ENABLED="$(pnix_edit_cfg PNIX_EDIT_HELP 1)"
HOOKS_ENABLED="$(pnix_edit_cfg PNIX_EDIT_HOOKS 1)"
[ "$SHOW_KEYMAP" = true ] || KEYMAP_ENABLED=0

# ------------------------------------------------------------------------------
# 4. HOOKS HELPER
# ------------------------------------------------------------------------------
create_hooks_file() {
  local conf="$1" hooks="$2" stem template
  stem="$(pnix_conf_stem "$conf")"
  template="${PNIX_PROFILES_ROOT}/templates/${PNIX_DISTRO}/pnix-profile-hooks.sh.template"
  mkdir -p "$(dirname "$hooks")"
  if [ -f "$template" ]; then
    cp "$template" "$hooks"
    sed -i "s|__NAME__|${stem}|g" "$hooks"
  else
    cat > "$hooks" << EOF
# Hooks for the ${stem} profile (sourced by the backend drivers).
#
# [settings]
# Hooks run as the invoking user after the backend finished. They see NAME,
# PKG_NAME and PKG_VERSION. A non-zero exit aborts the run.
#
# [hooks]

# post_install() {
#   echo "--> POST_INSTALL \${PKG_NAME}"
# }

# post_remove() {
#   echo "--> POST_REMOVE \${PKG_NAME}"
# }
EOF
  fi
  log_info_t msg.created_hooks_file "$hooks"
}

# ------------------------------------------------------------------------------
# 5. TARGET RESOLUTION
# ------------------------------------------------------------------------------
TARGET=""
MODE="conf"

resolve_target() {
  pnix_resolve_conf "${1:-}" "$PROFILES_DIR" "$CACHED_DIR" "$UPSTREAM_CACHED_DIR"
}

if conf="$(resolve_target "$TARGET_ARG" 2> /dev/null)"; then
  if pnix_profile_is_upstream "$conf"; then
    stem="$(pnix_conf_stem "$conf")"
    if ! conf="$(pnix_profile_fork "$stem")"; then
      log_err_t msg.profile_not_writable "$TARGET_ARG"
      exit 1
    fi
    log_info_t msg.profile_forked "$stem" "$(dirname "$conf")"
  fi
  TARGET="$conf"
  MODE="conf"
else
  case "$TARGET_ARG" in
    *-hooks | *-hooks.sh)
      base="${TARGET_ARG%.sh}"
      base="${base%-hooks}"
      if ! conf="$(resolve_target "$base" 2> /dev/null)"; then
        log_err_t msg.profile_not_found_cannot_create_or "$base"
        exit 1
      fi
      if pnix_profile_is_upstream "$conf"; then
        stem="$(pnix_conf_stem "$conf")"
        if ! conf="$(pnix_profile_fork "$stem")"; then
          log_err_t msg.profile_not_writable "$base"
          exit 1
        fi
        log_info_t msg.profile_forked "$stem" "$(dirname "$conf")"
      fi
      TARGET="$(pnix_conf_hooks "$conf")"
      MODE="hooks"
      if [ ! -f "$TARGET" ]; then
        create_hooks_file "$conf" "$TARGET"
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
  local candidate arch
  candidate="${PNIX_EDITOR:-}"
  [ -n "$candidate" ] || candidate="$(pnix_edit_cfg PNIX_EDITOR "")"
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
  candidate="$(pnix_edit_cfg PNIX_MICRO_BIN "")"
  if [ -n "$candidate" ] && [ -x "$candidate" ]; then
    printf '%s\n' "$candidate"
    return 0
  fi
  arch="$(uname -m)"
  for candidate in "${PNIX_ROOT}/vendor/micro/${arch}/micro" "${PNIX_ROOT}/vendor/micro/micro"; do
    if [ -x "$candidate" ] && "$candidate" --version > /dev/null 2>&1; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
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

STEM="$(pnix_conf_stem "$TARGET")"
if [ "$MODE" = "hooks" ]; then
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
    exec "${PNIX_ROOT}/bin/pnix-edit.sh" "${STEM}-hooks"
  fi
fi

if [ "$MODE" = "hooks" ]; then
  log_info_t msg.tip_hooks_are_loaded_on_the "$STEM"
else
  log_info_t msg.tip_run_pnix_install_to_apply "${STEM}"
fi
