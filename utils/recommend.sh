#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/recommend.sh - Directed recommendations for profiles and packages.

if ! declare -F pnix_keyword_normalize > /dev/null 2>&1; then
  # shellcheck source=./catalog.sh
  . "${BASH_SOURCE[0]%/*}/catalog.sh"
fi
if ! declare -F pnix_list_entries > /dev/null 2>&1; then
  # shellcheck source=./list.sh
  . "${BASH_SOURCE[0]%/*}/list.sh"
fi
if ! declare -F pnix_resolve_conf > /dev/null 2>&1; then
  # shellcheck source=./common.sh
  . "${BASH_SOURCE[0]%/*}/common.sh"
fi

_pnix_recommend_err() {
  if declare -F log_err_t > /dev/null 2>&1; then
    log_err_t "$@"
  else
    shift
    printf '[ERROR] %s\n' "$*" >&2
  fi
}

pnix_recommend_file() {
  local file
  if [ -n "${PNIX_RECOMMEND_FILE:-}" ]; then
    file="$PNIX_RECOMMEND_FILE"
  else
    file="${PNIX_PROFILES_ROOT:-${PNIX_ROOT:-}}/catalog/recommend.tsv"
  fi
  [ -f "$file" ] || return 1
  printf '%s\n' "$file"
}

pnix_recommend_validate_row() {
  local source_kind="$1" source="$2" target_kind="$3" target="$4"
  local weight="$5" reason_key="$6" file="$7" lineno="$8"
  case "$source_kind" in
    profile | tag) ;;
    *)
      _pnix_recommend_err msg.recommend_bad_source_kind "$file" "$lineno" "$source_kind"
      return 1
      ;;
  esac
  [[ "$source" =~ ^[a-z0-9][a-z0-9+._-]*$ ]] || {
    _pnix_recommend_err msg.recommend_bad_source "$file" "$lineno" "$source"
    return 1
  }
  case "$target_kind" in
    profile | package) ;;
    *)
      _pnix_recommend_err msg.recommend_bad_target_kind "$file" "$lineno" "$target_kind"
      return 1
      ;;
  esac
  [[ "$target" =~ ^[a-z0-9][a-z0-9+._-]*$ ]] || {
    _pnix_recommend_err msg.recommend_bad_target "$file" "$lineno" "$target"
    return 1
  }
  case "$weight" in
    '' | *[!0-9]*)
      _pnix_recommend_err msg.recommend_bad_weight "$file" "$lineno" "$weight"
      return 1
      ;;
  esac
  [ "$weight" -ge 1 ] && [ "$weight" -le 100 ] || {
    _pnix_recommend_err msg.recommend_bad_weight "$file" "$lineno" "$weight"
    return 1
  }
  [[ "$reason_key" =~ ^[a-z0-9_]+$ ]] || {
    _pnix_recommend_err msg.recommend_bad_reason "$file" "$lineno" "$reason_key"
    return 1
  }
}

pnix_recommend_rows() {
  local file="${1:-}" line lineno=0 nfields
  local source_kind source target_kind target weight reason_key
  local -A seen=()
  [ -f "$file" ] || {
    _pnix_recommend_err msg.recommend_missing_file "$file"
    return 1
  }
  # shellcheck disable=SC2094
  while IFS= read -r line || [ -n "$line" ]; do
    lineno=$((lineno + 1))
    line="${line%$'\r'}"
    case "$line" in
      '' | '#'*) continue ;;
    esac
    nfields="$(awk -F'\t' '{print NF}' <<< "$line")"
    if [ "$nfields" -ne 6 ]; then
      _pnix_recommend_err msg.recommend_bad_columns "$file" "$lineno" "$nfields"
      return 1
    fi
    IFS=$'\t' read -r source_kind source target_kind target weight reason_key <<< "$line"
    pnix_recommend_validate_row \
      "$source_kind" "$source" "$target_kind" "$target" \
      "$weight" "$reason_key" "$file" "$lineno" || return 1
    if [ -n "${seen["$source_kind|$source|$target_kind|$target"]:-}" ]; then
      _pnix_recommend_err msg.recommend_duplicate "$file" "$lineno" "$source" "$target"
      return 1
    fi
    seen["$source_kind|$source|$target_kind|$target"]=1
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
      "$source_kind" "$source" "$target_kind" "$target" "$weight" "$reason_key"
  done < "$file"
}

pnix_recommend_target_desc() {
  local target_kind="${1:-}" target="${2:-}" conf file row
  local keywords package desc tags
  case "$target_kind" in
    profile)
      conf="$(pnix_resolve_conf "$target" 2> /dev/null || true)"
      [ -n "$conf" ] || return 1
      pnix_list_field "$conf" DESC || true
      ;;
    package)
      file="$(pnix_catalog_file 2> /dev/null || true)"
      [ -n "$file" ] || return 1
      while IFS= read -r row; do
        IFS=$'\t' read -r keywords package desc tags _ _ <<< "$row"
        if [ "$package" = "$target" ]; then
          printf '%s\n' "$desc"
          return 0
        fi
      done < <(pnix_catalog_rows "$file" 2> /dev/null || true)
      return 1
      ;;
    *)
      return 1
      ;;
  esac
}

