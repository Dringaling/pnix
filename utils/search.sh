#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/search.sh - Search result assembly, preview and profile install.

if ! declare -F pnix_query_driver > /dev/null 2>&1; then
  # shellcheck source=./common.sh
  . "${BASH_SOURCE[0]%/*}/common.sh"
fi
if ! declare -F pnix_preview_render > /dev/null 2>&1; then
  # shellcheck source=./preview.sh
  . "${BASH_SOURCE[0]%/*}/preview.sh"
fi
if ! declare -F pnix_preview_line_deps > /dev/null 2>&1; then
  # shellcheck source=./preview-fields.sh
  . "${BASH_SOURCE[0]%/*}/preview-fields.sh"
fi
if ! declare -F pnix_index_load > /dev/null 2>&1; then
  # shellcheck source=./index.sh
  . "${BASH_SOURCE[0]%/*}/index.sh"
fi

pnix_search_query_driver() {
  pnix_query_driver
}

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

pnix_search_package_deps() {
  local package="${1:-}" driver
  [ -n "$package" ] || return 1
  driver="${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-search.sh"
  [ -x "$driver" ] || return 1
  "$driver" --deps "$package" 2> /dev/null
}

pnix_search_deps_cached() {
  local package="${1:-}" cache="${PNIX_SEARCH_DEPS_CACHE:-}" line count list deps
  [ -n "$package" ] || return 1
  if [ -n "$cache" ] && [ -f "$cache" ]; then
    while IFS=$'\t' read -r line count list; do
      [ "$line" = "$package" ] || continue
      printf '%s\t%s\n' "$count" "$list"
      return 0
    done < "$cache"
  fi
  if ! deps="$(pnix_search_package_deps "$package")"; then
    [ -n "$cache" ] && printf '%s\t%s\t\n' "$package" "?" >> "$cache"
    return 1
  fi
  deps="$(printf '%s\n' "$deps" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' -e '/^$/d')"
  if [ -n "$deps" ]; then
    count="$(printf '%s\n' "$deps" | wc -l | tr -d ' ')"
    list="$(printf '%s\n' "$deps" | paste -sd, - | sed 's/,/, /g')"
  else
    count=0
    list="-"
  fi
  [ -n "$cache" ] && printf '%s\t%s\t%s\n' "$package" "$count" "$list" >> "$cache"
  printf '%s\t%s\n' "$count" "$list"
}

_pnix_search_matches_words() {
  local haystack="${1:-}" word
  shift || true
  for word in "$@"; do
    case "$haystack" in
      *"$word"*) ;;
      *) return 1 ;;
    esac
  done
  return 0
}

_pnix_search_index_load() {
  [ "${PNIX_INDEX_CACHE:-1}" != "0" ] || return 1
  if [ -n "${PNIX_SEARCH_INDEX_FILE:-}" ]; then
    if [ ! -s "$PNIX_SEARCH_INDEX_FILE" ]; then
      pnix_index_load > "$PNIX_SEARCH_INDEX_FILE" 2> /dev/null || {
        : > "$PNIX_SEARCH_INDEX_FILE"
        return 1
      }
    fi
    cat "$PNIX_SEARCH_INDEX_FILE"
    return 0
  fi
  pnix_index_load 2> /dev/null
}

_pnix_search_index_rows() {
  local target_kind="$1" index
  local kind iname idesc itags isource iconf iextra ihaystack
  shift || true
  index="$(_pnix_search_index_load)" || return 1
  while IFS=$'\t' read -r kind iname idesc itags isource iconf iextra ihaystack; do
    [ "$kind" = "$target_kind" ] || continue
    _pnix_search_matches_words "$ihaystack" "$@" || continue
    if [ "$target_kind" = "profile" ]; then
      printf 'profile\t%s\t%s\t%s\t%s\t%s\n' "$iname" "$idesc" "$itags" "$isource" "$iconf"
    else
      printf 'catalog\t%s\t%s\t%s\t-\t%s\n' "$iname" "$idesc" "$itags" "$iextra"
    fi
  done <<< "$index"
}

pnix_search_profile_rows() {
  local query="${1:-}" include_all="${2:-0}" norm_query source name path conf
  local desc tags deps haystack
  local -a query_words=()
  norm_query="$(pnix_keyword_normalize "$query")"
  [ -n "$norm_query" ] && read -r -a query_words <<< "$norm_query"
  if [ "$include_all" -eq 0 ] && _pnix_search_index_rows profile "${query_words[@]}"; then
    return 0
  fi
  while IFS=$'\t' read -r source name path conf; do
    [ -n "$name" ] || continue
    desc="$(pnix_list_field "$conf" DESC || true)"
    tags="$(pnix_list_field "$conf" TAGS || true)"
    deps="$(pnix_list_block "$conf" DEPS || true)"
    haystack="$(pnix_keyword_normalize "$name $desc $tags $deps $path")"
    _pnix_search_matches_words "$haystack" "${query_words[@]}" || continue
    printf 'profile\t%s\t%s\t%s\t%s\t%s\n' "$name" "$desc" "$tags" "$source" "$conf"
  done < <(pnix_list_entries "$PNIX_DISTRO" available "$include_all" "")
}

