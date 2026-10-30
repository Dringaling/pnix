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

# Resolve a user-supplied profile argument to its .conf path.
# Search order: literal path -> profiles/<distro>/<name>/<name>.conf ->
# profiles/<distro>/<name>.conf -> cached_profiles/<distro>/<name>/<name>.conf ->
# cached_profiles/<distro>/<name>.conf.
resolve_conf() {
  local arg="$1" name base
  if [ -f "$arg" ]; then
    readlink -f "$arg"
    return 0
  fi
  name="$arg"
  [[ "$name" != *.conf ]] && name="${name}.conf"
  base="${name%.conf}"
  if [ -f "${PROFILES_DIR}/${base}/${name}" ]; then
    readlink -f "${PROFILES_DIR}/${base}/${name}"
    return 0
  fi
  if [ -f "${PROFILES_DIR}/${name}" ]; then
    readlink -f "${PROFILES_DIR}/${name}"
    return 0
  fi
  if [ -f "${CACHED_DIR}/${base}/${name}" ]; then
    readlink -f "${CACHED_DIR}/${base}/${name}"
    return 0
  fi
  if [ -f "${CACHED_DIR}/${name}" ]; then
    readlink -f "${CACHED_DIR}/${name}"
    return 0
  fi
  return 1
}

# Import an external .conf into cached_profiles/<distro>/<stem>/.
# Moves the .conf, links a sibling <stem>-hooks.sh (when present) into the same
# directory, and records what is needed to undo the move if the build fails.
IMPORTED_DIR=""
IMPORTED_CONF=""
IMPORTED_HOOKS=""
IMPORTED_ORIG=""
IMPORTED_LINK=""
import_profile() {
  local conf="$1" stem dir src_hooks
  stem="$(pnix_conf_stem "$conf")"
  dir="${CACHED_DIR}/${stem}"
  if [ -e "$dir" ] || [ -L "$dir" ]; then
    log_err "Cached profile '${stem}' already exists at $dir; remove it first or rename NAME."
    return 1
  fi
  if [ -e "${CACHED_DIR}/${stem}.conf" ] || [ -L "${CACHED_DIR}/${stem}.conf" ]; then
    log_err "A flat cached profile already exists at ${CACHED_DIR}/${stem}.conf; run pnix-gc or remove it first."
    return 1
  fi
  src_hooks="$(dirname "$conf")/${stem}-hooks.sh"
  mkdir -p "$dir" || return 1
  mv "$conf" "${dir}/${stem}.conf" || return 1
  IMPORTED_DIR="$dir"
  IMPORTED_CONF="${dir}/${stem}.conf"
  IMPORTED_ORIG="$conf"
  # Keep the caller's path usable: replace the moved file with a symlink.
  ln -sfn "$IMPORTED_CONF" "$IMPORTED_ORIG"
  IMPORTED_LINK="$IMPORTED_ORIG"
  if [ -f "$src_hooks" ]; then
    ln -sfn "$src_hooks" "${dir}/${stem}-hooks.sh"
    IMPORTED_HOOKS="${dir}/${stem}-hooks.sh"
    log_info "Linked hooks file: ${dir}/${stem}-hooks.sh -> $src_hooks"
  fi
  log_info "Imported profile into ${dir}"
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
  if [ -n "$IMPORTED_DIR" ]; then
    if [ -n "$IMPORTED_LINK" ] && [ -L "$IMPORTED_LINK" ]; then
      rm -f "$IMPORTED_LINK"
    fi
    if [ -n "$IMPORTED_HOOKS" ]; then
      rm -f "$IMPORTED_HOOKS"
    fi
    if [ -n "$IMPORTED_ORIG" ] && [ -f "$IMPORTED_CONF" ]; then
      mv "$IMPORTED_CONF" "$IMPORTED_ORIG" || true
      log_warn "Restored external profile: $IMPORTED_ORIG"
    fi
    rmdir "$IMPORTED_DIR" 2> /dev/null || true
  fi
}

# Install a single profile. Returns the backend's exit code.
install_one() {
  local conf="$1" stem hooks rc=0
  stem="$(pnix_conf_stem "$conf")"

  CREATED_SYMLINK=0
  IMPORTED_DIR=""
  IMPORTED_CONF=""
  IMPORTED_HOOKS=""
  IMPORTED_ORIG=""
  IMPORTED_LINK=""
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

  if ! register_profile "$conf"; then
    return 1
  fi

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