pnix_recommend_installed_cache() {
  local cache="${PNIX_RECOMMEND_INSTALLED_CACHE:-}" driver
  [ -n "$cache" ] || return 1
  [ -f "$cache" ] && return 0
  driver="${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-query.sh"
  [ -x "$driver" ] || return 1
  "$driver" --manual > "$cache" 2> /dev/null || return 1
}

pnix_recommend_is_installed() {
  local target_kind="${1:-}" target="${2:-}" cache="${PNIX_RECOMMEND_INSTALLED_CACHE:-}" pkg
  [ "${PNIX_RECOMMEND_INSTALLED_KNOWN:-1}" = "0" ] && return 1
  [ -n "$cache" ] && [ -f "$cache" ] || return 1
  case "$target_kind" in
    profile)
      pkg="$(pnix_pkg_name "$target" 2> /dev/null || true)"
      [ -n "$pkg" ] || return 1
      ;;
    package)
      pkg="$target"
      ;;
    *)
      return 1
      ;;
  esac
  grep -Fxq -- "$pkg" "$cache"
}

_pnix_recommend_stopword() {
  case "${1:-}" in
    pnix | metapackage | profile | package | cai | goi | dung | cho)
      return 0
      ;;
  esac
  return 1
}

_pnix_recommend_score() {
  local source_tags="$1" source_words="$2" cand_tags="$3" cand_words="$4" cand_kind="$5"
  local score=0 tag word item weight
  local -a st=() sw=() ct=() cw=()
  read -r -a st <<< "$source_tags"
  read -r -a sw <<< "$source_words"
  read -r -a ct <<< "$cand_tags"
  read -r -a cw <<< "$cand_words"
  for tag in "${st[@]}"; do
    _pnix_recommend_stopword "$tag" && continue
    for item in "${ct[@]}"; do
      if [ "$tag" = "$item" ]; then
        score=$((score + 3))
        break
      fi
    done
  done
  weight=1
  [ "$cand_kind" = "package" ] && weight=2
  for word in "${sw[@]}"; do
    _pnix_recommend_stopword "$word" && continue
    for item in "${cw[@]}"; do
      if [ "$word" = "$item" ]; then
        score=$((score + weight))
        break
      fi
    done
  done
  printf '%s\n' "$score"
}

