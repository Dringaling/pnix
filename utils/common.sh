#!/usr/bin/env bash
# utils/common.sh - Shared helpers for pnix: logging, privilege elevation, help.

# Logging helpers. log_info -> stdout, log_warn/log_err -> stderr.
log_info() {
  printf '[INFO] %s\n' "$*"
}

log_warn() {
  printf '[WARN] %s\n' "$*" >&2
}

log_err() {
  printf '[ERROR] %s\n' "$*" >&2
}

# Run a command with root privileges.
# - If already root: run directly.
# - Else prefer sudo, then doas.
# - If neither is available: error and return 1.
# Preserves the wrapped command's exit code.
elevate() {
  if [ "$#" -eq 0 ]; then
    log_err "elevate: no command given" >&2
    return 1
  fi

  if [ "$(id -u)" -eq 0 ]; then
    "$@"
    return $?
  fi

  if command -v sudo > /dev/null 2>&1; then
    sudo "$@"
    return $?
  fi

  if command -v doas > /dev/null 2>&1; then
    doas "$@"
    return $?
  fi

  log_err "elevate: neither sudo nor doas is available" >&2
  return 1
}

# ------------------------------------------------------------------------------
# Package identity helpers.
#
# A profile's NAME is a bare base name (e.g. "xfce"). The package that pnix
# builds from it is always "pnix-<base>"; the prefix is added at build time so
# profiles never have to repeat it.
# ------------------------------------------------------------------------------

# Map a profile NAME to its package name. Idempotent: "pnix-x" stays "pnix-x".
pnix_pkg_name() {
  local name="${1:-}"
  if [ -z "$name" ]; then
    return 1
  fi
  case "$name" in
    pnix-*) printf '%s\n' "$name" ;;
    *) printf 'pnix-%s\n' "$name" ;;
  esac
}

# Return 0 when the name (with or without the "pnix-" prefix) would shadow a
# pnix command.
pnix_name_is_reserved() {
  local name="${1:-}"
  case "$name" in
    pnix-*) name="${name#pnix-}" ;;
  esac
  case "$name" in
    init | install | remove | gc | list | why) return 0 ;;
  esac
  return 1
}

# Validate a profile NAME: lowercase package charset, no CLI collision, and the
# prefixed package name must stay within the backend's length limit.
conf_name_is_valid() {
  local name="${1:-}" pkg
  if ! [[ "$name" =~ ^[a-z0-9][a-z0-9+._-]*$ ]]; then
    return 1
  fi
  if pnix_name_is_reserved "$name"; then
    return 1
  fi
  pkg="$(pnix_pkg_name "$name")" || return 1
  [ "${#pkg}" -le 64 ]
}

# Resolve the help language: PNIX_LANG -> LANG (normalized) -> en.
_pnix_help_lang() {
  local lang=""
  if [ -n "${PNIX_LANG:-}" ]; then
    lang="$PNIX_LANG"
  elif [ -n "${LANG:-}" ]; then
    lang="$LANG"
  fi
  # Normalize: strip encoding (after '.') and territory (after '_').
  lang="${lang%%.*}"
  lang="${lang%%_*}"
  if [ -z "$lang" ]; then
    lang="en"
  fi
  printf '%s\n' "$lang"
}

# Print a help file for the given script name, honoring language fallback.
# Usage: _pnix_print_help_file <script_name> <search_dir>
# Returns 0 if a file was printed, 1 otherwise.
_pnix_print_help_file() {
  local name="$1" dir="$2" lang candidate
  lang="$(_pnix_help_lang)"

  candidate="${dir}/${name}.${lang}.help"
  if [ -f "$candidate" ]; then
    cat "$candidate"
    return 0
  fi

  candidate="${dir}/${name}.en.help"
  if [ -f "$candidate" ]; then
    cat "$candidate"
    return 0
  fi

  return 1
}

# Test hook: when running under BATS, record which backend driver was invoked.
# Usage: pnix_mark_backend_called <driver_name>
pnix_mark_backend_called() {
  if [ -n "${BATS_TEST_TMPDIR:-}" ]; then
    printf '%s\n' "$1" > "${BATS_TEST_TMPDIR}/backend-called"
  fi
}

# Show help for a pnix command, concatenating pnix and backend help files.
# Usage: show_help <script_name> [search_dir] [backend_script_name]
#   script_name         e.g. "pnix-install"
#   search_dir          directory holding <script_name>.<lang>.help
#                       (default: ${PNIX_ROOT}/bin)
#   backend_script_name e.g. "xbpsix-install" (optional)
# Returns 0 on success, 1 if no help file could be found.
show_help() {
  local name="$1" search_dir="${2:-}" backend_name="${3:-}"
  local bin_dir backend_dir="" found=0

  if [ -n "$search_dir" ]; then
    bin_dir="$search_dir"
  else
    bin_dir="${PNIX_ROOT:-}/bin"
  fi

  if [ -n "$search_dir" ]; then
    # Explicit search dir: backend help lives alongside pnix help.
    backend_dir="$search_dir"
  elif [ -n "${PNIX_BACKEND:-}" ] && [ -n "${PNIX_ROOT:-}" ]; then
    backend_dir="${PNIX_ROOT}/drivers/${PNIX_BACKEND}"
  fi

  if _pnix_print_help_file "$name" "$bin_dir"; then
    found=1
  fi

  if [ -n "$backend_name" ] && [ -n "$backend_dir" ]; then
    if _pnix_print_help_file "$backend_name" "$backend_dir"; then
      found=1
    fi
  fi

  if [ "$found" -eq 0 ]; then
    log_err "No help file found for '${name}'" >&2
    return 1
  fi

  return 0
}
