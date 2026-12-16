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

# Print every ownership token recorded in installed package .meta files.
_pnix_tokens_from_meta() {
  local file token dir
  declare -F pnix_pkg_meta_dir > /dev/null 2>&1 || return 0
  dir="$(pnix_pkg_meta_dir 2> /dev/null || true)"
  [ -n "$dir" ] && [ -d "$dir" ] || return 0
  for file in "$dir"/*.meta; do
    [ -f "$file" ] || continue
    token="$(pnix_kv_get "$file" TOKEN || true)"
    [ -n "$token" ] && printf '%s\n' "$token"
  done
}

# Print every ownership token carried by an installed package name.
_pnix_tokens_from_installed() {
  declare -F pnix_list_installed_tsv > /dev/null 2>&1 || return 0
  pnix_list_installed_tsv 2> /dev/null \
    | while IFS=$'\t' read -r _ _ token _ _ _; do
      [ -n "$token" ] && [ "$token" != "-" ] && printf '%s\n' "$token"
    done
}

# Print the union of tokens used by any package on the system.
_pnix_tokens_in_use() {
  {
    _pnix_tokens_from_meta
    _pnix_tokens_from_installed
  } | LC_ALL=C sort -u
}

# Print tokens recorded in .meta files owned by <uid>.
_pnix_tokens_for_owner() {
  local want_uid="${1:-}" file token uid dir
  [ -n "$want_uid" ] || return 1
  declare -F pnix_pkg_meta_dir > /dev/null 2>&1 || return 1
  dir="$(pnix_pkg_meta_dir 2> /dev/null || true)"
  [ -n "$dir" ] && [ -d "$dir" ] || return 1
  for file in "$dir"/*.meta; do
    [ -f "$file" ] || continue
    uid="$(pnix_kv_get "$file" OWNER_UID || true)"
    [ "$uid" = "$want_uid" ] || continue
    token="$(pnix_kv_get "$file" TOKEN || true)"
    [ -n "$token" ] && printf '%s\n' "$token"
  done
}

# Print tokens recorded in .meta files owned by another user.
_pnix_tokens_for_other_owner() {
  local cur_uid="${1:-}" file token uid dir
  [ -n "$cur_uid" ] || return 1
  declare -F pnix_pkg_meta_dir > /dev/null 2>&1 || return 1
  dir="$(pnix_pkg_meta_dir 2> /dev/null || true)"
  [ -n "$dir" ] && [ -d "$dir" ] || return 1
  for file in "$dir"/*.meta; do
    [ -f "$file" ] || continue
    uid="$(pnix_kv_get "$file" OWNER_UID || true)"
    [ -n "$uid" ] && [ "$uid" != "$cur_uid" ] || continue
    token="$(pnix_kv_get "$file" TOKEN || true)"
    [ -n "$token" ] && printf '%s\n' "$token"
  done
}

# Print tokens owned by the current user that no other user also uses.
_pnix_token_reusable_for_current_user() {
  local cur_uid token
  local -A foreign=()
  cur_uid="$(pnix_current_uid 2> /dev/null || id -u)"
  while IFS= read -r token; do
    [ -n "$token" ] && foreign["$token"]=1
  done < <(_pnix_tokens_for_other_owner "$cur_uid")
  while IFS= read -r token; do
    [ -n "$token" ] || continue
    [ -n "${foreign[$token]:-}" ] && continue
    printf '%s\n' "$token"
  done < <(_pnix_tokens_for_owner "$cur_uid" | LC_ALL=C sort -u)
}

# Print the TOKEN_CREATED timestamp recorded for <token>, when present.
_pnix_token_created_for() {
  local want="${1:-}" file token created dir
  [ -n "$want" ] || return 1
  declare -F pnix_pkg_meta_dir > /dev/null 2>&1 || return 1
  dir="$(pnix_pkg_meta_dir 2> /dev/null || true)"
  [ -n "$dir" ] && [ -d "$dir" ] || return 1
  for file in "$dir"/*.meta; do
    [ -f "$file" ] || continue
    token="$(pnix_kv_get "$file" TOKEN || true)"
    [ "$token" = "$want" ] || continue
    created="$(pnix_kv_get "$file" TOKEN_CREATED || true)"
    [ -n "$created" ] || continue
    printf '%s\n' "$created"
    return 0
  done
  return 1
}

# Print a random lowercase hex token of <len> characters.
# Tests may override this function to make collisions deterministic.
_pnix_token_random() {
  local len="${1:-10}" raw
  raw="$(head -c 64 /dev/urandom | od -An -tx1 | tr -d ' \n')"
  printf '%s\n' "${raw:0:len}"
}

# Print a random token that no installed package or .meta file already uses.
pnix_token_generate_unique() {
  local len="${1:-${PNIX_TOKEN_LEN:-10}}" attempt=0 token re
  local -A used=()
  re="^[0-9a-f]{${len}}$"
  while IFS= read -r token; do
    [ -n "$token" ] && used["$token"]=1
  done < <(_pnix_tokens_in_use)
  while [ "$attempt" -lt 1000 ]; do
    attempt=$((attempt + 1))
    token="$(_pnix_token_random "$len")" || continue
    [[ "$token" =~ $re ]] || continue
    [ -n "${used[$token]:-}" ] && continue
    printf '%s\n' "$token"
    return 0
  done
  return 1
}

# Ask on /dev/tty whether to reuse an existing token. Never writes to stdout,
# because callers capture the token through command substitution.
pnix_token_reuse_ask() {
  local token="${1:-}" answer="" prompt=""
  [ -n "$token" ] || return 1
  declare -F pnix_msg > /dev/null 2>&1 || return 1
  prompt="$(pnix_msg msg.token_reuse_prompt "$token" 2> /dev/null || true)"
  [ -n "$prompt" ] || return 1
  [ -r /dev/tty ] && [ -w /dev/tty ] || return 1
  printf '%s ' "$prompt" > /dev/tty || return 1
  IFS= read -r answer < /dev/tty || return 1
  case "$answer" in
    y | Y | yes | YES) return 0 ;;
  esac
  return 1
}

# Store PNIX_TOKEN and PNIX_TOKEN_CREATED atomically, preserving other records.
pnix_token_write() {
  local token="${1:-}" created="${2:-}" file tmp line found_token=0 found_created=0 re
  local len="${PNIX_TOKEN_LEN:-10}"
  re="^[0-9a-f]{${len}}$"
  [[ "$token" =~ $re ]] || return 1
  pnix_state_prepare || return 1
  file="$(pnix_state_file)" || return 1
  [ -n "$created" ] || created="$(pnix_iso_now)" || return 1
  tmp="${file}.$$"
  : > "$tmp" || return 1
  if [ -r "$file" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      case "$line" in
        PNIX_TOKEN=*)
          line="PNIX_TOKEN=$token"
          found_token=1
          ;;
        PNIX_TOKEN_CREATED=*)
          line="PNIX_TOKEN_CREATED=$created"
          found_created=1
          ;;
      esac
      printf '%s\n' "$line" >> "$tmp" || return 1
    done < "$file"
  fi
  [ "$found_token" -eq 1 ] || printf 'PNIX_TOKEN=%s\n' "$token" >> "$tmp"
  [ "$found_created" -eq 1 ] || printf 'PNIX_TOKEN_CREATED=%s\n' "$created" >> "$tmp"
  chmod 600 "$tmp" 2> /dev/null || true
  mv -f "$tmp" "$file" || return 1
}

# Print the ownership token, creating it (and PNIX_TOKEN_CREATED) on first use.
# When an existing token belongs to the current user, an interactive run asks
# whether to reuse it; the safe default is a fresh, collision-free token.
pnix_token_ensure() {
  local token created reuse="" candidate len="${PNIX_TOKEN_LEN:-10}"
  if token="$(pnix_token)"; then
    printf '%s\n' "$token"
    return 0
  fi
  pnix_state_prepare || return 1
  if declare -F pnix_is_interactive > /dev/null 2>&1 && pnix_is_interactive; then
    while IFS= read -r candidate; do
      reuse="$candidate"
      break
    done < <(_pnix_token_reusable_for_current_user)
    if [ -n "$reuse" ] && pnix_token_reuse_ask "$reuse"; then
      created="$(_pnix_token_created_for "$reuse" || true)"
      pnix_token_write "$reuse" "$created" || return 1
      printf '%s\n' "$reuse"
      return 0
    fi
  fi
  token="$(pnix_token_generate_unique "$len")" || return 1
  created="$(pnix_iso_now)" || return 1
  pnix_token_write "$token" "$created" || return 1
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

# VUP package records: "VUP <pkg> <version> <repo dir>".
pnix_vup_record_get() {
  _pnix_record_get_kind VUP "${1:-}"
}

pnix_vup_record_set() {
  local pkg="${1:-}" version="${2:-}" repo="${3:-}"
  [ -n "$pkg" ] && [ -n "$version" ] && [ -n "$repo" ] || return 1
  _pnix_record_set_kind VUP "$pkg" "$version $repo"
}

pnix_vup_record_del() {
  _pnix_record_del_kind VUP "${1:-}"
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
