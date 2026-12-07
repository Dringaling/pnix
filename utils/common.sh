#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/common.sh - Shared helpers for pnix: logging, privilege elevation, help.

# Localized message catalogues and *_t logging helpers.
_pnix_common_dir="${BASH_SOURCE[0]%/*}"
# shellcheck source=msg.sh
. "${_pnix_common_dir}/msg.sh"
# shellcheck source=ui.sh
. "${_pnix_common_dir}/ui.sh"
# shellcheck source=cli.sh
. "${_pnix_common_dir}/cli.sh"
# shellcheck source=header.sh
. "${_pnix_common_dir}/header.sh"
# shellcheck source=hook.sh
. "${_pnix_common_dir}/hook.sh"
# shellcheck source=notify.sh
. "${_pnix_common_dir}/notify.sh"
. "${_pnix_common_dir}/snapshot.sh"
# shellcheck source=update-release.sh
. "${_pnix_common_dir}/update-release.sh"
# shellcheck source=update.sh
. "${_pnix_common_dir}/update.sh"
# shellcheck source=workspace.sh
. "${_pnix_common_dir}/workspace.sh"
# shellcheck source=ownership.sh
. "${_pnix_common_dir}/ownership.sh"
unset _pnix_common_dir

# Resolve the profile data repository. Profiles live in pnix-profiles, which is
# checked out next to pnix-cores (git submodule or sibling directory), inside
# it, or installed under XDG_DATA_HOME/pnix/pnix-profiles.
pnix_resolve_profiles_root() {
  local cand data_home
  if [ -n "${PNIX_PROFILES_ROOT:-}" ]; then
    printf '%s\n' "$PNIX_PROFILES_ROOT"
    return 0
  fi
  data_home="${XDG_DATA_HOME:-}"
  if [ -z "$data_home" ] && [ -n "${HOME:-}" ]; then
    data_home="${HOME}/.local/share"
  fi
  for cand in \
    "${PNIX_ROOT:-}" \
    "${PNIX_ROOT:-}/pnix-profiles" \
    "${PNIX_ROOT:-}/../pnix-profiles" \
    "${data_home:+${data_home}/pnix/pnix-profiles}"; do
    [ -n "$cand" ] || continue
    if [ -d "$cand/profiles" ] || [ -d "$cand/cached_profiles" ] || [ -d "$cand/templates" ]; then
      (cd "$cand" && pwd -P)
      return 0
    fi
  done
  printf '%s\n' "${PNIX_ROOT:-}"
}
PNIX_PROFILES_ROOT="$(pnix_resolve_profiles_root)"
export PNIX_PROFILES_ROOT

# Literal log_info/log_warn/log_err helpers were removed: every message must be
# catalogued through utils/msg.sh so it can be translated.

# Print a user-authored warning, prefixing every line with [WARN].
# Empty input is a no-op. Multi-line profile WARNING fields keep their line
# breaks instead of collapsing into one log line.
pnix_print_warning() {
  local text="${1:-}" line
  [ -n "$text" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    log_warn_t msg.message_2 "$line"
  done <<< "$text"
}

# Report the command that aborted the script under `set -e`.
# Called by the ERR trap installed by pnix_trap_errors.
_pnix_on_err() {
  local status="$1" line="$2" cmd="$3" src="$4"
  log_err_t msg.command_failed_exit_at "${status}" "${src}" "${line}" "${cmd}"
  log_err_t msg.aborting_re_run_with_bash_x
}

# Install a diagnostic ERR trap. Requires `set -E` (errtrace) so the trap also
# runs inside functions, command substitutions and subshells. Commands whose
# failure is handled (`if`, `&&`, `||`, `!`, `elif`) do not trigger it.
pnix_trap_errors() {
  trap '_pnix_on_err "$?" "$LINENO" "$BASH_COMMAND" "${BASH_SOURCE[0]:-}"' ERR
}

# Remove a temporary build directory created by mktemp as "${TMPDIR}/pnix-build-XXXXXX".
# Safe for EXIT/INT/TERM traps: an empty or unset value is a no-op, and only
# basenames starting with "pnix-build-" are removed, so a bad variable can never
# turn into `rm -rf ""`, `rm -rf /` or delete the current directory.
# Usage: pnix_cleanup_tmpdir "${TMP_DIR:-}"
pnix_cleanup_tmpdir() {
  local dir="${1:-}"
  [ -n "$dir" ] || return 0
  [ -d "$dir" ] || return 0
  case "$(basename "$dir")" in
    pnix-build-*) ;;
    *) return 0 ;;
  esac
  rm -rf -- "$dir"
}

# Run a command with root privileges.
# - If already root: run directly.
# - Else prefer sudo, then doas.
# - If neither is available: error and return 1.
# Preserves the wrapped command's exit code.
elevate() {
  if [ "$#" -eq 0 ]; then
    log_err_t msg.elevate_no_command_given >&2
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

  log_err_t msg.elevate_neither_sudo_nor_doas_is >&2
  return 1
}

# Refuse to run as root: pnix owns files inside the repository (profiles/,
# cached_profiles/, .pnix.state) and elevates only package-manager commands.
# PNIX_FAKE_UID is a test hook; PNIX_ALLOW_ROOT=1 is for disposable containers.
pnix_require_nonroot() {
  local uid="${PNIX_FAKE_UID:-$(id -u)}"
  if [ "$uid" -ne 0 ]; then
    return 0
  fi
  if [ "${PNIX_ALLOW_ROOT:-0}" = "1" ]; then
    log_warn_t msg.running_as_root_repository_files_will
    return 0
  fi
  log_err_t msg.refusing_to_run_as_root_pnix
  log_err_t msg.run_it_as_your_normal_user
  return 1
}

