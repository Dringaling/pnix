#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/search.sh - Repo search, result merge, session helpers, and profile install.

if ! declare -F pnix_query_driver > /dev/null 2>&1; then
  # shellcheck source=./common.sh
  . "${BASH_SOURCE[0]%/*}/common.sh"
fi

pnix_search_installed_cache() {
  local cache="${1:-}"
  : > "$cache"
  pnix_query_installed_cache --installed "$cache"
}

pnix_search_installed_manual() {
  local driver
  driver="$(pnix_query_driver)" || return 1
  "$driver" --manual 2> /dev/null
}

pnix_search_installed_version() {
  local package="$1" cache="${PNIX_SEARCH_CACHE:-}" pkg ver
  [ "${PNIX_SEARCH_INSTALLED_KNOWN:-1}" = "0" ] && return 2
  [ -n "$cache" ] && [ -f "$cache" ] || return 1
  while IFS=$'\t' read -r pkg ver; do
    if [ "$pkg" = "$package" ]; then
      printf '%s\n' "$ver"
      return 0
    fi
  done < "$cache"
  return 1
}

pnix_search_repo_rows() {
  local driver terms=() term row package
  local -A seen=()
  driver="${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-search.sh"
  [ -x "$driver" ] || {
    log_err_t msg.search_repo_unsupported
    return 1
  }
  for term in "$@"; do
    [ -n "$term" ] && terms+=("$term")
  done
  [ ${#terms[@]} -gt 0 ] || return 1
  for term in "${terms[@]}"; do
    while IFS= read -r row; do
      [ -n "$row" ] || continue
      package="${row#*$'\t'}"
      package="${package%%$'\t'*}"
      [ -n "${seen[$package]:-}" ] && continue
      seen["$package"]=1
      printf '%s\n' "$row"
    done < <("$driver" --term "$term")
  done
}

pnix_search_merge() {
  local row source name installed key existing rank i
  local -A idx=()
  local -a rows_out=() ranks=()
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    IFS=$'\t' read -r source name _ _ installed _ <<< "$row"
    case "$source" in
      profile)
        key="profile:$name"
        rank=1
        [ "$installed" = "cached" ] && rank=2
        [ "$installed" = "template" ] && rank=3
        [ "$installed" = "unused" ] && rank=4
        ;;
      catalog)
        key="pkg:$name"
        rank=5
        ;;
      repo)
        key="pkg:$name"
        rank=6
        ;;
      *)
        key="$source:$name"
        rank=7
        ;;
    esac
    if [ -n "${idx[$key]:-}" ]; then
      i="${idx[$key]}"
      existing="${rows_out[i]%%$'\t'*}"
      if [ "$source" = "catalog" ] && [ "$existing" = "repo" ]; then
        rows_out[i]="catalog+repo"$'\t'"${rows_out[i]#*$'\t'}"
        ranks[i]=5
      elif [ "$source" = "repo" ] && [ "$existing" = "catalog" ]; then
        rows_out[i]="catalog+repo"$'\t'"${rows_out[i]#*$'\t'}"
      fi
      continue
    fi
    idx[$key]=${#rows_out[@]}
    rows_out+=("$row")
    ranks+=("$rank")
  done
  for i in "${!rows_out[@]}"; do
    printf '%s\t%s\n' "${ranks[i]}" "${rows_out[i]}"
  done | sort -t $'\t' -k1,1n -k3,3 | cut -f2-
}

pnix_search_install_profiles() {
  local assume_yes="${1:-0}"
  shift || true
  local name conf warning
  local -a iargs=()
  PNIX_SEARCH_INSTALLED=()
  [ "$#" -gt 0 ] || return 0
  for name in "$@"; do
    conf="$(pnix_resolve_conf "$name" 2> /dev/null || true)"
    [ -n "$conf" ] || continue
    warning="$(pnix_list_field "$conf" WARNING || true)"
    [ -n "$warning" ] && pnix_print_warning "$warning"
  done
  [ "$assume_yes" -eq 1 ] && iargs+=(-y)
  pnix_manual_audit_begin
  if "${PNIX_INSTALL_BIN:-${PNIX_ROOT}/bin/pnix-install.sh}" "${iargs[@]}" "$@"; then
    # shellcheck disable=SC2034
    PNIX_SEARCH_INSTALLED=("$@")
    pnix_ui_ok "$(pnix_msg msg.search_install_summary "$#" 0)"
    pnix_manual_audit_end
    return 0
  fi
  pnix_ui_err "$(pnix_msg msg.search_install_summary 0 "$#")"
  pnix_manual_audit_end
  return 1
}

# Initialize temporary cache files and installed-package cache for a search or
# select session. Call pnix_search_session_cleanup in an EXIT trap.
# Usage: pnix_search_session_init [prefix]
pnix_search_session_init() {
  local prefix="${1:-search}"
  PNIX_SEARCH_CACHE="$(mktemp "${TMPDIR:-/tmp}/pnix-${prefix}-installed.XXXXXX")"
  PNIX_SEARCH_ROWS_FILE="$(mktemp "${TMPDIR:-/tmp}/pnix-${prefix}-rows.XXXXXX")"
  export PNIX_SEARCH_CACHE PNIX_SEARCH_ROWS_FILE
  if pnix_search_installed_cache "$PNIX_SEARCH_CACHE"; then
    export PNIX_SEARCH_INSTALLED_KNOWN=1
  else
    export PNIX_SEARCH_INSTALLED_KNOWN=0
  fi
}

# Remove temporary files created by pnix_search_session_init.
pnix_search_session_cleanup() {
  rm -f "${PNIX_SEARCH_CACHE:-}" "${PNIX_SEARCH_ROWS_FILE:-}"
}
