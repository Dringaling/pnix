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

pnix_detect_env
pnix_trap_errors
pnix_require_nonroot || exit 1

PROFILES_DIR="${PNIX_ROOT}/profiles/${PNIX_DISTRO}"
CACHED_DIR="${PNIX_ROOT}/cached_profiles/${PNIX_DISTRO}"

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
      log_err "Unknown option: $arg"
      show_help "$(basename "$0")"
      exit 1
      ;;
    *)
      if [ -z "$TARGET_ARG" ]; then
        TARGET_ARG="$arg"
      else
        log_err "Only one profile can be edited at a time."
        exit 1
      fi
      ;;
  esac
done

if [ -z "$TARGET_ARG" ]; then
  show_help "$(basename "$0")"
  exit 1
fi

# Read a setting from the environment, then .pnix.config, then the default.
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
  template="${PNIX_ROOT}/templates/${PNIX_DISTRO}/pnix-profile-hooks.sh.template"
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
  log_info "Created hooks file: $hooks"
}

# ------------------------------------------------------------------------------
# 5. TARGET RESOLUTION
# ------------------------------------------------------------------------------
TARGET=""
MODE="conf"

if conf="$(pnix_resolve_conf "$TARGET_ARG" "$PROFILES_DIR" "$CACHED_DIR" 2> /dev/null)"; then
  TARGET="$conf"
  MODE="conf"
else
  case "$TARGET_ARG" in
    *-hooks | *-hooks.sh)
      base="${TARGET_ARG%.sh}"
      base="${base%-hooks}"
      if ! conf="$(pnix_resolve_conf "$base" "$PROFILES_DIR" "$CACHED_DIR" 2> /dev/null)"; then
        log_err "Profile '$base' not found; cannot create or edit its hooks."
        exit 1
      fi
      TARGET="$(pnix_conf_hooks "$conf")"
      MODE="hooks"
      if [ ! -f "$TARGET" ]; then
        create_hooks_file "$conf" "$TARGET"
      fi
      ;;
    *)
      log_err "Profile '$TARGET_ARG' not found in ${PROFILES_DIR} or ${CACHED_DIR}."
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
      log_info "Cancelled."
      exit 0
      ;;
  esac
fi

# ------------------------------------------------------------------------------
# 8. RUN EDITOR
# ------------------------------------------------------------------------------
EDITOR_CMD="$(choose_editor)" || {
  log_err "No editor found."
  log_err "Set PNIX_EDITOR, or install micro/nano/vi, or place micro in ${PNIX_ROOT}/vendor/micro/."
  exit 1
}

log_info "Editing: $TARGET"
read -r -a EDITOR_ARGV <<< "$EDITOR_CMD"
"${EDITOR_ARGV[@]}" "$TARGET"
EDITOR_RC=$?
if [ "$EDITOR_RC" -ne 0 ]; then
  log_err "Editor exited with status ${EDITOR_RC}; file left unchanged."
  exit "$EDITOR_RC"
fi

if ! pnix_bash_syntax_ok "$TARGET"; then
  log_err "Syntax error in $TARGET (bash -n failed)."
  log_err "Run 'pnix-edit $(basename "$TARGET")' again to fix it."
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
    PROMPT="Edit hooks now?"
  else
    PROMPT="Create and edit hooks now?"
  fi
  printf '[?] %s [y/N] ' "$PROMPT"
  read -r answer || answer=""
  case "$answer" in
    y | Y | yes | YES)
      exec "${PNIX_ROOT}/bin/pnix-edit.sh" "${STEM}-hooks"
      ;;
  esac
fi

if [ "$MODE" = "hooks" ]; then
  log_info "Tip: hooks are loaded on the next pnix-install/pnix-remove for '$STEM'."
else
  log_info "Tip: run 'pnix-install ${STEM}' to apply the changes."
fi