# Refuse recursive/dependency removal flags forwarded by the user.
# pnix-remove may only remove its own metapackage and helpers; orphan cleanup is
# pnix-gc's job. The backend-specific flag globs live in
# drivers/<backend>/adapter.sh (PNIX_RECURSIVE_FLAG_GLOBS) so this shared file
# stays neutral.
# Usage: pnix_reject_recursive_flags <backend> [flags...]
pnix_reject_recursive_flags() {
  local backend="${1:-}" adapter flag glob
  shift || true
  adapter="${PNIX_ROOT:-}/drivers/${backend}/adapter.sh"
  [ -r "$adapter" ] || return 0
  PNIX_RECURSIVE_FLAG_GLOBS=()
  # shellcheck source=/dev/null
  . "$adapter"
  for flag in "$@"; do
    for glob in "${PNIX_RECURSIVE_FLAG_GLOBS[@]}"; do
      # shellcheck disable=SC2254
      case "$flag" in
        $glob)
          log_err_t msg.refusing_recursive_dependency_removal_flag "$flag"
          log_err_t msg.pnix_remove_only_removes_its_own
          return 1
          ;;
      esac
    done
  done
  return 0
}

# ------------------------------------------------------------------------------
# Package identity helpers.
#
# A profile's NAME is a bare base name (e.g. "xfce"). The package that pnix
# builds is "pnix-<token>-<base>", where <token> is a random string owned by this
# checkout. The token makes the package name impossible to confuse with another
# project's package, and doubles as the marker written to backend metadata.
# ------------------------------------------------------------------------------

# Length of the ownership token, in hex chars. Changing this renames every
# package, so treat it as fixed.
PNIX_TOKEN_LEN=10