pnix_search_catalog_rows() {
  local query="${1:-}" file row keywords package desc tags profiles note extra norm_query
  local -a query_words=()
  norm_query="$(pnix_keyword_normalize "$query")"
  [ -n "$norm_query" ] && read -r -a query_words <<< "$norm_query"
  if _pnix_search_index_rows catalog "${query_words[@]}"; then
    return 0
  fi
  file="$(pnix_catalog_file)" || return 0
  # shellcheck disable=SC2034
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    IFS=$'\t' read -r keywords package desc tags profiles note <<< "$row"
    extra="$note"
    if [ "$profiles" != "-" ]; then
      extra="${extra} profiles:${profiles}"
    fi
    printf 'catalog\t%s\t%s\t%s\t%s\t%s\n' "$package" "$desc" "$tags" "-" "$extra"
  done < <(pnix_catalog_match "$file" "$query")
}

pnix_search_repo_rows() {
  local driver terms=() term row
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
  local row source name desc tags installed extra key existing rank
  local -A idx=()
  local -a rows_out=() ranks=()
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    IFS=$'\t' read -r source name desc tags installed extra <<< "$row"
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
  local i
  for i in "${!rows_out[@]}"; do
    printf '%s\t%s\n' "${ranks[i]}" "${rows_out[i]}"
  done | sort -t $'\t' -k1,1n -k3,3 | cut -f2-
}

pnix_search_display_plain() {
  local row source name desc tags installed extra group=""
  printf '%-10s %-24s %-40s %-20s %s\n' \
    "$(pnix_msg msg.search_col_source)" \
    "$(pnix_msg msg.search_col_name)" \
    "$(pnix_msg msg.search_col_desc)" \
    "$(pnix_msg msg.search_col_tags)" \
    "$(pnix_msg msg.search_col_status)"
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    IFS=$'\t' read -r source name desc tags installed extra <<< "$row"
    case "$source" in
      profile) [ "$group" = "profile" ] || printf '\n== %s ==\n' "$(pnix_msg msg.search_group_profiles)" ;;
      catalog | catalog+repo) [ "$group" = "catalog" ] || printf '\n== %s ==\n' "$(pnix_msg msg.search_group_catalog)" ;;
      repo) [ "$group" = "repo" ] || printf '\n== %s ==\n' "$(pnix_msg msg.search_group_repo)" ;;
    esac
    group="${source%%+*}"
    printf '%-10s %-24s %-40s %-20s %s\n' "$source" "$name" "$desc" "$tags" "$installed"
  done
}

pnix_search_preview() {
  local row="${1:-}" source
  [ -n "$row" ] || return 1
  source="${row%%$'\t'*}"
  source="${source#[}"
  source="${source%]}"
  case "$source" in
    profile) pnix_preview_render profile "$row" ;;
    *) pnix_preview_render package "$row" ;;
  esac
}

pnix_search_install_profiles() {
  local assume_yes="${1:-0}"
  shift || true
  local name conf warning ok=0 fail=0
  local -a failed=()
  PNIX_SEARCH_INSTALLED=()
  [ "$#" -gt 0 ] || return 0
  for name in "$@"; do
    conf="$(pnix_resolve_conf "$name" 2> /dev/null || true)"
    [ -n "$conf" ] || continue
    warning="$(pnix_list_field "$conf" WARNING || true)"
    [ -n "$warning" ] && pnix_print_warning "$warning"
  done
  if [ "$assume_yes" -ne 1 ]; then
    pnix_ui_confirm --default no --prompt "$(pnix_msg msg.search_install_profiles "$#")" || return 1
  fi
  for name in "$@"; do
    if "${PNIX_INSTALL_BIN:-${PNIX_ROOT}/bin/pnix-install.sh}" -y "$name"; then
      PNIX_SEARCH_INSTALLED+=("$name")
      ok=$((ok + 1))
    else
      fail=$((fail + 1))
      failed+=("$name")
    fi
  done
  if [ "$fail" -eq 0 ]; then
    pnix_ui_ok "$(pnix_msg msg.search_install_summary "$ok" "$fail")"
  else
    pnix_ui_err "$(pnix_msg msg.search_install_summary "$ok" "$fail")"
  fi
  for name in "${failed[@]}"; do
    log_err_t msg.search_install_failed "$name"
  done
  [ "$fail" -eq 0 ]
}

