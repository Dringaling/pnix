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
# shellcheck disable=SC1091
. "${PNIX_ROOT}/utils/detect.sh"
# shellcheck source=../utils/common.sh
# shellcheck disable=SC1091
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
DO_CACHED=false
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
    -c | --cached)
      DO_CACHED=true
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
# Returns 0 when valid, 1 when fields are missing/unreadable, 2 when NAME is
# invalid (bad charset, reserved command name, or too long once prefixed).
conf_is_valid() {
  local file="$1" name
  [ -f "$file" ] || return 1
  name="$(
    # shellcheck disable=SC1090
    . "$file" > /dev/null 2>&1 || exit 1
    for v in NAME VERSION DESC DEPS; do
      [ -n "${!v+x}" ] || exit 1
    done
    printf '%s\n' "$NAME"
  )" || return 1
  conf_name_is_valid "$name" || return 2
  return 0
}

# Resolve a user-supplied profile argument to an absolute path.
# Search order: literal path -> profiles/<distro>/ -> cached_profiles/<distro>/.
resolve_conf() {
  local arg="$1" name
  if [ -f "$arg" ]; then
    readlink -f "$arg"
    return 0
  fi
  name="$arg"
  [[ "$name" != *.conf ]] && name="${name}.conf"
  if [ -f "${PROFILES_DIR}/${name}" ]; then
    readlink -f "${PROFILES_DIR}/${name}"
    return 0
  fi
  if [ -f "${CACHED_DIR}/${name}" ]; then
    readlink -f "${CACHED_DIR}/${name}"
    return 0
  fi
  return 1
}

# Ensure the profile is registered under profiles/<distro>/.
# Sets CREATED_SYMLINK=1 when a new symlink was created (for rollback).
CREATED_SYMLINK=0
CREATED_CACHED_SYMLINK=0

register_profile() {
  local conf="$1"
  local name entry
  name="$(basename "$conf")"
  entry="${PROFILES_DIR}/${name}"

  if [ -L "$entry" ]; then
    # Already a symlink: keep it, but repoint if it targets a different file.
    if [ "$(readlink -f "$entry")" != "$conf" ]; then
      ln -sfn "$conf" "$entry"
    fi
  elif [ -f "$entry" ]; then
    # Real file inside profiles/: move into cached_profiles and link back.
    if [ "$(readlink -f "$entry")" = "$conf" ]; then
      local dest="${CACHED_DIR}/${name}"
      if [ -e "$dest" ]; then
        log_err "Cannot move '$name': destination already exists at $dest"
        return 1
      fi
      mv "$entry" "$dest"
      ln -sfn "$dest" "$entry"
      log_info "Moved '$name' into ${CACHED_DIR} and re-linked."
    fi
  else
    ln -sfn "$conf" "$entry"
    CREATED_SYMLINK=1
  fi

  if [ "$DO_CACHED" = true ]; then
    local cached_entry="${CACHED_DIR}/${name}"
    if [ ! -e "$cached_entry" ] && [ ! -L "$cached_entry" ]; then
      ln -sfn "$conf" "$cached_entry"
      CREATED_CACHED_SYMLINK=1
    fi
  fi

  return 0
}

rollback_profile() {
  local conf="$1"
  local name entry cached_entry
  name="$(basename "$conf")"
  entry="${PROFILES_DIR}/${name}"
  cached_entry="${CACHED_DIR}/${name}"

  if [ "$CREATED_SYMLINK" -eq 1 ] && [ -L "$entry" ]; then
    rm -f "$entry"
    log_warn "Rolled back symlink: $entry"
  fi
  if [ "$CREATED_CACHED_SYMLINK" -eq 1 ] && [ -L "$cached_entry" ]; then
    rm -f "$cached_entry"
    log_warn "Rolled back symlink: $cached_entry"
  fi
}

# Install a single profile. Returns the backend's exit code.
install_one() {
  local conf="$1"
  local name rc=0
  name="$(basename "$conf")"

  CREATED_SYMLINK=0
  CREATED_CACHED_SYMLINK=0

  conf_is_valid "$conf" || rc=$?
  if [ "$rc" -ne 0 ]; then
    if [ "$rc" -eq 2 ]; then
      log_err "'$name' has an invalid NAME: use lowercase [a-z0-9+._-], keep it short, and avoid pnix command names."
    else
      log_err "'$name' is missing required fields (NAME, VERSION, DESC, DEPS)."
    fi
    return 1
  fi

  if ! register_profile "$conf"; then
    return 1
  fi

  log_info "Installing profile: $name"
  if ! "$DRIVER" "$conf" "${BACKEND_FLAGS[@]}"; then
    log_err "Backend failed for '$name'."
    rollback_profile "$conf"
    return 1
  fi

  if [ "$DO_LINK" = true ]; then
    local target="${PWD}/${name}"
    if [ -e "$target" ] || [ -L "$target" ]; then
      log_warn "Skipping link: '$target' already exists."
    else
      ln -sfn "$conf" "$target"
      log_info "Linked: $target -> $conf"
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
  shopt -s nullglob
  profiles=("${PROFILES_DIR}"/*.conf)
  shopt -u nullglob

  if [ ${#profiles[@]} -eq 0 ]; then
    log_warn "No profiles found in ${PROFILES_DIR}"
    exit 0
  fi

  for prof in "${profiles[@]}"; do
    if [ ! -e "$prof" ]; then
      log_warn "Skipping broken symlink: $prof"
      continue
    fi
    if ! install_one "$(readlink -f "$prof")"; then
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
