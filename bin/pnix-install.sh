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

# ------------------------------------------------------------------------------
# 3. DETECT ENVIRONMENT
# ------------------------------------------------------------------------------
pnix_detect_env
pnix_trap_errors
pnix_require_nonroot || exit 1

# ------------------------------------------------------------------------------
# 4. HELP
# ------------------------------------------------------------------------------
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help "$(basename "$0")" "" "${PNIX_BACKEND}ix-install"
  exit 0
fi

PROFILES_DIR="${PNIX_ROOT}/profiles/${PNIX_DISTRO}"
CACHED_DIR="${PNIX_ROOT}/cached_profiles/${PNIX_DISTRO}"
DRIVER="${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-install.sh"

mkdir -p "$PROFILES_DIR" "$CACHED_DIR"

# ------------------------------------------------------------------------------
# 5. ARGUMENT PARSING
# ------------------------------------------------------------------------------
DO_ALL=false
DO_LINK=false
DO_OVERWRITE=false
ASSUME_YES=false
ASSUME_NO=false
POSITIONAL=()
BACKEND_FLAGS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h | --help)
      show_help "$(basename "$0")" "" "${PNIX_BACKEND}ix-install"
      exit 0
      ;;
    -a | --all)
      DO_ALL=true
      shift
      ;;
    -l | --link)
      DO_LINK=true
      shift
      ;;
    -o | --overwrite)
      DO_OVERWRITE=true
      shift
      ;;
    -y | --yes | --assume-yes | --no-confirm)
      ASSUME_YES=true
      shift
      ;;
    --assume-no)
      ASSUME_NO=true
      shift
      ;;
    --no-hooks)
      export PNIX_NO_HOOKS=1
      shift
      ;;
    --)
      shift
      BACKEND_FLAGS=("$@")
      break
      ;;
    -*)
      log_err "Unknown option: $1"
      exit 1
      ;;
    *)
      POSITIONAL+=("$1")
      shift
      ;;
  esac
done

if [ "$DO_ALL" = false ] && [ ${#POSITIONAL[@]} -eq 0 ]; then
  show_help "$(basename "$0")" "" "${PNIX_BACKEND}ix-install"
  exit 1
fi

if [ "$ASSUME_YES" = true ] && [ "$ASSUME_NO" = true ]; then
  log_warn "-y/--yes/--assume-yes/--no-confirm and --assume-no were both given; --assume-no wins."
fi

# ------------------------------------------------------------------------------
# 6. HELPERS
# ------------------------------------------------------------------------------
# Validate that a .conf defines the required fields and a valid NAME.
# Returns 0 when valid, 1 when fields are missing/unreadable or the file is not
# valid bash, 2 when NAME is invalid (bad charset, reserved command name, or too
# long once prefixed).
conf_is_valid() {
  local file="$1" name
  [ -f "$file" ] || return 1
  pnix_bash_syntax_ok "$file" || return 1
  name="$(
    . "$file" > /dev/null 2>&1 || exit 1
    for v in NAME VERSION DESC DEPS; do
      [ -n "${!v+x}" ] || exit 1
    done
    printf '%s\n' "$NAME"
  )" || return 1
  conf_name_is_valid "$name" || return 2
  return 0
}

# Resolve a user-supplied profile argument to its real .conf path.
resolve_conf() {
  pnix_resolve_conf "${1:-}" "$PROFILES_DIR" "$CACHED_DIR"
}

# Import an external .conf into cached_profiles/<distro>/<stem>/.
# Copies the .conf and a sibling <stem>-hooks.sh (when present); the caller's
# files are never modified. Re-running with identical content reuses the cached
# copy; different content asks before replacing it (Enter = no).
IMPORTED_DIR=""
IMPORTED_CONF=""
IMPORTED_HOOKS=""
IMPORTED_NEW=0
# Ask before replacing an existing cached profile whose content differs.
# Enter (and any answer other than y/yes) keeps the cached copy.
# --overwrite skips the question; non-interactive runs default to "no".
pnix_import_overwrite_ok() {
  local dir="${1:-}" answer=""
  if [ "$DO_OVERWRITE" = true ]; then
    return 0
  fi
  if [ "${PNIX_NO_PROMPT:-0}" = "1" ]; then
    return 1
  fi
  if [ "${PNIX_ASSUME_TTY:-0}" != "1" ] && [ ! -t 0 ]; then
    return 1
  fi
  printf 'Cached profile at %s differs from the source. Overwrite it? [y/N] ' "$dir"
  read -r answer || answer=""
  case "$answer" in
    y | Y | yes | YES) return 0 ;;
    *) return 1 ;;
  esac
}

