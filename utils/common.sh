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
# shellcheck source=workspace.sh
. "${_pnix_common_dir}/workspace.sh"
# shellcheck source=state.sh
. "${_pnix_common_dir}/state.sh"
# shellcheck source=config.sh
. "${_pnix_common_dir}/config.sh"
# shellcheck source=meta.sh
. "${_pnix_common_dir}/meta.sh"
# shellcheck source=help.sh
. "${_pnix_common_dir}/help.sh"
# shellcheck source=manual-audit.sh
. "${_pnix_common_dir}/manual-audit.sh"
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
export PNIX_TOKEN_LEN=10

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

# Normalized, de-duplicated names from VUP_DEPS (comments/blank lines ignored).
# Returns 1 on an invalid package name. VUP builds are xbps-only, so only
# drivers/xbps calls this; it is a generic validator, not package-manager code.
pnix_vup_deps_list() {
  local raw="${1:-}" line name
  local -A seen=()
  while IFS= read -r line; do
    line="${line%%#*}"
    for name in $line; do
      [ -n "$name" ] || continue
      if ! [[ "$name" =~ ^[a-z0-9][a-z0-9+._-]*$ ]]; then
        log_err_t msg.invalid_vup_deps_entry_use_bare "$name"
        return 1
      fi
      if [ -z "${seen[$name]:-}" ]; then
        seen["$name"]=1
        printf '%s\n' "$name"
      fi
    done
  done <<< "$raw"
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

# Succeed only when the profile conf declares at least one non-blank TAGS token.
pnix_profile_has_tags() {
  local conf="${1:-}" tags
  [ -f "$conf" ] || return 1
  tags="$(pnix_conf_field "$conf" TAGS || true)"
  tags="${tags//,/ }"
  [[ "$tags" =~ [^[:space:]] ]]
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

# Resolve the pnix-gc binary path (respects PNIX_GC_BIN).
# Usage: pnix_gc_resolve_bin
pnix_gc_resolve_bin() {
  if [ -n "${PNIX_GC_BIN:-}" ] && [ -x "${PNIX_GC_BIN}" ]; then
    printf '%s\n' "${PNIX_GC_BIN}"
  elif [ -x "${PNIX_ROOT}/bin/pnix-gc.sh" ]; then
    printf '%s\n' "${PNIX_ROOT}/bin/pnix-gc.sh"
  elif [ -x "${PNIX_ROOT}/bin/pnix-gc" ]; then
    printf '%s\n' "${PNIX_ROOT}/bin/pnix-gc"
  elif command -v pnix-gc > /dev/null 2>&1; then
    command -v pnix-gc
  fi
}

_pnix_gc_exec() {
  local gc_bin="$1" lock_held="$2"
  shift 2
  if [ -n "$gc_bin" ] && [ -x "$gc_bin" ]; then
    if [ "$lock_held" -eq 1 ]; then
      PNIX_STATE_LOCK_HELD=1 "$gc_bin" "$@"
    else
      "$gc_bin" "$@"
    fi
  else
    log_warn_t msg.pnix_gc_not_found_skipping_garbage
  fi
}

# Prompt and run pnix-gc follow-up after profile removal(s).
# Uses the shared 3-option menu (default: dry-run only); non-interactive skips safely.
# Usage: pnix_gc_prompt_followup [--assume-yes] [--assume-no] [--do-gc] [--lock-held]
pnix_gc_prompt_followup() {
  local assume_yes=0 assume_no=0 do_gc=0 lock_held=0 gc_bin=""
  local opt_dry opt_both opt_skip choice
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --assume-yes) assume_yes=1 ;;
      --assume-no) assume_no=1 ;;
      --do-gc) do_gc=1 ;;
      --lock-held) lock_held=1 ;;
    esac
    shift
  done

  if [ "${PNIX_SKIP_GC:-0}" = "1" ] || [ "${PNIX_REMOVE_SKIP_GC:-0}" = "1" ]; then
    log_info_t msg.skipped_pnix_gc
    return 0
  fi

  gc_bin="$(pnix_gc_resolve_bin)" || gc_bin=""
  if [ "$do_gc" -eq 1 ]; then
    _pnix_gc_exec "$gc_bin" "$lock_held"
  elif [ "$assume_no" -eq 1 ]; then
    log_info_t msg.skipped_pnix_gc
  elif [ "$assume_yes" -eq 1 ]; then
    _pnix_gc_exec "$gc_bin" "$lock_held"
  elif [ "${PNIX_NO_PROMPT:-0}" = "1" ]; then
    log_info_t msg.skipped_pnix_gc_non_interactive
  else
    opt_dry="$(pnix_msg msg.ui_gc_opt_dry_only)"
    opt_both="$(pnix_msg msg.ui_gc_opt_dry_then_real)"
    opt_skip="$(pnix_msg msg.ui_gc_opt_skip)"
    choice="$(pnix_ui_menu --with-desc --header "$(pnix_msg msg.ui_gc_menu_header)" -- \
      "$opt_dry"$'\t'"$(pnix_msg msg.ui_gc_opt_dry_only_desc)" \
      "$opt_both"$'\t'"$(pnix_msg msg.ui_gc_opt_dry_then_real_desc)" \
      "$opt_skip"$'\t'"$(pnix_msg msg.ui_gc_opt_skip_desc)")" || choice=""
    case "$choice" in
      "$opt_dry") _pnix_gc_exec "$gc_bin" "$lock_held" --dry-run ;;
      "$opt_both")
        _pnix_gc_exec "$gc_bin" "$lock_held" --dry-run
        if pnix_ui_confirm --default no --prompt "$(pnix_msg msg.ui_gc_confirm_real)"; then
          _pnix_gc_exec "$gc_bin" "$lock_held"
        else
          log_info_t msg.skipped_pnix_gc
        fi
        ;;
      *) log_info_t msg.skipped_pnix_gc ;;
    esac
  fi
}
