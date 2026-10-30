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
  show_help "$(basename "$0")" "" "${PNIX_BACKEND}ix-remove"
  exit 0
fi

PROFILES_DIR="${PNIX_ROOT}/profiles/${PNIX_DISTRO}"
CACHED_DIR="${PNIX_ROOT}/cached_profiles/${PNIX_DISTRO}"
UNUSED_DIR="${PNIX_ROOT}/unused/${PNIX_DISTRO}"
DRIVER="${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-remove.sh"

mkdir -p "$PROFILES_DIR" "$CACHED_DIR" "$UNUSED_DIR"

# ------------------------------------------------------------------------------
# 5. ARGUMENT PARSING
# ------------------------------------------------------------------------------
DO_UNUSED=false
DO_GC=false
POSITIONAL=()
BACKEND_FLAGS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h | --help)
      show_help "$(basename "$0")" "" "${PNIX_BACKEND}ix-remove"
      exit 0
      ;;
    -u | --unused)
      DO_UNUSED=true
      shift
      ;;
    --gc)
      DO_GC=true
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

if [ ${#POSITIONAL[@]} -eq 0 ]; then
  show_help "$(basename "$0")" "" "${PNIX_BACKEND}ix-remove"
  exit 1
fi

# ------------------------------------------------------------------------------
# 6. HELPERS
# ------------------------------------------------------------------------------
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

# Find the entry in profiles/<distro>/ that corresponds to a given conf file.
# Prints the entry path (may be a symlink or a real file) or nothing.
find_profile_entry() {
  local conf="$1" name link
  name="$(basename "$conf")"

  if [ -e "${PROFILES_DIR}/${name}" ] || [ -L "${PROFILES_DIR}/${name}" ]; then
    printf '%s\n' "${PROFILES_DIR}/${name}"
    return 0
  fi

  shopt -s nullglob
  for link in "${PROFILES_DIR}"/*.conf; do
    if [ -L "$link" ] && [ "$(readlink -f "$link")" = "$conf" ]; then
      printf '%s\n' "$link"
      shopt -u nullglob
      return 0
    fi
  done
  shopt -u nullglob

  return 1
}

# Move a real file into unused/<distro>/, adding a unique suffix on collision.
# The suffix is inserted before the .conf extension so globs like
# 'myapp*.conf' still match archived copies.
archive_to_unused() {
  local src="$1" base stem ext dest suffix
  base="$(basename "$src")"
  stem="$base"
  ext=""
  case "$base" in
    *.conf)
      stem="${base%.conf}"
      ext=".conf"
      ;;
  esac
  dest="${UNUSED_DIR}/${base}"
  if [ -e "$dest" ]; then
    suffix="$(date +%s)-$$"
    dest="${UNUSED_DIR}/${stem}.${suffix}${ext}"
    while [ -e "$dest" ]; do
      suffix="${suffix}-x"
      dest="${UNUSED_DIR}/${stem}.${suffix}${ext}"
    done
  fi
  mv "$src" "$dest"
  log_info "Archived: $dest"
}

# Move a real profile file from profiles/<distro>/ into cached_profiles/<distro>/,
# so profiles/ only ever holds symlinks. On name collision keep the existing
# cached entry and archive the incoming file instead (never lose data).
# Sets MOVED_TO_CACHED to the new path on success.
MOVED_TO_CACHED=""
move_to_cached() {
  local src="$1" name dest
  name="$(basename "$src")"
  dest="${CACHED_DIR}/${name}"
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    log_warn "${CACHED_DIR} already has '$name'; archiving the profiles/ entry instead."
    archive_to_unused "$src"
    return 1
  fi
  mv "$src" "$dest"
  MOVED_TO_CACHED="$dest"
  return 0
}

# ------------------------------------------------------------------------------
# 7. RESOLVE PROFILE
# ------------------------------------------------------------------------------
CONF_FILE="$(resolve_conf "${POSITIONAL[0]}")" || {
  log_err "Profile '${POSITIONAL[0]}' not found."
  exit 1
}

PROFILE_ENTRY="$(find_profile_entry "$CONF_FILE" || true)"

# ------------------------------------------------------------------------------
# 8. HAND OFF TO BACKEND DRIVER
# ------------------------------------------------------------------------------
if [ ! -x "$DRIVER" ]; then
  log_err "Backend driver not found or not executable: $DRIVER"
  exit 1
fi

log_info "Removing profile: $(basename "$CONF_FILE")"
if ! "$DRIVER" "$CONF_FILE" "${BACKEND_FLAGS[@]}"; then
  log_err "Backend failed for '$(basename "$CONF_FILE")'. Profile state left unchanged."
  exit 1
fi

# ------------------------------------------------------------------------------
# 9. UPDATE PROFILE STATE (only after backend success)
# ------------------------------------------------------------------------------
if [ -n "$PROFILE_ENTRY" ]; then
  if [ -L "$PROFILE_ENTRY" ]; then
    rm -f "$PROFILE_ENTRY"
    log_info "Removed symlink: $PROFILE_ENTRY"
  elif [ -f "$PROFILE_ENTRY" ]; then
    # profiles/ must only hold symlinks: park the real file in cached_profiles/.
    # It is archived into unused/ only when -u is given (handled below).
    if move_to_cached "$PROFILE_ENTRY"; then
      log_info "Moved into cached_profiles: $MOVED_TO_CACHED"
      CONF_FILE="$MOVED_TO_CACHED"
    fi
  fi
else
  log_warn "No entry found in ${PROFILES_DIR} for this profile."
fi

if [ "$DO_UNUSED" = true ]; then
  # Archive the real file if it lives in cached_profiles/ or the current dir.
  if [ -f "$CONF_FILE" ] && [ ! -L "$CONF_FILE" ]; then
    case "$CONF_FILE" in
      "${CACHED_DIR}"/* | "${PWD}"/*)
        archive_to_unused "$CONF_FILE"
        ;;
    esac
  fi

  # Drop any dangling symlink left in cached_profiles/.
  local_name="$(basename "$CONF_FILE")"
  if [ -L "${CACHED_DIR}/${local_name}" ]; then
    rm -f "${CACHED_DIR}/${local_name}"
    log_info "Removed cached symlink: ${CACHED_DIR}/${local_name}"
  fi
fi

# ------------------------------------------------------------------------------
# 10. GC FOLLOW-UP
# ------------------------------------------------------------------------------
GC_BIN=""
if [ -n "${PNIX_GC_BIN:-}" ] && [ -x "${PNIX_GC_BIN}" ]; then
  GC_BIN="${PNIX_GC_BIN}"
elif [ -x "${PNIX_ROOT}/bin/pnix-gc.sh" ]; then
  GC_BIN="${PNIX_ROOT}/bin/pnix-gc.sh"
elif [ -x "${PNIX_ROOT}/bin/pnix-gc" ]; then
  GC_BIN="${PNIX_ROOT}/bin/pnix-gc"
elif command -v pnix-gc > /dev/null 2>&1; then
  GC_BIN="$(command -v pnix-gc)"
fi

run_gc() {
  if [ -n "$GC_BIN" ] && [ -x "$GC_BIN" ]; then
    "$GC_BIN"
  elif command -v pnix-gc > /dev/null 2>&1; then
    pnix-gc
  else
    log_warn "pnix-gc not found; skipping garbage collection."
  fi
}

if [ "$DO_GC" = true ]; then
  run_gc
elif [ "${PNIX_NO_PROMPT:-0}" = "1" ]; then
  log_info "Skipped pnix-gc (non-interactive)."
else
  printf "[?] Do you want to run 'pnix-gc' to clean up orphaned dependencies now? [y/N] "
  # read returns non-zero on EOF (e.g. closed stdin); default to "no".
  read -r answer || answer=""
  case "$answer" in
    y | Y | yes | YES) run_gc ;;
    *) log_info "Skipped pnix-gc." ;;
  esac
fi

log_info "Profile '$(basename "$CONF_FILE")' removed."
