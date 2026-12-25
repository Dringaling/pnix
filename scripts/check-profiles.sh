#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# scripts/check-profiles.sh - Validate profile directories before release/CI.
#
# Checks cached_profiles/<distro>/<name>/ and local/cached_profiles/<distro>/<name>/
# for text-only content, NAME/directory/file consistency, symlinks, and origin
# metadata. Read-only: never modifies profiles.

set -Eeuo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PNIX_ROOT="$(cd -P "${SCRIPT_DIR}/.." && pwd)"
export PNIX_ROOT

# shellcheck source=../utils/common.sh
. "${PNIX_ROOT}/utils/common.sh"
# shellcheck source=../utils/profile.sh
. "${PNIX_ROOT}/utils/profile.sh"

_usage() {
  cat << 'HELP'
Usage: check-profiles.sh [--distro <name>] [target]

Validate cached_profiles/<distro>/<name>/ and local/cached_profiles/<distro>/<name>/.
HELP
}

DISTRO=""
target=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help)
      _usage
      exit 0
      ;;
    --distro)
      [ "$#" -ge 2 ] || {
        log_err_t msg.list_missing_value "--distro"
        exit 1
      }
      DISTRO="$2"
      shift 2
      ;;
    --distro=*)
      DISTRO="${1#*=}"
      shift
      ;;
    --)
      shift
      break
      ;;
    -*)
      log_err_t msg.unknown_option "$1"
      exit 1
      ;;
    *)
      target="$1"
      shift
      ;;
  esac
done

if [ -n "$DISTRO" ]; then
  case "$DISTRO" in
    */* | *..*)
      log_err_t msg.state_distro_invalid "$DISTRO"
      exit 1
      ;;
  esac
fi

target="${target:-${1:-${PNIX_PROFILES_ROOT:-}}}"
[ -n "$target" ] || {
  log_err_t msg.check_profiles_root_missing "(empty)"
  exit 1
}
[ -d "$target" ] || {
  log_err_t msg.check_profiles_root_missing "$target"
  exit 1
}

MANIFEST_ERRORS=0
MANIFEST_WARNINGS=0
declare -A MANIFEST_OWNER=()

# Trim leading and trailing whitespace.
_pnix_trim() {
  local value="${1:-}"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  printf '%s\n' "$value"
}

# Expand and validate one manifest path; print the absolute path.
_pnix_manifest_path() {
  local conf="$1" raw="$2" path
  case "$raw" in
    *'*'* | *'?'* | *'['* | *'$'* | *'`'*)
      log_err_t msg.manifest_path_static "$conf" "$raw"
      return 1
      ;;
    '~'*) ;;
    /*) ;;
    *)
      log_err_t msg.manifest_path_static "$conf" "$raw"
      return 1
      ;;
  esac
  case "$raw" in
    '~') path="$HOME" ;;
    /*) path="$raw" ;;
    *)
      if [ "${raw#\~/}" != "$raw" ]; then
        path="$HOME/${raw#\~/}"
      elif [ "${raw#\~}" != "$raw" ]; then
        log_err_t msg.manifest_path_tilde_user "$conf" "$raw"
        return 1
      else
        log_err_t msg.manifest_path_static "$conf" "$raw"
        return 1
      fi
      ;;
  esac
  case "$path" in
    "$HOME"/*) ;;
    *)
      log_err_t msg.manifest_path_outside_home "$conf" "$raw"
      return 1
      ;;
  esac
  printf '%s\n' "$path"
}

# Check OWNED_PATHS/CONFIG_PATHS rules and cross-profile duplicates.
pnix_manifest_check() {
  local dir="${1:-}" name conf field raw line path hooks
  local -A owned=() config=()
  local before="$MANIFEST_ERRORS"
  [ -d "$dir" ] || return 1
  name="$(basename "$dir")"
  conf="${dir}/${name}.conf"
  hooks="${dir}/${name}-hooks.sh"

  if ! pnix_conf_pre_dep_profiles "$conf" > /dev/null; then
    MANIFEST_ERRORS=$((MANIFEST_ERRORS + 1))
  fi

  local vup_deps vup_mode
  vup_deps="$(pnix_conf_field "$conf" VUP_DEPS || true)"
  if [ -n "$vup_deps" ] && ! pnix_vup_deps_list "$vup_deps" > /dev/null; then
    MANIFEST_ERRORS=$((MANIFEST_ERRORS + 1))
  fi
  vup_mode="$(pnix_conf_field "$conf" VUP_MODE || true)"
  if [ -n "$vup_mode" ]; then
    case "$vup_mode" in
      prebuilt | build) ;;
      *)
        log_err_t msg.vup_invalid_mode "$vup_mode"
        MANIFEST_ERRORS=$((MANIFEST_ERRORS + 1))
        ;;
    esac
  fi

  for field in OWNED_PATHS CONFIG_PATHS; do
    raw="$(pnix_conf_field "$conf" "$field" || true)"
    while IFS= read -r line; do
      line="$(_pnix_trim "${line%%#*}")"
      [ -n "$line" ] || continue
      if ! path="$(_pnix_manifest_path "$conf" "$line")"; then
        MANIFEST_ERRORS=$((MANIFEST_ERRORS + 1))
        continue
      fi
      if [ "$field" = "OWNED_PATHS" ]; then
        owned["$path"]=1
      else
        config["$path"]=1
      fi
      if [ -n "${MANIFEST_OWNER[$path]:-}" ] \
        && [ "${MANIFEST_OWNER[$path]}" != "$name" ]; then
        log_err_t msg.manifest_path_duplicate "$name" "${MANIFEST_OWNER[$path]}" "$path"
        MANIFEST_ERRORS=$((MANIFEST_ERRORS + 1))
      else
        MANIFEST_OWNER["$path"]="$name"
      fi
      case "$path" in
        "$HOME/.config/Thunar/uca.xml" | "$HOME/.tmux.conf" | \
          "$HOME/.bashrc" | "$HOME/.zshrc" | "$HOME/.profile")
          log_warn_t msg.manifest_shared_path "$name" "$path"
          MANIFEST_WARNINGS=$((MANIFEST_WARNINGS + 1))
          ;;
      esac
    done <<< "$raw"
  done

  for path in "${!owned[@]}"; do
    if [ -n "${config[$path]:-}" ]; then
      log_err_t msg.manifest_path_overlap "$name" "$path"
      MANIFEST_ERRORS=$((MANIFEST_ERRORS + 1))
    fi
  done

  if [ -f "$hooks" ] \
    && grep -Eq '(^|[^a-zA-Z_])(post_install|post_upgrade)[[:space:]]*\(' "$hooks" \
    && ! grep -Eq '(^|[^a-zA-Z_])(post_remove|prune)[[:space:]]*\(' "$hooks" \
    && [ ${#owned[@]} -eq 0 ] && [ ${#config[@]} -eq 0 ]; then
    log_warn_t msg.manifest_no_cleanup "$name"
    MANIFEST_WARNINGS=$((MANIFEST_WARNINGS + 1))
  fi

  [ "$MANIFEST_ERRORS" -eq "$before" ]
}

if [ -n "${PNIX_TAXONOMY:-}" ]; then
  TAXONOMY="$PNIX_TAXONOMY"
elif [ -f "${target}/catalog/taxonomy.toml" ]; then
  TAXONOMY="${target}/catalog/taxonomy.toml"
else
  TAXONOMY="${PNIX_ROOT}/../pnix-profiles/catalog/taxonomy.toml"
fi
declare -A _PNIX_TAXONOMY_TAGS=()
_PNIX_HAVE_TAXONOMY=0
if [ -f "$TAXONOMY" ]; then
  while IFS= read -r _tg; do
    [ -n "$_tg" ] && _PNIX_TAXONOMY_TAGS["$_tg"]=1
  done < <(awk '/^\[tags\]/{t=1;next} /^\[/{t=0} t && /^[a-z0-9]+[ \t]*=/{sub(/[ \t]*=.*/,"");print}' "$TAXONOMY")
  _PNIX_HAVE_TAXONOMY=1
