#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/meta.sh - Package identity, .meta descriptor R/W, stage helpers, and name/license validation.

[ -n "${_PNIX_META_LOADED:-}" ] && return 0
_PNIX_META_LOADED=1

# Return 0 when <hex> is a well-formed ownership token (10 lowercase hex chars).
pnix_token_is_valid() {
  local hex="${1:-}" len="${PNIX_TOKEN_LEN:-10}" re
  re="^[0-9a-f]{${len}}$"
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
  local name="${1:-}" mode="${2:-token}" token len="${PNIX_TOKEN_LEN:-10}" re
  [ -n "$name" ] || return 1
  if [ "$mode" = "any" ]; then
    re="^pnix-[0-9a-f]{${len}}-[a-z0-9]"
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
  local name="${1:-}" max len="${PNIX_TOKEN_LEN:-10}"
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
  max=$((64 - 5 - len - 1 - 3))
  [ "${#name}" -le "$max" ]
}

# Return 0 when the value looks like a single SPDX license identifier.
# SPDX expressions (AND/OR/WITH) are not supported; use one id per profile.
pnix_license_is_valid() {
  [[ "${1:-}" =~ ^[A-Za-z0-9][A-Za-z0-9.+-]*$ ]]
}