# Validate and normalize an absolute path (expanding a leading ~).
_pnix_abs_path() {
  local p="${1:-}"
  [ -n "$p" ] || return 1
  case "$p" in
    '~') p="${HOME:-}" ;;
  esac
  if [ "${p#\~/}" != "$p" ]; then
    [ -n "${HOME:-}" ] || return 1
    p="${HOME}/${p#\~/}"
  fi
  case "$p" in
    /*) ;;
    *) return 1 ;;
  esac
  case "/${p}/" in
    */../*) return 1 ;;
  esac
  printf '%s\n' "$p"
}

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
  local file token created tmp
  if token="$(pnix_token)"; then
    printf '%s\n' "$token"
    return 0
  fi
  pnix_state_prepare || return 1
  token="$(LC_ALL=C tr -dc 'a-f0-9' < /dev/urandom | head -c "$PNIX_TOKEN_LEN")"
  if [ "${#token}" -ne "$PNIX_TOKEN_LEN" ]; then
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

# Digest of a profile file, used to detect "nothing changed" between installs.
pnix_conf_digest() {
  local file
  file="$(readlink -f "${1:-}")"
  [ -f "$file" ] || return 1
  _pnix_sha256_stdin < "$file"
}

# Print the assets/ directory for a directory-layout profile.
# A flat <name>.conf does not own a shared assets/ directory.
pnix_profile_assets_dir() {
  local conf="${1:-}" dir stem assets
  [ -f "$conf" ] || return 1
  dir="$(dirname "$conf")"
  stem="$(pnix_conf_stem "$conf")" || return 1
  [ "$(basename "$dir")" = "$stem" ] || return 1
  assets="${dir}/assets"
  [ -d "$assets" ] || return 1
  printf '%s\n' "$assets"
}

# Deterministic SHA-256 over regular files under <dir>, sorted by path.
# Symlinks are skipped so a directory cannot pull in files outside itself.
# Usage: _pnix_dir_digest <dir> <label> [exclude_rel]
_pnix_dir_digest() {
  local dir="${1:-}" label="${2:-file}" exclude="${3:-}" file rel
  [ -d "$dir" ] || return 1
  {
    while IFS= read -r -d '' file; do
      rel="${file#"$dir"/}"
      [ -n "$exclude" ] && [ "$rel" = "$exclude" ] && continue
      printf '%s %s\n' "$label" "$rel"
      cat -- "$file" || return 1
    done < <(find "$dir" -type f -print0 | LC_ALL=C sort -z)
  } | _pnix_sha256_stdin
}

# Digest of a profile assets/ directory.
pnix_assets_digest() {
  _pnix_dir_digest "${1:-}" asset
}

# Digest of a whole profile: <name>.conf, <name>-hooks.sh and assets/ when
# present. Used for install idempotency so editing any of them triggers a
# rebuild.
pnix_profile_digest() {
  local conf="${1:-}" hooks assets
  [ -f "$conf" ] || return 1
  hooks="$(pnix_conf_hooks "$conf")" || return 1
  assets="$(pnix_profile_assets_dir "$conf" || true)"
  {
    printf 'conf\n'
    cat -- "$conf" || return 1
    if [ -f "$hooks" ]; then
      printf '\nhooks\n'
      cat -- "$hooks" || return 1
    fi
    if [ -n "$assets" ]; then
      printf '\nassets\n'
      pnix_assets_digest "$assets" || return 1
    fi
  } | _pnix_sha256_stdin
}

# sha256 of stdin (used by pnix_profile_digest).
_pnix_sha256_stdin() {
  if command -v sha256sum > /dev/null 2>&1; then
    sha256sum | awk '{print $1}'
  elif command -v shasum > /dev/null 2>&1; then
    shasum -a 256 | awk '{print $1}'
  else
    return 1
  fi
}

# Normalized, de-duplicated names from SRC_DEPS (comments/blank lines ignored).
# Returns 1 on an invalid package name. Source builds are xbps-only, so only
# drivers/xbps calls this; it is a generic validator, not package-manager code.
pnix_src_deps_list() {
  local raw="${1:-}" line name
  local -A seen=()
  while IFS= read -r line; do
    line="${line%%#*}"
    for name in $line; do
      [ -n "$name" ] || continue
      if ! [[ "$name" =~ ^[a-z0-9][a-z0-9+._-]*$ ]]; then
        log_err_t msg.invalid_src_deps_entry_use_bare "$name"
        return 1
      fi
      if [ -z "${seen[$name]:-}" ]; then
        seen["$name"]=1
        printf '%s\n' "$name"
      fi
    done
  done <<< "$raw"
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

# Return 0 when <hex> is a well-formed ownership token (10 lowercase hex chars).
pnix_token_is_valid() {
  local hex="${1:-}" re="^[0-9a-f]{${PNIX_TOKEN_LEN}}$"
  [[ "$hex" =~ $re ]]
}

# Current effective UID (PNIX_FAKE_UID overrides in tests).
pnix_current_uid() {
  printf '%s\n' "${PNIX_FAKE_UID:-$(id -u)}"
}

# Current username (PNIX_FAKE_USER overrides in tests).
pnix_current_user() {
  if [ -n "${PNIX_FAKE_USER:-}" ]; then
    printf '%s\n' "$PNIX_FAKE_USER"
    return 0
  fi
  id -un 2> /dev/null || printf '%s\n' "${USER:-unknown}"
}

# Extract the 10-hex ownership token from "pnix-<token>-<name>".
pnix_pkg_token_from_name() {
  local name="${1:-}" rest tok
  case "$name" in
    pnix-*-?*) ;;
    *) return 1 ;;
  esac
  rest="${name#pnix-}"
  tok="${rest%%-*}"
  pnix_token_is_valid "$tok" || return 1
  printf '%s\n' "$tok"
}

# Extract the bare profile name from "pnix-<token>-<name>[-rN]".
pnix_pkg_profile_from_name() {
  local name="${1:-}" tok rest parent
  tok="$(pnix_pkg_token_from_name "$name")" || return 1
  rest="${name#pnix-"${tok}"-}"
  [ -n "$rest" ] || return 1
  if parent="$(pnix_stage_parent "$rest" 2> /dev/null)"; then
    rest="$parent"
  fi
  printf '%s\n' "$rest"
}

# Directory holding read-only package-owned .meta files.
# PNIX_PKG_META_DIR overrides the system path in tests.
pnix_pkg_meta_dir() {
  printf '%s\n' "${PNIX_PKG_META_DIR:-/usr/share/pnix/packages}"
}

# Path to the .meta file owned by <pkg>.
pnix_pkg_meta_file() {
  local pkg="${1:-}"
  [ -n "$pkg" ] || return 1
  printf '%s/%s.meta\n' "$(pnix_pkg_meta_dir)" "$pkg"
}

# Write a read-only KEY=VALUE package descriptor (never sourced).
# Usage: pnix_pkg_meta_write <dest> <pkg> <profile> <token> <uid> <user> \
#                            <token_created> <installed_at> <distro> [stage] [parent]
pnix_pkg_meta_write() {
  local dest="$1" pkg="$2" profile="$3" token="$4" uid="$5" user="$6"
  local token_created="${7:-}" installed_at="${8:-}" distro="${9:-}"
  local stage="${10:-}" parent="${11:-}"
  [ -n "$dest" ] && [ -n "$pkg" ] && [ -n "$profile" ] && [ -n "$token" ] || return 1
  mkdir -p "$(dirname "$dest")" || return 1
  {
    printf 'SCHEMA=1\n'
    printf 'PKG_NAME=%s\n' "$pkg"
    printf 'PROFILE=%s\n' "$profile"
    printf 'TOKEN=%s\n' "$token"
    printf 'OWNER_UID=%s\n' "$uid"
    printf 'OWNER_USER=%s\n' "$user"
    if [ -n "$token_created" ]; then printf 'TOKEN_CREATED=%s\n' "$token_created"; fi
    if [ -n "$installed_at" ]; then printf 'INSTALLED_AT=%s\n' "$installed_at"; fi
    if [ -n "$distro" ]; then printf 'DISTRO=%s\n' "$distro"; fi
    if [ -n "$stage" ]; then printf 'STAGE=%s\n' "$stage"; fi
    if [ -n "$parent" ]; then printf 'PARENT=%s\n' "$parent"; fi
  } > "$dest" || return 1
  chmod 0644 "$dest" 2> /dev/null || true
}

# Read one KEY from a package .meta file without sourcing it.
# Usage: pnix_pkg_meta_get <pkg> <KEY>
pnix_pkg_meta_get() {
  local pkg="${1:-}" key="${2:-}" file
  [ -n "$pkg" ] && [ -n "$key" ] || return 1
  file="$(pnix_pkg_meta_file "$pkg")" || return 1
  pnix_kv_get "$file" "$key"
}

# Map a profile NAME to its package name: "pnix-<token>-<NAME>".
pnix_pkg_name() {
  local name="${1:-}" token="${2:-}"
  if [ -z "$name" ]; then
    return 1
  fi
  if [ -z "$token" ]; then
    token="$(pnix_token)" || return 1
  fi
  case "$name" in
    "pnix-${token}-"*) printf '%s\n' "$name" ;;
    *) printf 'pnix-%s-%s\n' "$token" "$name" ;;
  esac
}

# Return 0 when <name> looks like a pnix package name.
# Second argument "any" accepts any well-formed token (recovery mode, --force).
pnix_pkg_name_matches() {
  local name="${1:-}" mode="${2:-token}" token re
  [ -n "$name" ] || return 1
  if [ "$mode" = "any" ]; then
    re="^pnix-[0-9a-f]{${PNIX_TOKEN_LEN}}-[a-z0-9]"
    [[ "$name" =~ $re ]]
    return
  fi
  token="$(pnix_token)" || return 1
  case "$name" in
    "pnix-${token}-"?*) return 0 ;;
  esac
  return 1
}

# Split PRE_DEPS into ordered stages. Stages are separated by a line that holds
# only "---"; comments and blank lines are dropped and whitespace collapsed.
# Prints one "<stage>\t<packages>" line per non-empty stage, renumbered 1..N.
pnix_pre_deps_stages() {
  local raw="${1:-}"
  [ -n "$raw" ] || return 0
  printf '%s\n' "$raw" | awk '
    BEGIN { stage = 1 }
    {
      line = $0
      sub(/#.*/, "", line)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
      if (line == "") next
      if (line == "---") { stage++; next }
      pkgs[stage] = pkgs[stage] " " line
    }
    END {
      n = 0
      for (i = 1; i <= stage; i++) {
        if (!(i in pkgs)) continue
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", pkgs[i])
        if (pkgs[i] == "") continue
        n++
        printf "%d\t%s\n", n, pkgs[i]
      }
    }'
}

# Name of the pre-requisite helper metapackage for stage <n>.
pnix_stage_pkg_name() {
  local name="${1:-}" stage="${2:-}"
  [ -n "$name" ] && [ -n "$stage" ] || return 1
  printf '%s-r%s\n' "$name" "$stage"
}

