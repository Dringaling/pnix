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
  local query="${1:-}" include_all="${2:-0}" core_bin
  local -a args=()
  if ! declare -F pnix_core_bin > /dev/null 2>&1; then
    # shellcheck source=bootstrap.sh
    . "${BASH_SOURCE[0]%/*}/bootstrap.sh"
  fi
  core_bin="$(pnix_core_bin)" || return 1
  args=(search --distro "${PNIX_DISTRO:-void}" --scope profiles --format tsv)
  [ "${include_all:-0}" -eq 1 ] && args+=(--all)
  [ -n "$query" ] && args+=(--query "$query")
  "$core_bin" "${args[@]}"
}

pnix_search_catalog_rows() {
  local query="${1:-}" core_bin
  local -a args=()
  if ! declare -F pnix_core_bin > /dev/null 2>&1; then
    # shellcheck source=bootstrap.sh
    . "${BASH_SOURCE[0]%/*}/bootstrap.sh"
  fi
  core_bin="$(pnix_core_bin)" || return 1
  args=(search --distro "${PNIX_DISTRO:-void}" --scope catalog --format tsv)
  [ -n "$query" ] && args+=(--query "$query")
  "$core_bin" "${args[@]}"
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
  local row source name desc tags installed key existing rank
  local -A idx=()
  local -a rows_out=() ranks=()
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    IFS=$'\t' read -r source name desc tags installed _ <<< "$row"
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
  local row source name desc tags installed group=""
  printf '%-10s %-24s %-40s %-20s %s\n' \
    "$(pnix_msg msg.search_col_source)" \
    "$(pnix_msg msg.search_col_name)" \
    "$(pnix_msg msg.search_col_desc)" \
    "$(pnix_msg msg.search_col_tags)" \
    "$(pnix_msg msg.search_col_status)"
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    IFS=$'\t' read -r source name desc tags installed _ <<< "$row"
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
  if "${PNIX_INSTALL_BIN:-${PNIX_ROOT}/bin/pnix-install.sh}" "${iargs[@]}" "$@"; then
    # shellcheck disable=SC2034
    PNIX_SEARCH_INSTALLED=("$@")
    pnix_ui_ok "$(pnix_msg msg.search_install_summary "$#" 0)"
    return 0
  fi
  pnix_ui_err "$(pnix_msg msg.search_install_summary 0 "$#")"
  return 1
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

# Map pnix-core query payload IDs (<scope>:<name>[:<repo_id>]) back to standard
# 6-column search TSV rows, falling back to synthesized rows for live-reload hits.
_pnix_search_map_payloads() {
  local file="${1:-}" line payload p_scope rest p_name p_repo row mapped_src
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    payload="${line%%$'\t'*}"
    [ -n "$payload" ] || continue
    p_scope="${payload%%:*}"
    rest="${payload#*:}"
    p_name="${rest%%:*}"
    p_repo=""
    if [ "$rest" != "$p_name" ]; then
      p_repo="${rest#*:}"
    fi
    [ -n "$p_name" ] || continue
    case "$p_scope" in
      profile) mapped_src="profile" ;;
      community) mapped_src="community" ;;
      *) mapped_src="catalog" ;;
    esac
    row=""
    if [ -n "$file" ] && [ -f "$file" ]; then
      row="$(awk -F'\t' -v s="$mapped_src" -v n="$p_name" '
        $2 == n && ($1 == s || (s == "catalog" && ($1 == "catalog" || $1 == "catalog+repo"))) { print; exit }
      ' "$file")"
    fi
    if [ -n "$row" ]; then
      printf '%s\n' "$row"
    else
      printf '%s\t%s\t-\t-\t-\t%s\n' "$mapped_src" "$p_name" "$p_repo"
    fi
  done
}

# Launch the interactive search/select picker over merged TSV rows and store
# the selected raw TSV rows in the named output variable (so the banner prints
# directly to stdout without subshell capture).
# Usage: pnix_search_pick_interactive <out_var> <title> <query> <merged_tsv> [show_banner=1] [scope=all] [want_repo=0]
# Returns 0 on selection, 2 on cancel/empty selection.
pnix_search_pick_interactive() {
  local out_var="${1:-}" title="${2:-pnix-search}" query="${3:-*}" merged="${4:-}" show_banner="${5:-1}"
  local scope_filter="${6:-all}" want_repo="${7:-0}"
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
  picker="$(pnix_search_choose_picker)" || return 2
  if [ "$picker" = "fzf" ] && [ "$want_repo" -eq 0 ]; then
    local core_bin width initial reload_cmd preview_cmd q_arg=""
    local -a core_args=() fzf_pick_args=()
    if ! declare -F pnix_core_bin > /dev/null 2>&1; then
      # shellcheck source=bootstrap.sh
      . "${BASH_SOURCE[0]%/*}/bootstrap.sh"
    fi
    core_bin="$(pnix_core_bin)" || return 2
    width="$(pnix_ui_fzf_list_width 1)"
    core_args=(
      query
      --distro "${PNIX_DISTRO:-void}"
      --scope "$scope_filter"
      --frontend "${title#pnix-}"
      --mode fzf_list
      --format fzf
      --width "$width"
    )
    [ -n "$query" ] && [ "$query" != "*" ] && q_arg="$query"
    initial="$("$core_bin" "${core_args[@]}" --query "$q_arg" 2> /dev/null || true)"
    printf -v reload_cmd '%q ' "$core_bin" "${core_args[@]}"
    reload_cmd="${reload_cmd}--query {q}"
    preview_cmd="\"${core_bin}\" preview --distro \"${PNIX_DISTRO:-void}\" --id {1}"
    fzf_pick_args=(
      --multi
      --tool fzf
      --delimiter $'\t'
      --with-nth '2..'
      --header-lines 1
      --instruction "$(pnix_msg msg.ui_pick_multi_title)"
      --reload-cmd "$reload_cmd"
      --preview "$preview_cmd"
    )
    [ -n "$q_arg" ] && fzf_pick_args+=(--query "$q_arg")
    selected="$(printf '%s\n' "$initial" | pnix_ui_pick "${fzf_pick_args[@]}")" || return 2
    selected_tsv="$(printf '%s\n' "$selected" | _pnix_search_map_payloads "$PNIX_SEARCH_ROWS_FILE")"
    [ -n "$selected_tsv" ] || return 2
    printf -v "$out_var" '%s' "$selected_tsv"
    return 0
  fi
  local -a pick_args=(
    --multi
    --instruction "$(pnix_msg msg.ui_pick_multi_title)"
    --header "$(pnix_msg msg.search_header)"
    --preview "\"${PNIX_ROOT}/bin/pnix-search.sh\" --preview-pick {}"
  )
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