import_profile() {
  local conf="$1" stem dir src_hooks cached_hooks move_source=0
  local tmp_conf tmp_hooks
  # Files already inside profiles/ are pnix-managed entries: move them.
  # External caller files are only copied and must stay untouched.
  case "$conf" in
    "${PROFILES_DIR}"/*) move_source=1 ;;
  esac
  stem="$(pnix_conf_stem "$conf")"
  dir="${CACHED_DIR}/${stem}"
  src_hooks="$(dirname "$conf")/${stem}-hooks.sh"
  cached_hooks="${dir}/${stem}-hooks.sh"
  if [ -e "$dir" ] || [ -L "$dir" ]; then
    if [ -f "${dir}/${stem}.conf" ] && cmp -s "$conf" "${dir}/${stem}.conf" \
      && { [ ! -f "$src_hooks" ] || { [ -f "$cached_hooks" ] && cmp -s "$src_hooks" "$cached_hooks"; }; }; then
      IMPORTED_DIR="$dir"
      IMPORTED_CONF="${dir}/${stem}.conf"
      IMPORTED_NEW=0
      log_info "Profile already imported at ${dir}; source left unchanged."
      return 0
    fi
    if ! pnix_import_overwrite_ok "$dir"; then
      log_err "Cached profile '${stem}' already exists at $dir with different content."
      log_err "Source left unchanged. Answer y, or re-run with --overwrite, to replace the cached copy."
      return 1
    fi
    tmp_conf="${dir}/.${stem}.conf.new.$$"
    tmp_hooks="${dir}/.${stem}-hooks.sh.new.$$"
    if ! cp --preserve=mode,timestamps "$conf" "$tmp_conf"; then
      rm -f "$tmp_conf"
      return 1
    fi
    if [ -f "$src_hooks" ] && ! cp --preserve=mode,timestamps "$src_hooks" "$tmp_hooks"; then
      rm -f "$tmp_conf" "$tmp_hooks"
      return 1
    fi
    if ! mv -f "$tmp_conf" "${dir}/${stem}.conf"; then
      rm -f "$tmp_conf" "$tmp_hooks"
      return 1
    fi
    if [ -f "$src_hooks" ]; then
      if ! mv -f "$tmp_hooks" "$cached_hooks"; then
        return 1
      fi
      IMPORTED_HOOKS="$cached_hooks"
      log_info "Overwrote hooks file: ${cached_hooks} (source left unchanged)"
    else
      rm -f "$cached_hooks"
      IMPORTED_HOOKS=""
    fi
    if [ "$move_source" -eq 1 ]; then
      rm -f "$conf"
      [ ! -f "$src_hooks" ] || rm -f "$src_hooks"
    fi
    IMPORTED_DIR="$dir"
    IMPORTED_CONF="${dir}/${stem}.conf"
    IMPORTED_NEW=0
    log_info "Overwrote cached profile at ${dir} (source left unchanged)"
    return 0
  fi
  if [ -e "${CACHED_DIR}/${stem}.conf" ] || [ -L "${CACHED_DIR}/${stem}.conf" ]; then
    log_err "A flat cached profile already exists at ${CACHED_DIR}/${stem}.conf; run pnix-gc or remove it first."
    return 1
  fi
  mkdir -p "$dir" || return 1
  if ! cp --preserve=mode,timestamps "$conf" "${dir}/${stem}.conf"; then
    rm -f "${dir}/${stem}.conf"
    rmdir "$dir" 2> /dev/null || true
    return 1
  fi
  IMPORTED_DIR="$dir"
  IMPORTED_CONF="${dir}/${stem}.conf"
  IMPORTED_NEW=1
  if [ -f "$src_hooks" ]; then
    if ! cp --preserve=mode,timestamps "$src_hooks" "${dir}/${stem}-hooks.sh"; then
      rm -f "${dir}/${stem}-hooks.sh" "${dir}/${stem}.conf"
      rmdir "$dir" 2> /dev/null || true
      IMPORTED_DIR=""
      IMPORTED_CONF=""
      IMPORTED_NEW=0
      return 1
    fi
    IMPORTED_HOOKS="${dir}/${stem}-hooks.sh"
    log_info "Copied hooks file: ${dir}/${stem}-hooks.sh (source left unchanged)"
  fi
  if [ "$move_source" -eq 1 ]; then
    rm -f "$conf"
    [ ! -f "$src_hooks" ] || rm -f "$src_hooks"
    log_info "Imported profile into ${dir} (moved from ${PROFILES_DIR})"
  else
    log_info "Imported profile into ${dir} (source left unchanged)"
  fi
  return 0
}

# Ensure the profile is registered under profiles/<distro>/.
# Sets REGISTERED_CONF/REGISTERED_ENTRY for the build and cleanup steps.
# CREATED_SYMLINK=1 marks a new symlink so a failed build can roll it back.
CREATED_SYMLINK=0
REGISTERED_CONF=""
REGISTERED_ENTRY=""
register_profile() {
  local conf="$1" stem target entry flat_entry
  stem="$(pnix_conf_stem "$conf")"
  entry="${PROFILES_DIR}/${stem}"
  flat_entry="${PROFILES_DIR}/${stem}.conf"

  case "$conf" in
    "${CACHED_DIR}/${stem}/"*)
      target="$(dirname "$conf")"
      ;;
    "${CACHED_DIR}"/*)
      # Single-file cached profile: keep the entry pointed at the file.
      target="$conf"
      entry="$flat_entry"
      ;;
    *)
      import_profile "$conf" || return 1
      conf="$IMPORTED_CONF"
      target="$IMPORTED_DIR"
      ;;
  esac

  # Directory layout: drop a stale flat symlink left by an older install.
  if [ "$target" = "$IMPORTED_DIR" ] && [ -L "$flat_entry" ]; then
    rm -f "$flat_entry"
    log_info "Replaced single-file entry '$flat_entry' with the profile directory."
  fi

  if [ -L "$entry" ]; then
    if [ "$(readlink -f "$entry")" != "$(readlink -f "$target")" ]; then
      ln -sfn "$target" "$entry"
    fi
  elif [ -e "$entry" ]; then
    log_err "Cannot register '${stem}': '$entry' already exists and is not a symlink (run pnix-gc)."
    return 1
  else
    ln -sfn "$target" "$entry"
    CREATED_SYMLINK=1
  fi

  REGISTERED_CONF="$conf"
  REGISTERED_ENTRY="$entry"
  return 0
}

rollback_profile() {
  local entry="${REGISTERED_ENTRY:-}"
  if [ "$CREATED_SYMLINK" -eq 1 ] && [ -L "$entry" ]; then
    rm -f "$entry"
    log_warn "Rolled back symlink: $entry"
  fi
  # Only remove files this run copied; a reused cached profile is left alone.
  if [ "$IMPORTED_NEW" -eq 1 ] && [ -n "$IMPORTED_DIR" ]; then
    if [ -n "$IMPORTED_HOOKS" ]; then
      rm -f "$IMPORTED_HOOKS"
    fi
    [ -z "$IMPORTED_CONF" ] || rm -f "$IMPORTED_CONF"
    rmdir "$IMPORTED_DIR" 2> /dev/null || true
  fi
}

# Print a profile WARNING and ask before installing. Enter keeps the default
# "no". PNIX_NO_PROMPT/non-TTY also uses that default, so unattended runs must
# pass -y/--yes to accept a warning.
pnix_confirm_profile_warning() {
  local stem="$1" warning="$2" answer=""
  [ -n "${warning//[[:space:]]/}" ] || return 0
  pnix_print_warning "$warning"
  if [ "$ASSUME_NO" = true ]; then
    log_err "Profile '${stem}' declares a WARNING; refusing to install (--assume-no)."
    return 1
  fi
  if [ "$ASSUME_YES" = true ]; then
    return 0
  fi
  if [ "${PNIX_NO_PROMPT:-0}" = "1" ] \
    || { [ "${PNIX_ASSUME_TTY:-0}" != "1" ] && [ ! -t 0 ]; }; then
    log_err "Profile '${stem}' declares a WARNING; not installing (default answer is no)."
    log_err "Review it and re-run with -y (or --yes) to accept."
    return 1
  fi
  printf "Continue installing '%s'? [y/N] " "$stem"
  read -r answer || answer=""
  case "$answer" in
    y | Y | yes | YES) return 0 ;;
    *)
      log_info "Skipped profile '${stem}'."
      return 1
      ;;
  esac
}

# Install a single profile. Returns the backend's exit code.
install_one() {
  local conf="$1" stem hooks warning rc=0
  stem="$(pnix_conf_stem "$conf")"

  CREATED_SYMLINK=0
  IMPORTED_DIR=""
  IMPORTED_CONF=""
  IMPORTED_HOOKS=""
  IMPORTED_NEW=0
  REGISTERED_CONF="$conf"
  REGISTERED_ENTRY=""

  conf_is_valid "$conf" || rc=$?
  if [ "$rc" -ne 0 ]; then
    if [ "$rc" -eq 2 ]; then
      log_err "'${stem}.conf' has an invalid NAME: use lowercase [a-z0-9+._-], keep it short, and avoid pnix command names."
    else
      log_err "'${stem}.conf' is missing required fields (NAME, VERSION, DESC, DEPS) or is not valid bash."
    fi
    return 1
  fi

  warning="$(pnix_conf_field "$conf" WARNING || true)"
  pnix_confirm_profile_warning "$stem" "$warning" || return 1

  if ! register_profile "$conf"; then
    return 1
  fi

  # Hooks disabled by --no-hooks or HOOKS=false: skip validation and tips.
  # The driver still warns when the profile actually defines hooks.
  if pnix_hooks_enabled "$(pnix_conf_field "$conf" HOOKS || true)"; then
    hooks="$(pnix_conf_hooks "$REGISTERED_CONF")"
    if [ -f "$hooks" ] && ! pnix_bash_syntax_ok "$hooks"; then
      log_err "Hooks file has a syntax error: $hooks"
      rollback_profile
      return 1
    fi

    # Both layouts are valid; nudge towards the directory layout and split hooks.
    if [ "$(dirname "$REGISTERED_CONF")" = "$CACHED_DIR" ]; then
      log_info "Tip: store this profile as ${CACHED_DIR}/${stem}/${stem}.conf and keep hooks in ${stem}-hooks.sh."
    fi
    if [ ! -f "$hooks" ] && pnix_conf_has_inline_hooks "$REGISTERED_CONF"; then
      log_info "Tip: move post_install()/post_remove() into ${hooks} so they can be shellchecked and tested."
    fi
  fi

  log_info "Installing profile: ${stem}"
  if ! "$DRIVER" "$REGISTERED_CONF" "${BACKEND_FLAGS[@]}"; then
    log_err "Backend failed for '${stem}'."
    rollback_profile
    return 1
  fi

  if [ "$DO_LINK" = true ]; then
    local link_name target
    link_name="$(basename "$REGISTERED_ENTRY")"
    target="${PWD}/${link_name}"
    if [ -e "$target" ] || [ -L "$target" ]; then
      log_warn "Skipping link: '$target' already exists."
    else
      ln -sfn "$(readlink -f "$REGISTERED_ENTRY")" "$target"
      log_info "Linked: $target -> $(readlink -f "$REGISTERED_ENTRY")"
    fi
  fi

  return 0
}

# ------------------------------------------------------------------------------
# 7. DISPATCH
# ------------------------------------------------------------------------------
if [ ! -x "$DRIVER" ]; then
  log_err "Backend driver not found or not executable: $DRIVER"
  exit 1
fi

EXIT_CODE=0

if [ "$DO_ALL" = true ]; then
  mapfile -t profiles < <(pnix_profile_confs "$PROFILES_DIR")

  if [ ${#profiles[@]} -eq 0 ]; then
    log_warn "No profiles found in ${PROFILES_DIR}"
    exit 0
  fi

  for prof in "${profiles[@]}"; do
    if ! install_one "$prof"; then
      EXIT_CODE=1
    fi
  done
else
  CONF_FILE="$(resolve_conf "${POSITIONAL[0]}")" || {
    log_err "Profile '${POSITIONAL[0]}' not found."
    exit 1
  }
  if ! install_one "$CONF_FILE"; then
    EXIT_CODE=1
  fi
fi

exit "$EXIT_CODE"