# Parent package name of a helper ("<pkg>-r12" -> "<pkg>"); fails when <name>
# is not a helper.
pnix_stage_parent() {
  local name="${1:-}"
  if [[ "$name" =~ ^(.+)-r([0-9]+)$ ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
    return 0
  fi
  return 1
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
  local name="${1:-}" max
  if ! [[ "$name" =~ ^[a-z0-9][a-z0-9+._-]*$ ]]; then
    return 1
  fi
  if pnix_name_is_reserved "$name"; then
    return 1
  fi
  # Helper metapackages use the "-r<N>" suffix; keep it unambiguous.
  if [[ "$name" =~ -r[0-9]+$ ]]; then
    return 1
  fi
  # "pnix-" + token + "-" + NAME + "-rN" must fit in 64 chars.
  max=$((64 - 5 - PNIX_TOKEN_LEN - 1 - 3))
  [ "${#name}" -le "$max" ]
}

# Return 0 when the value looks like a single SPDX license identifier.
# SPDX expressions (AND/OR/WITH) are not supported; use one id per profile.
pnix_license_is_valid() {
  [[ "${1:-}" =~ ^[A-Za-z0-9][A-Za-z0-9.+-]*$ ]]
}

# ------------------------------------------------------------------------------
# Profile layout helpers.
#
# Upstream cached_profiles/<distro>/<name>/ is read-only. User-owned profiles
# and enabled symlinks live under local/:
#   local/profiles/<distro>/<name>        symlink, the only enabled list
#   local/cached_profiles/<distro>/<name>/ local profile definition
#   local/unused/<distro>/                archived local profiles
# A flat <name>.conf is an import source, not a stored profile.
# ------------------------------------------------------------------------------

# User-owned local profiles overlay root (XDG config by default).
# PNIX_LOCAL_PROFILES_ROOT overrides the default.
pnix_local_profiles_root() {
  local dir="${PNIX_LOCAL_PROFILES_ROOT:-}"
  if [ -z "$dir" ]; then
    if [ -n "${XDG_CONFIG_HOME:-}" ]; then
      dir="${XDG_CONFIG_HOME%/}/pnix/local"
    elif [ -n "${HOME:-}" ]; then
      dir="${HOME}/.config/pnix/local"
    else
      dir="${PNIX_PROFILES_ROOT}/local"
    fi
  fi
  _pnix_abs_path "$dir" || printf '%s\n' "$dir"
}

pnix_local_profiles_dir() {
  printf '%s/profiles/%s\n' "$(pnix_local_profiles_root)" "${PNIX_DISTRO:-}"
}

pnix_local_cached_dir() {
  printf '%s/cached_profiles/%s\n' "$(pnix_local_profiles_root)" "${PNIX_DISTRO:-}"
}

pnix_local_unused_dir() {
  printf '%s/unused/%s\n' "$(pnix_local_profiles_root)" "${PNIX_DISTRO:-}"
}

pnix_upstream_cached_dir() {
  printf '%s/cached_profiles/%s\n' "${PNIX_PROFILES_ROOT}" "${PNIX_DISTRO:-}"
}

# Print the profile definition directory (local first, then upstream), or fail.
pnix_profile_definition_dir() {
  local name="${1:-}" dir
  [ -n "$name" ] || return 1
  for dir in "$(pnix_local_cached_dir)" "$(pnix_upstream_cached_dir)"; do
    if [ -d "${dir}/${name}" ] || [ -f "${dir}/${name}.conf" ]; then
      printf '%s\n' "$dir"
      return 0
    fi
  done
  return 1
}

# Return 0 when a .conf path is inside the user-owned local overlay.
# Handles symlinked ~/.config/pnix/local by comparing canonical paths as well.
pnix_profile_is_local() {
  local conf="${1:-}" root real_root real_conf
  [ -n "$conf" ] || return 1
  root="$(pnix_local_profiles_root)"
  case "$conf" in
    "${root}/"*) return 0 ;;
  esac
  real_root="$(readlink -f "$root" 2> /dev/null || true)"
  if [ -n "$real_root" ]; then
    case "$conf" in
      "${real_root}/"*) return 0 ;;
    esac
    real_conf="$(readlink -f "$conf" 2> /dev/null || true)"
    if [ -n "$real_conf" ]; then
      case "$real_conf" in
        "${real_root}/"*) return 0 ;;
      esac
    fi
  fi
  return 1
}

# Return 0 when a .conf path is inside the read-only upstream cache.
pnix_profile_is_upstream() {
  local conf="${1:-}" dir
  dir="$(pnix_upstream_cached_dir)"
  case "$conf" in
    "${dir}/"*) return 0 ;;
  esac
  return 1
}

# Return 0 when the profile is enabled through local/profiles.
pnix_profile_is_enabled() {
  local name="${1:-}" entry
  [ -n "$name" ] || return 1
  entry="$(pnix_local_profiles_dir)/${name}"
  [ -L "$entry" ] && [ -e "$entry" ]
}

# Print the absolute path a local/profiles symlink should point to.
pnix_profile_link_target() {
  local name="${1:-}" dir
  [ -n "$name" ] || return 1
  dir="$(pnix_profile_definition_dir "$name")" || return 1
  if [ -d "${dir}/${name}" ]; then
    printf '%s\n' "${dir}/${name}"
  else
    printf '%s\n' "${dir}/${name}.conf"
  fi
}

# Print a symlink target relative to local/profiles/<distro> when possible.
pnix_profile_symlink_rel() {
  local target="${1:-}" base rel
  [ -n "$target" ] || return 1
  base="$(pnix_local_profiles_dir)"
  if rel="$(realpath --relative-to="$base" "$target" 2> /dev/null)"; then
    printf '%s\n' "$rel"
  else
    printf '%s\n' "$target"
  fi
}

# Create/update the enabled symlink for a profile.
pnix_profile_link() {
  local name="${1:-}" target="${2:-}" dir entry
  [ -n "$name" ] || return 1
  [ -n "$target" ] || target="$(pnix_profile_link_target "$name")" || return 1
  dir="$(pnix_local_profiles_dir)"
  mkdir -p "$dir" || return 1
  entry="${dir}/${name}"
  ln -sfn "$(pnix_profile_symlink_rel "$target")" "$entry"
}