pnix_search_pick_rows() {
  local rows
  rows="$(awk 'NF { print ++i "\t" $0 }')"
  [ -n "$rows" ] || return 0
  if command -v column > /dev/null 2>&1; then
    printf '%s\n' "$rows" | column -t -s $'\t'
  else
    printf '%s\n' "$rows"
  fi
}

pnix_search_map_selected() {
  local file="${1:-}" line idx row
  [ -f "$file" ] || return 1
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    read -r idx _ <<< "$line"
    case "$idx" in
      '' | *[!0-9]*) continue ;;
    esac
    row="$(sed -n "${idx}p" "$file")"
    [ -n "$row" ] && printf '%s\n' "$row"
  done
}

pnix_search_choose_picker() {
  if [ "$(pnix_ui_mode)" = "plain" ]; then
    printf 'plain\n'
  else
    printf 'fzf\n'
  fi
}

# Initialize temporary cache files and installed-package cache for a search or
# select session. Call pnix_search_session_cleanup in an EXIT trap.
# Usage: pnix_search_session_init [prefix]
pnix_search_session_init() {
  local prefix="${1:-search}"
  PNIX_SEARCH_CACHE="$(mktemp "${TMPDIR:-/tmp}/pnix-${prefix}-installed.XXXXXX")"
  PNIX_SEARCH_ROWS_FILE="$(mktemp "${TMPDIR:-/tmp}/pnix-${prefix}-rows.XXXXXX")"
  PNIX_SEARCH_INDEX_FILE="$(mktemp "${TMPDIR:-/tmp}/pnix-${prefix}-index.XXXXXX")"
  if [ -z "${PNIX_SEARCH_DEPS_CACHE:-}" ]; then
    PNIX_SEARCH_DEPS_CACHE="$(mktemp "${TMPDIR:-/tmp}/pnix-${prefix}-deps.XXXXXX")"
  fi
  export PNIX_SEARCH_CACHE PNIX_SEARCH_ROWS_FILE PNIX_SEARCH_INDEX_FILE PNIX_SEARCH_DEPS_CACHE
  if pnix_search_installed_cache "$PNIX_SEARCH_CACHE"; then
    export PNIX_SEARCH_INSTALLED_KNOWN=1
  else
    export PNIX_SEARCH_INSTALLED_KNOWN=0
  fi
}

# Remove temporary files created by pnix_search_session_init.
pnix_search_session_cleanup() {
  rm -f "${PNIX_SEARCH_CACHE:-}" "${PNIX_SEARCH_ROWS_FILE:-}" "${PNIX_SEARCH_INDEX_FILE:-}" "${PNIX_SEARCH_DEPS_CACHE:-}"
}

# Launch the interactive search/select picker over merged TSV rows and store
# the selected raw TSV rows in the named output variable (so the banner prints
# directly to stdout without subshell capture).
# Usage: pnix_search_pick_interactive <out_var> <title> <query> <merged_tsv> [show_banner=1]
# Returns 0 on selection, 2 on cancel/empty selection.
pnix_search_pick_interactive() {
  local out_var="${1:-}" title="${2:-pnix-search}" query="${3:-*}" merged="${4:-}" show_banner="${5:-1}"
  local count sources picker display selected selected_tsv
  [ -n "$out_var" ] && [ -n "$merged" ] || return 2
  printf -v "$out_var" '%s' ""
  printf '%s\n' "$merged" > "$PNIX_SEARCH_ROWS_FILE"
  if [ "$show_banner" -eq 1 ]; then
    count="$(printf '%s\n' "$merged" | wc -l | tr -d ' ')"
    sources="$(printf '%s\n' "$merged" | cut -f1 | sed 's/+.*//' | sort -u | paste -sd, -)"
    pnix_ui_banner "$title" \
      "$(pnix_msg msg.ui_banner_subtitle "$query" "$count" "$sources")"
  fi
  local -a pick_args=(
    --multi
    --instruction "$(pnix_msg msg.ui_pick_multi_title)"
    --header "$(pnix_msg msg.search_header)"
    --preview "\"${PNIX_ROOT}/bin/pnix-search.sh\" --preview-pick {}"
  )
  picker="$(pnix_search_choose_picker)" || return 2
  if [ "$picker" = "plain" ]; then
    pick_args+=(--plain)
  else
    pick_args+=(--tool "$picker")
  fi
  display="$(pnix_search_pick_rows < "$PNIX_SEARCH_ROWS_FILE")"
  selected="$(printf '%s\n' "$display" | pnix_ui_pick "${pick_args[@]}")" || return 2
  selected_tsv="$(printf '%s\n' "$selected" | pnix_search_map_selected "$PNIX_SEARCH_ROWS_FILE")"
  [ -n "$selected_tsv" ] || return 2
  printf -v "$out_var" '%s' "$selected_tsv"
}
