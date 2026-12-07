#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/state.sh - State directory, locking, ownership token, build/src records, and versioning.

[ -n "${_PNIX_STATE_LOADED:-}" ] && return 0
_PNIX_STATE_LOADED=1

# Root directory for pnix state (token, records, snapshots).
# PNIX_STATE_DIR overrides the XDG default; the distro is appended by pnix.
pnix_state_dir() {
  local dir="${PNIX_STATE_DIR:-}"
  if [ -z "$dir" ]; then
    if [ -n "${XDG_STATE_HOME:-}" ]; then
      dir="${XDG_STATE_HOME%/}/pnix"
    else
      [ -n "${HOME:-}" ] || return 1
      dir="${HOME}/.local/state/pnix"
    fi
  fi
  _pnix_abs_path "$dir"
}

# Per-distro state directory: <root>/<distro>.
pnix_state_distro_dir() {
  local root="${1:-}" distro="${PNIX_DISTRO:-}"
  [ -n "$root" ] || root="$(pnix_state_dir)" || return 1
  [[ "$distro" =~ ^[a-z0-9][a-z0-9._-]*$ ]] || return 1
  printf '%s/%s\n' "$root" "$distro"
}

# Path to the state file: PNIX_STATE_FILE wins, else <distro>/state.
pnix_state_file() {
  local dir
  if [ -n "${PNIX_STATE_FILE:-}" ]; then
    case "$PNIX_STATE_FILE" in
      /*) ;;
      *) return 1 ;;
    esac
    printf '%s\n' "$PNIX_STATE_FILE"
    return 0
  fi
  dir="$(pnix_state_distro_dir)" || return 1
  printf '%s/%s\n' "$dir" "state"
}

# Return 0 when the path (if it exists) belongs to the current user.
pnix_state_owner_ok() {
  local path="${1:-}" owner
  [ -n "$path" ] || return 1
  [ -e "$path" ] || return 0
  owner="$(stat -c '%u' "$path" 2> /dev/null || true)"
  [ -n "$owner" ] || return 1
  [ "$owner" = "$(id -u)" ]
}

# Create the state directory and verify ownership.
pnix_state_prepare() {
  local dir file
  if [ -n "${PNIX_STATE_FILE:-}" ]; then
    case "$PNIX_STATE_FILE" in
      /*) ;;
      *)
        log_err_t msg.state_path_not_absolute "$PNIX_STATE_FILE"
        return 1
        ;;
    esac
    file="$PNIX_STATE_FILE"
    dir="$(dirname "$file")"
    mkdir -p "$dir" 2> /dev/null || return 1
  else
    dir="$(pnix_state_distro_dir)" || {
      log_err_t msg.state_distro_invalid "${PNIX_DISTRO:-}"
      return 1
    }
    mkdir -p "$dir" 2> /dev/null || return 1
    chmod 700 "$dir" 2> /dev/null || true
    file="${dir}/state"
  fi
  if [ -e "$dir" ] && ! pnix_state_owner_ok "$dir"; then
    log_err_t msg.state_dir_not_owned "$dir"
    return 1
  fi
  if [ -e "$file" ] && ! pnix_state_owner_ok "$file"; then
    log_err_t msg.state_file_not_owned "$file"
    return 1
  fi
  return 0
}

# Take the per-distro state lock; PNIX_STATE_LOCK_WAIT tunes the wait in seconds.
pnix_state_lock() {
  local dir lock wait="${PNIX_STATE_LOCK_WAIT:-10}"
  [ "${PNIX_STATE_LOCK_HELD:-0}" = "1" ] && return 0
  command -v flock > /dev/null 2>&1 || return 0
  dir="$(pnix_state_distro_dir)" || return 1
  lock="${dir}/lock"
  mkdir -p "$dir" 2> /dev/null || return 1
  exec 9> "$lock" || return 1
  if ! flock -w "$wait" 9; then
    log_err_t msg.state_lock_busy "$lock"
    return 1
  fi
  return 0
}

# Read the first matching KEY=VALUE line from a plain key=value file without sourcing it.
# Usage: pnix_kv_get <file> <KEY>
pnix_kv_get() {
  local file="${1:-}" key="${2:-}" line
  [ -n "$file" ] && [ -n "$key" ] || return 1
  [ -f "$file" ] && [ -r "$file" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    case "$line" in
      "${key}="*)
        printf '%s\n' "${line#"${key}="}"
        return 0
        ;;
    esac
  done < "$file"
  return 1
}

# Print the ownership token if it exists. Returns 1 when missing.
# PNIX_TOKEN overrides the stored token (tests or manual control).
pnix_token() {
  local file val
  if [ -n "${PNIX_TOKEN:-}" ]; then
    printf '%s\n' "$PNIX_TOKEN"
    return 0
  fi
  pnix_state_prepare || return 1
  file="$(pnix_state_file)"
  val="$(pnix_kv_get "$file" PNIX_TOKEN)" || return 1
  [ -n "$val" ] || return 1
  printf '%s\n' "$val"
}

# UTC ISO-8601 timestamp. Uses PNIX_BUILD_EPOCH when set for deterministic tests.
pnix_iso_now() {
  if [ -n "${PNIX_BUILD_EPOCH:-}" ]; then
    date -u -d "@${PNIX_BUILD_EPOCH}" '+%Y-%m-%dT%H:%M:%SZ'
    return $?
  fi
  date -u '+%Y-%m-%dT%H:%M:%SZ'
}

# Print the UTC timestamp recorded when the ownership token was created.
pnix_token_created() {
  local file val
  pnix_state_prepare || return 1
  file="$(pnix_state_file)"
  val="$(pnix_kv_get "$file" PNIX_TOKEN_CREATED)" || return 1
  [ -n "$val" ] || return 1
  printf '%s\n' "$val"
}

# Print the ownership token, creating it (and PNIX_TOKEN_CREATED) on first use.
pnix_token_ensure() {
  local file token created tmp len="${PNIX_TOKEN_LEN:-10}"
  if token="$(pnix_token)"; then
    printf '%s\n' "$token"
    return 0
  fi
  pnix_state_prepare || return 1
  token="$(LC_ALL=C tr -dc 'a-f0-9' < /dev/urandom | head -c "$len")"
  if [ "${#token}" -ne "$len" ]; then
    return 1
  fi
  created="$(pnix_iso_now)" || return 1
  file="$(pnix_state_file)"
  tmp="${file}.$$"
  printf 'PNIX_TOKEN=%s\nPNIX_TOKEN_CREATED=%s\n' "$token" "$created" > "$tmp" || return 1
  chmod 600 "$tmp" 2> /dev/null || true
  mv -f "$tmp" "$file" || return 1
  printf '%s\n' "$token"
}

# Generic state records: one "<KIND> <pkg> <rest...>" line per package.
_pnix_record_get_kind() {
  pnix_state_prepare > /dev/null 2>&1 || true
  local kind="$1" pkg="$2" file line
  [ -n "$pkg" ] || return 1
  file="$(pnix_state_file)"
  [ -r "$file" ] || return 1
  line="$(grep -F "${kind} ${pkg} " "$file" 2> /dev/null | tail -n 1)"
  [ -n "$line" ] || return 1
  printf '%s\n' "${line#"${kind} ${pkg} "}"
}

# Rewrite the state file atomically, dropping "<KIND> <pkg> *" and optionally
# appending "<KIND> <pkg> <rest>".
_pnix_record_rewrite_kind() {
  pnix_state_prepare > /dev/null 2>&1 || true
  local kind="$1" pkg="$2" rest="${3:-}" file tmp line
  [ -n "$pkg" ] || return 1
  file="$(pnix_state_file)"
  if [ -z "$rest" ] && [ ! -r "$file" ]; then
    return 0
  fi
  tmp="${file}.$$"
  : > "$tmp" || return 1
  if [ -r "$file" ]; then
    while IFS= read -r line; do
      case "$line" in
        "${kind} ${pkg} "*) continue ;;
      esac
      printf '%s\n' "$line" >> "$tmp"
    done < "$file"
  fi
  if [ -n "$rest" ]; then
    printf '%s %s %s\n' "$kind" "$pkg" "$rest" >> "$tmp"
  fi
  mv -f "$tmp" "$file"
}

# Replace the record of <pkg> with "<KIND> <pkg> <rest>", preserving the token
# and the records of other packages. Rewrites the state file atomically.
_pnix_record_set_kind() {
  local kind="$1" pkg="$2" rest="$3"
  [ -n "$pkg" ] && [ -n "$rest" ] || return 1
  _pnix_record_rewrite_kind "$kind" "$pkg" "$rest"
}

# Drop the record of <pkg>, preserving the token and other records.
_pnix_record_del_kind() {
  _pnix_record_rewrite_kind "$1" "$2"
}

# Print "<digest> <version>" recorded for a package, or fail when unknown.
pnix_record_get() {
  _pnix_record_get_kind BUILD "${1:-}"
}

# Record "<digest> <version>" for a package.
pnix_record_set() {
  local pkg="${1:-}" digest="${2:-}" version="${3:-}"
  [ -n "$pkg" ] && [ -n "$digest" ] && [ -n "$version" ] || return 1
  _pnix_record_set_kind BUILD "$pkg" "$digest $version"
}

# Drop the build record of a package.
pnix_record_del() {
  _pnix_record_del_kind BUILD "${1:-}"
}

# Source-build records: "SRC <pkg> <version> <repo dir>".
pnix_src_record_get() {
  _pnix_record_get_kind SRC "${1:-}"
}

pnix_src_record_set() {
  local pkg="${1:-}" version="${2:-}" repo="${3:-}"
  [ -n "$pkg" ] && [ -n "$version" ] && [ -n "$repo" ] || return 1
  _pnix_record_set_kind SRC "$pkg" "$version $repo"
}

pnix_src_record_del() {
  _pnix_record_del_kind SRC "${1:-}"
}

# ------------------------------------------------------------------------------
# Build version helpers. Every build gets a version higher than the previous one
# ("<base>.<epoch>"), so package managers upgrade in place and profiles no
# longer need FORCE="true".
# ------------------------------------------------------------------------------

# Base version without the revision suffix ("1.0_1" -> "1.0").
pnix_version_base() {
  local v="${1:-}"
  case "$v" in
    *_*) printf '%s\n' "${v%_*}" ;;
    *) printf '%s\n' "$v" ;;
  esac
}

# Revision suffix ("1.0_3" -> "3"); defaults to 1.
pnix_version_rev() {
  local v="${1:-}"
  case "$v" in
    *_*) printf '%s\n' "${v##*_}" ;;
    *) printf '1\n' ;;
  esac
}

# Build timestamp. PNIX_BUILD_EPOCH makes builds deterministic in tests.
pnix_build_epoch() {
  if [ -n "${PNIX_BUILD_EPOCH:-}" ]; then
    printf '%s\n' "$PNIX_BUILD_EPOCH"
    return 0
  fi
  date +%s
}

# Package version for this build: "<base>.<epoch>".
pnix_build_version() {
  local base
  base="$(pnix_version_base "${1:-}")"
  [ -n "$base" ] || return 1
  printf '%s.%s\n' "$base" "$(pnix_build_epoch)"
}