# Move a non-symlink profile entry from profiles/ into cached_profiles/<stem>/.
# Prints the destination directory on success.
# Returns 2 when cached_profiles/<stem> already exists, or 1 on error.
# Usage: pnix_profile_normalize_entry <src> [cached_dir]
pnix_profile_normalize_entry() {
  local src="${1:-}" cached_dir="${2:-}" stem dest
  [ -e "$src" ] && [ ! -L "$src" ] || return 1
  [ -n "$cached_dir" ] || cached_dir="$(pnix_local_cached_dir)" || return 1
  stem="$(pnix_conf_stem "$src")" || return 1
  dest="${cached_dir}/${stem}"
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    return 2
  fi
  if [ -d "$src" ]; then
    mv "$src" "$dest" || return 1
  else
    mkdir -p "$dest" || return 1
    mv "$src" "${dest}/${stem}.conf" || return 1
  fi
  printf '%s\n' "$dest"
}

# Print the .conf path for a profiles/cached entry (directory or flat file).
# Returns 1 when the entry is missing or a broken symlink.
pnix_entry_conf() {
  local entry="${1:-}" base
  [ -n "$entry" ] || return 1
  base="$(basename "$entry")"
  if [ -d "$entry" ]; then
    base="${base%.conf}"
    printf '%s\n' "${entry}/${base}.conf"
  elif [ -f "$entry" ]; then
    printf '%s\n' "$entry"
  else
    return 1
  fi
}

