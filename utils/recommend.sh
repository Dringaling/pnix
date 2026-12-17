#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/recommend.sh - Directed recommendations for profiles and packages.

if ! declare -F pnix_list_field > /dev/null 2>&1; then
  # shellcheck source=./list.sh
  . "${BASH_SOURCE[0]%/*}/list.sh"
fi
if ! declare -F pnix_resolve_conf > /dev/null 2>&1; then
  # shellcheck source=./common.sh
  . "${BASH_SOURCE[0]%/*}/common.sh"
fi

pnix_recommend_validate_row() {
  local source_kind="$1" source="$2" target_kind="$3" target="$4"
  local weight="$5" reason_key="$6" file="$7" lineno="$8"
  case "$source_kind" in
    profile | tag) ;;
    *)
      log_err_t msg.recommend_bad_source_kind "$file" "$lineno" "$source_kind"
      return 1
      ;;
  esac
  [[ "$source" =~ ^[a-z0-9][a-z0-9+._-]*$ ]] || {
    log_err_t msg.recommend_bad_source "$file" "$lineno" "$source"
    return 1
  }
  case "$target_kind" in
    profile | package | tag) ;;
    *)
      log_err_t msg.recommend_bad_target_kind "$file" "$lineno" "$target_kind"
      return 1
      ;;
  esac
  [[ "$target" =~ ^[a-z0-9][a-z0-9+._-]*$ ]] || {
    log_err_t msg.recommend_bad_target "$file" "$lineno" "$target"
    return 1
  }
  case "$weight" in
    '' | *[!0-9]*)
      log_err_t msg.recommend_bad_weight "$file" "$lineno" "$weight"
      return 1
      ;;
  esac
  [ "$weight" -ge 1 ] && [ "$weight" -le 100 ] || {
    log_err_t msg.recommend_bad_weight "$file" "$lineno" "$weight"
    return 1
  }
  [[ "$reason_key" =~ ^[a-z0-9_]+$ ]] || {
    log_err_t msg.recommend_bad_reason "$file" "$lineno" "$reason_key"
    return 1
  }
}

pnix_recommend_rows() {
  local file="${1:-}" line lineno=0 stripped nfields
  local source_kind source target_kind target weight reason_key
  local -A seen=()
  [ -f "$file" ] || {
    log_err_t msg.recommend_missing_file "$file"
    return 1
  }
  # shellcheck disable=SC2094
  while IFS= read -r line || [ -n "$line" ]; do
    lineno=$((lineno + 1))
    line="${line%$'\r'}"
    if [ "$lineno" -eq 1 ]; then
      if [ "$line" != $'source_kind\tsource\ttarget_kind\ttarget\tweight\treason_key' ]; then
        log_err_t msg.recommend_bad_columns "$file" "$lineno" "header"
        return 1
      fi
      continue
    fi
    [ -n "$line" ] || continue
    stripped="${line//[^$'\t']/}"
    nfields=$((${#stripped} + 1))
    if [ "$nfields" -ne 6 ]; then
      log_err_t msg.recommend_bad_columns "$file" "$lineno" "$nfields"
      return 1
    fi
    IFS=$'\t' read -r source_kind source target_kind target weight reason_key <<< "$line"
    pnix_recommend_validate_row \
      "$source_kind" "$source" "$target_kind" "$target" \
      "$weight" "$reason_key" "$file" "$lineno" || return 1
    if [ -n "${seen["$source_kind|$source|$target_kind|$target"]:-}" ]; then
      log_err_t msg.recommend_duplicate "$file" "$lineno" "$source" "$target"
      return 1
    fi
    seen["$source_kind|$source|$target_kind|$target"]=1
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
      "$source_kind" "$source" "$target_kind" "$target" "$weight" "$reason_key"
  done < "$file"
}

pnix_recommend_installed_cache() {
  local cache="${PNIX_RECOMMEND_INSTALLED_CACHE:-}"
  [ -n "$cache" ] || return 1
  [ -f "$cache" ] && return 0
  pnix_query_installed_cache --manual "$cache"
}

pnix_recommend_chain() {
  local profile="${1:-}" depth="${2:-1}" limit="${3:-5}" kind_filter="${4:-all}"
  local include_installed="${5:-0}" no_fallback="${6:-0}"
  local core_bin tok=""
  local -a args=()
  [ -n "$profile" ] || return 1
  if ! declare -F pnix_core_bin > /dev/null 2>&1; then
    # shellcheck source=bootstrap.sh
    . "${BASH_SOURCE[0]%/*}/bootstrap.sh"
  fi
  core_bin="$(pnix_core_bin)" || return 1
  tok="$(pnix_token 2> /dev/null || true)"
  args=(recommend --target "$profile" --distro "${PNIX_DISTRO:-void}" --depth "$depth" --limit "$limit" --kind "$kind_filter" --format tsv)
  [ -n "$tok" ] && args+=(--token "$tok")
  [ "$include_installed" -eq 1 ] && args+=(--include-installed)
  [ "$no_fallback" -eq 1 ] && args+=(--no-fallback)
  if [ "${PNIX_RECOMMEND_INSTALLED_KNOWN:-1}" != "0" ] \
    && [ -n "${PNIX_RECOMMEND_INSTALLED_CACHE:-}" ] \
    && [ -f "$PNIX_RECOMMEND_INSTALLED_CACHE" ]; then
    args+=(--installed-file "$PNIX_RECOMMEND_INSTALLED_CACHE")
  fi
  "$core_bin" "${args[@]}"
}

pnix_recommend_reason() {
  local key="${1:-}" text
  if text="$(pnix_msg "msg.recommend_reason_$key" 2> /dev/null)"; then
    printf '%s\n' "$text"
    return 0
  fi
  pnix_msg msg.recommend_reason_generic
}

pnix_recommend_format_table() {
  local target_kind target score reason_key origin desc
  printf '%-8s %-24s %-6s %-20s %-8s %s\n' \
    "$(pnix_msg msg.recommend_col_kind)" \
    "$(pnix_msg msg.recommend_col_name)" \
    "$(pnix_msg msg.recommend_col_score)" \
    "$(pnix_msg msg.recommend_col_reason)" \
    "$(pnix_msg msg.recommend_col_origin)" \
    "$(pnix_msg msg.recommend_col_desc)"
  while IFS=$'\t' read -r target_kind target score reason_key origin desc; do
    [ -n "$target" ] || continue
    printf '%-8s %-24s %-6s %-20s %-8s %s\n' \
      "$target_kind" "$target" "$score" \
      "$(pnix_recommend_reason "$reason_key")" "$origin" "$desc"
  done
}
