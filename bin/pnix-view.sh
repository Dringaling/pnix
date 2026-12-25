#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# bin/pnix-view.sh - Read-only profile viewer (.conf + *-hooks.sh), zero side-effects.
set -Eeuo pipefail

export PNIX_WORKSPACE_READONLY=1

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

pnix_header_show "$@"
pnix_self_update_autocheck "$@"

# ------------------------------------------------------------------------------
# 3. ARGUMENT PARSING
# ------------------------------------------------------------------------------
TARGET_ARG=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    --)
      shift
      if [ "$#" -gt 0 ]; then
        if [ -n "$TARGET_ARG" ] || [ "$#" -gt 1 ]; then
          log_err_t msg.view_only_one_profile
          exit 1
        fi
        TARGET_ARG="$1"
      fi
      break
      ;;
    -*)
      log_err_t msg.unknown_option "$1"
      exit 1
      ;;
    *)
      if [ -z "$TARGET_ARG" ]; then
        TARGET_ARG="$1"
      else
        log_err_t msg.view_only_one_profile
        exit 1
      fi
      shift
      ;;
  esac
done

IS_TTY=0
if [ "${PNIX_VIEW_FORCE_TTY:-0}" = "1" ] || { [ -t 1 ] && pnix_is_interactive; }; then
  IS_TTY=1
fi

PROFILES_DIR="$(pnix_local_profiles_dir)"
CACHED_DIR="$(pnix_local_cached_dir)"
UPSTREAM_CACHED_DIR="$(pnix_upstream_cached_dir)"

# ------------------------------------------------------------------------------
# 4. TARGET SELECTION WHEN OMITTED
# ------------------------------------------------------------------------------
if [ -z "$TARGET_ARG" ]; then
  if [ "$IS_TTY" -eq 1 ] && pnix_ui_enabled; then
    if PICKED="$(pnix_pick_profiles --source available --frontend view --single \
      --prompt "$(pnix_msg msg.ui_pick_view_profile)" \
      --header "$(pnix_msg msg.list_pick_header)")"; then
      TARGET_ARG="$PICKED"
    else
      PICK_RC=$?
      if [ "$PICK_RC" -eq 2 ]; then
        exit 0
      fi
      exit 1
    fi
  else
    log_err_t msg.view_missing_profile
    {
      for dir in "$CACHED_DIR" "$UPSTREAM_CACHED_DIR"; do
        [ -d "$dir" ] || continue
        find "$dir" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2> /dev/null || true
      done
    } | sort -u >&2
    exit 1
  fi
fi

# ------------------------------------------------------------------------------
# 5. RESOLVE PROFILE (READ-ONLY, NEVER FORK)
# ------------------------------------------------------------------------------
if ! CONF="$(pnix_resolve_conf "$TARGET_ARG" "$PROFILES_DIR" "$CACHED_DIR" "$UPSTREAM_CACHED_DIR" 2> /dev/null)"; then
  log_err_t msg.view_profile_not_found "$TARGET_ARG"
  exit 1
fi

STEM="$(pnix_conf_stem "$CONF")"
SOURCE_TAG="[REPO]"
if pnix_profile_is_local "$CONF"; then
  SOURCE_TAG="[LOCAL]"
fi

HOOKS="$(pnix_conf_hooks "$CONF")"

emit_stream() {
  printf '%s %s\n' "$SOURCE_TAG" "$STEM"
  printf '=== %s ===\n' "$(basename "$CONF")"
  cat "$CONF"
  if [ -f "$HOOKS" ]; then
    printf '\n=== %s ===\n' "$(basename "$HOOKS")"
    cat "$HOOKS"
  fi
}

# ------------------------------------------------------------------------------
# 6. OUTPUT (PAGER IN TTY, RAW STDOUT IN NON-TTY)
# ------------------------------------------------------------------------------
if [ "$IS_TTY" -eq 1 ]; then
  GUM_BIN=""
  if [ "$(pnix_ui_mode)" != "plain" ]; then
    GUM_BIN="$(pnix_ui_tool gum 2> /dev/null || command -v gum 2> /dev/null || true)"
  fi
  if [ -n "$GUM_BIN" ] && [ -x "$GUM_BIN" ]; then
    emit_stream | "$GUM_BIN" pager --soft-wrap --show-line-numbers
    exit 0
  fi
  LESS_BIN="${PNIX_LESS_BIN:-}"
  if [ -z "$LESS_BIN" ]; then
    LESS_BIN="$(command -v less 2> /dev/null || true)"
  fi
  if [ -n "$LESS_BIN" ] && [ -x "$LESS_BIN" ]; then
    emit_stream | "$LESS_BIN" -R
    exit 0
  fi
fi

emit_stream