fi

count=0
bad=0
for base in "${target}/cached_profiles" "${target}/local/cached_profiles"; do
  scan_dir="$base"
  depth=2
  if [ -n "$DISTRO" ]; then
    scan_dir="${base}/${DISTRO}"
    depth=1
  fi
  [ -d "$scan_dir" ] || continue
  while IFS= read -r -d '' dir; do
    if pnix_profile_validate "$dir"; then
      count=$((count + 1))
      pnix_manifest_check "$dir" || bad=1
      _pname="$(basename "$dir")"
      _pconf="${dir}/${_pname}.conf"
      if ! pnix_profile_has_tags "$_pconf"; then
        log_err_t msg.profile_empty_tags "$_pname"
        bad=1
      elif [ "$_PNIX_HAVE_TAXONOMY" -eq 1 ]; then
        _raw_tags="$(pnix_conf_field "$_pconf" TAGS || true)"
        _raw_tags="${_raw_tags//,/ }"
        _tcount=0
        declare -A _seen_ptags=()
        for _tg in $_raw_tags; do
          _tcount=$((_tcount + 1))
          if [ -n "${_seen_ptags[$_tg]:-}" ]; then
            log_err_t msg.profile_tag_duplicate "$_tg"
            bad=1
          fi
          _seen_ptags["$_tg"]=1
          if [ -z "${_PNIX_TAXONOMY_TAGS[$_tg]+x}" ]; then
            log_err_t msg.profile_unknown_tag "$_pname" "$_tg"
            bad=1
          fi
        done
        unset _seen_ptags
        if [ "$_tcount" -lt 1 ] || [ "$_tcount" -gt 6 ]; then
          log_err_t msg.profile_tags_count_range "$_tcount" 1 6
          bad=1
        fi
      fi
    else
      log_err_t msg.check_profiles_invalid "$dir"
      bad=1
    fi
  done < <(find "$scan_dir" -mindepth "$depth" -maxdepth "$depth" -type d -print0 | LC_ALL=C sort -z)
done

if [ "$bad" -ne 0 ]; then
  exit 1
fi
if [ "$MANIFEST_WARNINGS" -gt 0 ]; then
  log_warn_t msg.check_profiles_warnings "$count" "$MANIFEST_WARNINGS"
fi
log_info_t msg.check_profiles_ok "$count"