# Print every readable profile .conf under a profiles/<distro> directory.
# Directory profiles and flat <name>.conf entries are both listed.
pnix_profile_confs() {
  local dir="${1:-}" entry conf
  [ -d "$dir" ] || return 0
  (
    shopt -s nullglob
    for entry in "$dir"/*; do
      conf="$(pnix_entry_conf "$entry" 2> /dev/null)" || continue
      [ -f "$conf" ] || continue
      printf '%s\n' "$conf"
    done
  )
}

# Resolve a user-supplied profile argument to its real .conf path.
# Search order: literal path -> local/profiles -> local/cached_profiles ->
# upstream/cached_profiles. The last two are searched for both a directory
# layout (<name>/<name>.conf) and a flat <name>.conf.
# Usage: pnix_resolve_conf <name-or-path> [profiles_dir] [cached_dir] [upstream_cached_dir]
pnix_resolve_conf() {
  local arg="${1:-}" profiles="${2:-}" cached="${3:-}" upstream="${4:-}"
  local name base dir
  [ -n "$arg" ] || return 1
  if [ -f "$arg" ]; then
    readlink -f "$arg"
    return 0
  fi
  profiles="${profiles:-$(pnix_local_profiles_dir)}"
  cached="${cached:-$(pnix_local_cached_dir)}"
  upstream="${upstream:-$(pnix_upstream_cached_dir)}"
  name="$arg"
  [[ "$name" != *.conf ]] && name="${name}.conf"
  base="${name%.conf}"
  for dir in "$profiles" "$cached" "$upstream"; do
    [ -n "$dir" ] || continue
    if [ -f "${dir}/${base}/${name}" ]; then
      readlink -f "${dir}/${base}/${name}"
      return 0
    fi
    if [ -f "${dir}/${name}" ]; then
      readlink -f "${dir}/${name}"
      return 0
    fi
  done
  return 1
}

# Print the hooks file that belongs to a profile .conf (it may not exist yet).
pnix_conf_hooks() {
  local conf="${1:-}" dir base
  [ -n "$conf" ] || return 1
  dir="$(dirname "$conf")"
  base="$(basename "$conf")"
  base="${base%.conf}"
  printf '%s\n' "${dir}/${base}-hooks.sh"
}

# Print the profile name (NAME default, package suffix) implied by a conf path.
pnix_conf_stem() {
  local conf="${1:-}" base
  [ -n "$conf" ] || return 1
  base="$(basename "$conf")"
  printf '%s\n' "${base%.conf}"
}

# Return 0 when a bash file parses (used to reject broken .conf/hooks files
# before they are sourced).
pnix_bash_syntax_ok() {
  local file="${1:-}"
  [ -f "$file" ] || return 1
  bash -n "$file" > /dev/null 2>&1
}

# Print a field from a profile .conf without leaking variables into the caller.
# The file must already pass `bash -n`; it is sourced in a subshell and only the
# requested value is printed. Returns 1 when the file is missing or the name is
# invalid; a missing field prints an empty line.
# Usage: pnix_conf_field <conf> <VAR>
pnix_conf_field() {
  local conf="${1:-}" name="${2:-}"
  [ -f "$conf" ] || return 1
  [[ "$name" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || return 1
  (
    # shellcheck source=/dev/null
    . "$conf" > /dev/null 2>&1 || exit 1
    printf '%s\n' "${!name:-}"
  )
}

# Return 0 when a file is regular text: no symlink, no NUL byte, UTF-8/ASCII.
# Empty files are valid text. Iconv is preferred; file(1) is a fallback.
pnix_file_is_text() {
  local file="${1:-}" encoding
  [ -f "$file" ] || return 1
  [ -L "$file" ] && return 1
  [ -s "$file" ] || return 0
  if [ -s "$file" ] && LC_ALL=C od -An -tx1 -v "$file" | tr ' ' '\n' | grep -qx '00'; then
    return 1
  fi
  if command -v iconv > /dev/null 2>&1; then
    iconv -f UTF-8 -t UTF-8 < "$file" > /dev/null 2>&1 || return 1
    return 0
  fi
  encoding="$(file --mime-encoding -b -- "$file" 2> /dev/null || true)"
  case "$encoding" in
    us-ascii | utf-8 | utf-8-bom) return 0 ;;
  esac
  return 1
}

# Validate a profile .conf as an import source or a flat file.
# Usage: pnix_conf_validate [--require-fields] <conf>
# Returns 0 when valid, 1 on missing/non-text/syntax/field errors,
# 2 when NAME is invalid (with --require-fields), 3 when NAME != stem.
pnix_conf_validate() {
  local require_fields=0 conf stem name
  if [ "${1:-}" = "--require-fields" ]; then
    require_fields=1
    shift
  fi
  conf="${1:-}"
  [ -f "$conf" ] || return 1
  [ -L "$conf" ] && return 1
  pnix_file_is_text "$conf" || return 1
  pnix_bash_syntax_ok "$conf" || return 1
  stem="$(pnix_conf_stem "$conf")" || return 1
  if [ "$require_fields" -eq 1 ]; then
    name="$(
      . "$conf" > /dev/null 2>&1 || exit 1
      for v in NAME VERSION DESC DEPS; do
        [ -n "${!v+x}" ] || exit 1
      done
      printf '%s\n' "$NAME"
    )" || return 1
    conf_name_is_valid "$name" || return 2
    [ "$name" = "$stem" ] || return 3
    return 0
  fi
  name="$(pnix_conf_field "$conf" NAME || true)"
  [ "$name" = "$stem" ] || return 1
  return 0
}

# Validate a directory-layout profile. Rejects symlinks, binary files, NAME
# mismatches, non-text hooks, and malformed .pnix-origin metadata.
pnix_profile_validate() {
  local dir="${1:-}" stem conf hooks file
  [ -d "$dir" ] || return 1
  [ -L "$dir" ] && return 1
  stem="$(basename "$dir")"
  conf="${dir}/${stem}.conf"
  [ -f "$conf" ] || return 1
  pnix_conf_validate "$conf" || return 1
  hooks="${dir}/${stem}-hooks.sh"
  if [ -e "$hooks" ] || [ -L "$hooks" ]; then
    [ -f "$hooks" ] && [ ! -L "$hooks" ] || return 1
    pnix_file_is_text "$hooks" || return 1
  fi
  while IFS= read -r -d '' file; do
    [ -d "$file" ] && continue
    [ -f "$file" ] || return 1
    [ -L "$file" ] && return 1
    pnix_file_is_text "$file" || return 1
  done < <(find "$dir" -mindepth 1 -print0 | LC_ALL=C sort -z)
  if [ -f "${dir}/.pnix-origin" ]; then
    pnix_profile_origin_read "$dir" > /dev/null || return 1
  fi
  return 0
}

# Deterministic SHA-256 digest over every file in a profile directory,
# excluding .pnix-origin metadata. Used for git-free 3-way profile sync.
pnix_profile_tree_digest() {
  _pnix_dir_digest "${1:-}" file .pnix-origin
}

# Validate .pnix-origin fields and print normalized key=value lines.
_pnix_profile_origin_format() {
  local commit="${1:-}" path="${2:-}" digest="${3:-}"
  [ -n "$commit" ] || [ -n "$digest" ] || return 1
  if [ -n "$commit" ]; then
    # Accept short hashes (>= 7 hex), SHA-1 (40), and SHA-256 (64).
    [[ "$commit" =~ ^[0-9a-f]{7,64}$ ]] || return 1
  fi
  if [ -n "$digest" ]; then
    [[ "$digest" =~ ^[0-9a-f]{64}$ ]] || return 1
  fi
  case "$path" in
    cached_profiles/*) ;;
    *) return 1 ;;
  esac
  case "/${path}/" in
    */../*) return 1 ;;
  esac
  [ -z "$commit" ] || printf 'commit=%s\n' "$commit"
  printf 'path=%s\n' "$path"
  [ -z "$digest" ] || printf 'digest=%s\n' "$digest"
}

# Read and validate .pnix-origin. Prints commit= (optional), path=, digest= (optional).
# At least one of commit or digest is required.
pnix_profile_origin_read() {
  local dir="${1:-}" file line key value commit="" path="" digest=""
  [ -n "$dir" ] || return 1
  file="${dir}/.pnix-origin"
  [ -f "$file" ] || return 1
  [ -L "$file" ] && return 1
  pnix_file_is_text "$file" || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    case "$line" in
      '' | '#'*) continue ;;
    esac
    case "$line" in
      *=*) ;;
      *) return 1 ;;
    esac
    key="${line%%=*}"
    value="${line#*=}"
    case "$key" in
      commit) commit="$value" ;;
      path) path="$value" ;;
      digest) digest="$value" ;;
    esac
  done < "$file"
  _pnix_profile_origin_format "$commit" "$path" "$digest"
}

# Write .pnix-origin atomically.
# Usage: pnix_profile_origin_write <dir> <commit_or_empty> <path> [digest]
pnix_profile_origin_write() {
  local dir="${1:-}" commit="${2:-}" path="${3:-}" digest="${4:-}" formatted tmp
  [ -n "$dir" ] && [ -n "$path" ] || return 1
  formatted="$(_pnix_profile_origin_format "$commit" "$path" "$digest")" || return 1
  mkdir -p "$dir" || return 1
  tmp="${dir}/.pnix-origin.$$"
  printf '%s\n' "$formatted" > "$tmp" || return 1
  mv -f "$tmp" "${dir}/.pnix-origin"
}

# Source the <name>-hooks.sh file that sits next to a profile .conf.
# Returns 0 when a hooks file was loaded, 1 when there is none.
pnix_load_conf_hooks() {
  local conf="${1:-}" hooks saved_hooks="${HOOKS-}" saved_disable="${HOOKS_DISABLE-}"
  hooks="$(pnix_conf_hooks "$conf")" || return 1
  [ -f "$hooks" ] || return 1
  # shellcheck source=/dev/null
  . "$hooks"
  # Gating is profile data: the hooks file must not enable or disable itself.
  HOOKS="$saved_hooks"
  HOOKS_DISABLE="$saved_disable"
  return 0
}

# Return 0 when the .conf itself defines a lifecycle hook. Inline hooks keep
# working; the hooks file is only a recommendation.
pnix_conf_has_inline_hooks() {
  local conf="${1:-}"
  [ -f "$conf" ] || return 1
  grep -Eq '^[[:space:]]*(pre_install|post_install|pre_remove|post_remove|pre_upgrade|post_upgrade|final_cleanup)[[:space:]]*\(\)' "$conf"
}

# Return 0 when a profile defines any lifecycle hook, inline in the .conf or
# in the sibling hooks file.
pnix_conf_has_hooks() {
  local conf="${1:-}" hooks
  [ -f "$conf" ] || return 1
  pnix_conf_has_inline_hooks "$conf" && return 0
  hooks="$(pnix_conf_hooks "$conf")" || return 1
  [ -f "$hooks" ] || return 1
  grep -Eq '^[[:space:]]*(pre_install|post_install|pre_remove|post_remove|pre_upgrade|post_upgrade|final_cleanup)[[:space:]]*\(\)' "$hooks"
}

# Return 0 when the HOOKS value is one the driver understands.
# Usage: pnix_hooks_setting_valid [value]
pnix_hooks_setting_valid() {
  local value="${1:-}"
  value="${value,,}"
  case "$value" in
    '' | true | 1 | yes | on | false | 0 | no | off) return 0 ;;
    *) return 1 ;;
  esac
}

# Return 0 when hooks may run. PNIX_NO_HOOKS=1 (the --no-hooks flag) wins over
# the profile's HOOKS field. Missing/empty HOOKS keeps hooks enabled;
# false/0/no/off disables them. Callers should warn on invalid values.
# Usage: pnix_hooks_enabled [HOOKS value]
pnix_hooks_enabled() {
  local value="${1:-true}"
  [ "${PNIX_NO_HOOKS:-0}" = "1" ] && return 1
  value="${value,,}"
  case "$value" in
    false | 0 | no | off) return 1 ;;
  esac
  return 0
}

# Decide whether an up-to-date profile should refresh installed packages.
# PNIX_UPDATE is the backend-neutral contract set by the frontend: 1/yes
# updates, 0/no skips. When unset, ask on a TTY (default yes); non-interactive
# runs keep the safe default (skip).
# Usage: pnix_update_requested [profile name]
pnix_update_requested() {
  local name="${1:-}"
  case "${PNIX_UPDATE:-}" in
    1 | true | yes) return 0 ;;
    0 | false | no) return 1 ;;
  esac
  pnix_is_interactive || return 1
  pnix_ui_confirm --default yes --prompt "$(pnix_msg msg.update_installed_packages_for "$name")"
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

# Path to the tracked config template.
pnix_config_template_file() {
  printf '%s\n' "${PNIX_ROOT:-}/.pnix.config"
}

# Path to the active user config file (XDG config by default).
# PNIX_CONFIG_FILE overrides the default and must resolve to an absolute path.
pnix_config_file() {
  local file="${PNIX_CONFIG_FILE:-}"
  if [ -n "$file" ]; then
    _pnix_abs_path "$file"
    return $?
  fi
  if [ -n "${XDG_CONFIG_HOME:-}" ]; then
    _pnix_abs_path "${XDG_CONFIG_HOME%/}/pnix/config"
    return $?
  fi
  [ -n "${HOME:-}" ] || return 1
  _pnix_abs_path "${HOME}/.config/pnix/config"
}

# Create the active user config from the template when it does not exist yet.
# The template is never modified; the user copy is always made user-writable.
pnix_config_ensure() {
  local file template
  file="$(pnix_config_file)" || return 1
  template="$(pnix_config_template_file)"
  [ -f "$file" ] && return 0
  mkdir -p "$(dirname "$file")" || return 1
  if [ -f "$template" ]; then
    cp -- "$template" "$file" || return 1
  else
    : > "$file" || return 1
  fi
  chmod 644 "$file" 2> /dev/null || true
}

# Print the value of a KEY=VALUE entry from one config file.
# The file is parsed, never executed: comments and blank lines are skipped,
# whitespace around the key and value is trimmed, and optional single/double
# quotes around the value are stripped. Prints the last match; returns 1 when
# the file or the key is missing.
# Usage: _pnix_config_read <KEY> <file>
_pnix_config_read() {
  local key="${1:-}" file="${2:-}" line name value
  [ -n "$key" ] || return 1
  [ -r "$file" ] || return 1
  value=""
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      '' | '#'*) continue ;;
    esac
    line="${line%%#*}"
    case "$line" in
      *=*) ;;
      *) continue ;;
    esac
    name="${line%%=*}"
    name="${name//[[:space:]]/}"
    [ "$name" = "$key" ] || continue
    value="${line#*=}"
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    value="${value%\"}"
    value="${value#\"}"
    value="${value%\'}"
    value="${value#\'}"
  done < "$file"
  [ -n "$value" ] || return 1
  printf '%s\n' "$value"
}

# Print a config value. Once the active file exists it is the source of truth;
# the tracked template is only used before install/configure creates it.
# Usage: pnix_config_get <KEY>
pnix_config_get() {
  local key="${1:-}" file template
  [ -n "$key" ] || return 1
  file="$(pnix_config_file)"
  if [ -r "$file" ]; then
    _pnix_config_read "$key" "$file"
    return
  fi
  template="$(pnix_config_template_file)"
  _pnix_config_read "$key" "$template"
}

# Update or append a KEY=VALUE line in the active config (or a given file),
# preserving comments and other keys. An empty value comments the key out.
# The tracked template is never modified: writes to the default file ensure
# `.pnix.local.config` exists first.
# Usage: pnix_config_set <KEY> <value> [file]
pnix_config_set() {
  local key="${1:-}" value="${2:-}" file="${3:-}" tmp line replaced=0 has_active=0 default_file
  [ -n "$key" ] || return 1
  [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || return 1
  default_file="$(pnix_config_file)"
  file="${file:-$default_file}"
  if [ "$file" = "$default_file" ]; then
    pnix_config_ensure || return 1
  fi
  mkdir -p "$(dirname "$file")" || return 1
  [ -f "$file" ] || : > "$file"
  if grep -Eq "^[[:space:]]*${key}[[:space:]]*=" "$file"; then
    has_active=1
  fi
  tmp="${file}.$$"
  : > "$tmp" || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    if [[ "$line" =~ ^[[:space:]]*${key}[[:space:]]*= ]]; then
      if [ "$replaced" -eq 0 ]; then
        if [ -n "$value" ]; then
          printf '%s=%s\n' "$key" "$value" >> "$tmp"
        else
          printf '# %s=\n' "$key" >> "$tmp"
        fi
        replaced=1
      fi
      continue
    fi
    if [ "$has_active" -eq 0 ] && [ "$replaced" -eq 0 ] \
      && [[ "$line" =~ ^[[:space:]]*#[[:space:]]*${key}[[:space:]]*= ]]; then
      if [ -n "$value" ]; then
        printf '%s=%s\n' "$key" "$value" >> "$tmp"
        replaced=1
      fi
      printf '%s\n' "$line" >> "$tmp"
      continue
    fi
    printf '%s\n' "$line" >> "$tmp"
  done < "$file"
  if [ "$replaced" -eq 0 ] && [ -n "$value" ]; then
    printf '%s=%s\n' "$key" "$value" >> "$tmp"
  fi
  if [ -e "$file" ]; then
    chmod --reference="$file" "$tmp" 2> /dev/null || true
  fi
  mv -f "$tmp" "$file"
}

# Read a setting with precedence: environment > active config (or template before install) > default.
# Usage: pnix_setting <KEY> [default]
pnix_setting() {
  local key="${1:-}" default="${2:-}" value
  [ -n "$key" ] || return 1
  value="${!key:-}"
  [ -n "$value" ] || value="$(pnix_config_get "$key" || true)"
  printf '%s\n' "${value:-$default}"
}

# Path to the list of editors offered by the installer.
pnix_editor_list_file() {
  printf '%s\n' "${PNIX_ROOT:-}/utils/editors.list"
}

# Print the bundled micro binary when it is executable.
# Checks the architecture slot first, then the flat fallback slot.
pnix_bundled_micro() {
  local arch candidate
  arch="$(uname -m)"
  for candidate in \
    "${PNIX_ROOT:-}/vendor/micro/${arch}/micro" \
    "${PNIX_ROOT:-}/vendor/micro/micro"; do
    if [ -x "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

# Print editors from the list that are installed, as "command|label|note".
# File order is preserved, so the list doubles as the preference order.
# Returns 1 when the list cannot be read.
# Usage: pnix_detect_editors [listfile]
pnix_detect_editors() {
  local file="${1:-}" cmd label note
  file="${file:-$(pnix_editor_list_file)}"
  [ -r "$file" ] || return 1
  while IFS='|' read -r cmd label note || [ -n "$cmd" ]; do
    case "$cmd" in
      '' | '#'*) continue ;;
    esac
    [ -n "$label" ] || label="$cmd"
    command -v "$cmd" > /dev/null 2>&1 || continue
    printf '%s|%s|%s\n' "$cmd" "$label" "$note"
  done < "$file"
}

# Print the languages offered by the installer as "code|label" lines.
pnix_languages() {
  printf '%s\n' \
    'en|English' \
    'vi|Tiếng Việt' \
    'zh|中文' \
    'ja|日本語' \
    'fr|Français' \
    'de|Deutsch' \
    'es|Español'
}

# Resolve the help language: PNIX_LANG env -> .pnix.local.config -> template -> en.
# No system LANG fallback: the checkout's config decides the interface language.
_pnix_help_lang() {
  local lang=""
  if [ -n "${PNIX_LANG:-}" ]; then
    lang="$PNIX_LANG"
  else
    lang="$(pnix_config_get PNIX_LANG || true)"
  fi
  # Normalize: strip encoding (after '.') and territory (after '_').
  lang="${lang%%.*}"
  lang="${lang%%_*}"
  if [ -z "$lang" ]; then
    lang="en"
  fi
  printf '%s\n' "$lang"
}

# Map a command or driver script name to its relative path under lang/<lang>/help/.
# Frontend commands (pnix-*) live at the top level; backend drivers (<backend>ix-*)
# live under drivers/<backend>/.
_pnix_help_rel() {
  local name="$1" backend
  name="${name%.sh}"
  case "$name" in
    pnix-*)
      printf '%s.help\n' "$name"
      ;;
    ?*ix-*)
      backend="${name%%ix-*}"
      printf 'drivers/%s/%s.help\n' "$backend" "$name"
      ;;
    *)
      printf '%s.help\n' "$name"
      ;;
  esac
}

# Resolve the help file for a command, honoring language fallback.
# A trailing ".sh" is stripped, so callers may pass "$(basename "$0")" directly.
# Usage: _pnix_help_file <script_name> [search_dir]
# When search_dir is empty, looks under ${PNIX_ROOT}/lang/<lang>/help/ with an
# English fallback. When search_dir is given (used by test fixtures), looks
# inside that directory for <name>.<lang>.help then <name>.en.help.
# Prints the file path and returns 0, or returns 1 when no file exists.
_pnix_help_file() {
  local name="$1" dir="${2:-}" lang rel root candidate
  local -a candidates=()
  name="${name%.sh}"
  lang="$(_pnix_help_lang)"

  if [ -n "$dir" ]; then
    candidates+=("${dir}/${name}.${lang}.help")
    if [ "$lang" != "en" ]; then
      candidates+=("${dir}/${name}.en.help")
    fi
  else
    root="${PNIX_ROOT:-}"
    if [ -z "$root" ]; then
      root="$(_pnix_msg_root)"
    fi
    rel="$(_pnix_help_rel "$name")"
    if [ "$lang" != "en" ]; then
      candidates+=("${root}/lang/${lang}/help/${rel}")
    fi
    candidates+=("${root}/lang/en/help/${rel}")
  fi

  for candidate in "${candidates[@]}"; do
    if [ -f "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done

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
#   search_dir          optional fixture directory holding <name>.<lang>.help
#                       (empty uses ${PNIX_ROOT}/lang/<lang>/help/)
#   backend_script_name e.g. "xbpsix-install" (optional)
# Returns 0 on success, 1 if no help file could be found.
show_help() {
  local name="$1" search_dir="${2:-}" backend_name="${3:-}"
  local candidate
  local -a help_files=()

  if candidate="$(_pnix_help_file "$name" "$search_dir")"; then
    help_files+=("$candidate")
  fi

  if [ -n "$backend_name" ]; then
    if candidate="$(_pnix_help_file "$backend_name" "$search_dir")"; then
      help_files+=("$candidate")
    fi
  fi

  if [ "${#help_files[@]}" -eq 0 ]; then
    log_err_t msg.no_help_file_found_for "${name}" >&2
    return 1
  fi

  if pnix_ui_markdown "${help_files[@]}"; then
    return 0
  fi

  cat "${help_files[@]}"
}

pnix_query_driver() {
  local driver="${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-query.sh"
  [ -x "$driver" ] || return 1
  printf '%s\n' "$driver"
}

pnix_query_installed_cache() {
  local mode="${1:-}" cache="${2:-}" driver
  [ -n "$cache" ] || return 1
  driver="$(pnix_query_driver)" || return 1
  "$driver" "$mode" > "$cache" 2> /dev/null || return 1
}