pnix_recommend_for() {
  local profile="${1:-}" limit="${2:-5}" kind_filter="${3:-all}"
  local include_installed="${4:-0}" no_fallback="${5:-0}"
  local conf name desc tags tags_norm source_words file rows
  local source_kind source target_kind target weight reason_key desc_target
  local key cname conf ctags cdesc cand_words cand_tags score package
  local -A seen=()
  local -a explicit=() fallback=()

  [ -n "$profile" ] || return 1
  conf="$(pnix_resolve_conf "$profile" 2> /dev/null || true)"
  [ -n "$conf" ] || {
    _pnix_recommend_err msg.recommend_profile_not_found "$profile"
    return 1
  }
  name="$(pnix_list_field "$conf" NAME || true)"
  [ -n "$name" ] || name="$(pnix_conf_stem "$conf")"
  desc="$(pnix_list_field "$conf" DESC || true)"
  tags="$(pnix_list_field "$conf" TAGS || true)"
  tags_norm="$(pnix_keyword_normalize "$tags")"
  source_words="$(pnix_keyword_normalize "$name $desc")"

  file="$(pnix_recommend_file 2> /dev/null || true)"
  if [ -n "$file" ]; then
    rows="$(pnix_recommend_rows "$file")" || return 1
    while IFS=$'\t' read -r source_kind source target_kind target weight reason_key; do
      [ -n "$target" ] || continue
      case "$source_kind" in
        profile)
          [ "$source" = "$name" ] || continue
          ;;
        tag)
          case " $tags_norm " in
            *" $source "*) ;;
            *) continue ;;
          esac
          ;;
      esac
      [ "$kind_filter" = "all" ] || [ "$kind_filter" = "$target_kind" ] || continue
      if [ "$target_kind" = "profile" ] && [ "$target" = "$name" ]; then
        continue
      fi
      if [ "$include_installed" -ne 1 ] && pnix_recommend_is_installed "$target_kind" "$target"; then
        continue
      fi
      key="$target_kind:$target"
      [ -n "${seen[$key]:-}" ] && continue
      seen["$key"]=1
      desc_target="$(pnix_recommend_target_desc "$target_kind" "$target" 2> /dev/null || true)"
      explicit+=("$target_kind"$'\t'"$target"$'\t'"$weight"$'\t'"$reason_key"$'\t'"explicit"$'\t'"$desc_target")
    done <<< "$rows"
  fi

  if [ ${#explicit[@]} -gt 0 ]; then
    printf '%s\n' "${explicit[@]}" \
      | sort -t $'\t' -k3,3nr -k1,1 -k2,2 \
      | head -n "$limit"
    return 0
  fi
  [ "$no_fallback" -eq 1 ] && return 0

  while IFS=$'\t' read -r _ cname _ conf; do
    [ -n "$cname" ] || continue
    [ "$cname" = "$name" ] && continue
    [ "$kind_filter" = "all" ] || [ "$kind_filter" = "profile" ] || continue
    if [ "$include_installed" -ne 1 ] && pnix_recommend_is_installed profile "$cname"; then
      continue
    fi
    key="profile:$cname"
    [ -n "${seen[$key]:-}" ] && continue
    ctags="$(pnix_list_field "$conf" TAGS || true)"
    cdesc="$(pnix_list_field "$conf" DESC || true)"
    cand_tags="$(pnix_keyword_normalize "$ctags")"
    cand_words="$(pnix_keyword_normalize "$cname $cdesc")"
    score="$(_pnix_recommend_score "$tags_norm" "$source_words" "$cand_tags" "$cand_words" profile)"
    [ "$score" -ge 3 ] || continue
    seen["$key"]=1
    fallback+=("profile"$'\t'"$cname"$'\t'"$score"$'\t'"generic"$'\t'"fallback"$'\t'"$cdesc")
  done < <(pnix_list_entries "$PNIX_DISTRO" available 0 "")

  if [ "$kind_filter" = "all" ] || [ "$kind_filter" = "package" ]; then
    file="$(pnix_catalog_file 2> /dev/null || true)"
    if [ -n "$file" ]; then
      while IFS=$'\t' read -r keywords package cdesc ctags _ _; do
        [ -n "$package" ] || continue
        target="$package"
        if [ "$include_installed" -ne 1 ] && pnix_recommend_is_installed package "$target"; then
          continue
        fi
        key="package:$target"
        [ -n "${seen[$key]:-}" ] && continue
        cand_tags="$(pnix_keyword_normalize "$ctags")"
        cand_words="$(pnix_keyword_normalize "$keywords $cdesc")"
        score="$(_pnix_recommend_score "$tags_norm" "$source_words" "$cand_tags" "$cand_words" package)"
        [ "$score" -ge 3 ] || continue
        seen["$key"]=1
        fallback+=("package"$'\t'"$target"$'\t'"$score"$'\t'"generic"$'\t'"fallback"$'\t'"$cdesc")
      done < <(pnix_catalog_rows "$file" 2> /dev/null || true)
    fi
  fi

  if [ ${#fallback[@]} -gt 0 ]; then
    printf '%s\n' "${fallback[@]}" \
      | sort -t $'\t' -k3,3nr -k1,1 -k2,2 \
      | head -n "$limit"
  fi
  return 0
}

pnix_recommend_chain() {
  local profile="${1:-}" depth="${2:-1}" limit="${3:-5}" kind_filter="${4:-all}"
  local include_installed="${5:-0}" no_fallback="${6:-0}"
  local level=0 per_limit=100 p rows row
  local target_kind target score reason_key origin desc
  local -a queue=() next=() out=()
  local -A seen=()
  [ -n "$profile" ] || return 1
  case "$depth" in
    '' | *[!0-9]*) depth=1 ;;
  esac
  [ "$depth" -ge 1 ] || depth=1
  [ "$depth" -le 2 ] || depth=2
  queue=("$profile")
  seen["profile:$profile"]=1
  while [ ${#queue[@]} -gt 0 ] && [ "$level" -lt "$depth" ]; do
    next=()
    for p in "${queue[@]}"; do
      rows="$(pnix_recommend_for "$p" "$per_limit" "$kind_filter" "$include_installed" "$no_fallback")" || return 1
      while IFS=$'\t' read -r target_kind target score reason_key origin desc; do
        [ -n "$target" ] || continue
        key="$target_kind:$target"
        [ -n "${seen[$key]:-}" ] && continue
        seen["$key"]=1
        out+=("$target_kind"$'\t'"$target"$'\t'"$score"$'\t'"$reason_key"$'\t'"$origin"$'\t'"$desc")
        if [ "$target_kind" = "profile" ] && [ $((level + 1)) -lt "$depth" ]; then
          next+=("$target")
        fi
      done <<< "$rows"
    done
    queue=("${next[@]}")
    level=$((level + 1))
  done
  if [ ${#out[@]} -gt 0 ]; then
    printf '%s\n' "${out[@]}" | head -n "$limit"
  fi
  return 0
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
