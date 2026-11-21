#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/keyword.sh - Multilingual keyword map and expansion.

if ! declare -F pnix_keyword_normalize > /dev/null 2>&1; then
  # shellcheck source=./catalog.sh
  . "$(dirname "${BASH_SOURCE[0]}")/catalog.sh"
fi

_pnix_keyword_err() {
  if declare -F log_err_t > /dev/null 2>&1; then
    log_err_t "$@"
  else
    shift
    printf '[ERROR] %s\n' "$*" >&2
  fi
}

pnix_keyword_map_file() {
  local file
  if [ -n "${PNIX_KEYWORD_MAP_FILE:-}" ]; then
    file="$PNIX_KEYWORD_MAP_FILE"
  else
    file="${PNIX_PROFILES_ROOT:-${PNIX_ROOT:-}}/catalog/keyword-map.tsv"
  fi
  [ -f "$file" ] || return 1
  printf '%s\n' "$file"
}

pnix_keyword_map_rows() {
  local file="${1:-}" line lineno=0 nfields lang term en note norm part clean_en
  local -A seen=()
  local -a parts=()
  [ -f "$file" ] || {
    _pnix_keyword_err msg.keyword_missing_file "$file"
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
    if [ "$nfields" -ne 4 ]; then
      _pnix_keyword_err msg.keyword_bad_columns "$file" "$lineno" "$nfields"
      return 1
    fi
    IFS=$'\t' read -r lang term en note <<< "$line"
    if [[ ! "$lang" =~ ^[a-z]{2,3}(-[A-Za-z0-9]+)?$ ]]; then
      _pnix_keyword_err msg.keyword_bad_lang "$file" "$lineno" "$lang"
      return 1
    fi
    norm="$(pnix_keyword_normalize "$term")"
    if [ -z "$term" ] || [ "$term" != "$norm" ]; then
      _pnix_keyword_err msg.keyword_bad_term "$file" "$lineno" "$term"
      return 1
    fi
    IFS=',' read -r -a parts <<< "$en"
    if [ ${#parts[@]} -lt 1 ] || [ ${#parts[@]} -gt 2 ]; then
      _pnix_keyword_err msg.keyword_bad_en "$file" "$lineno" "$en"
      return 1
    fi
    clean_en=""
    for part in "${parts[@]}"; do
      part="${part#"${part%%[![:space:]]*}"}"
      part="${part%"${part##*[![:space:]]}"}"
      if [[ ! "$part" =~ ^[a-z0-9][a-z0-9+._\ -]*$ ]]; then
        _pnix_keyword_err msg.keyword_bad_en "$file" "$lineno" "$en"
        return 1
      fi
      clean_en="${clean_en:+$clean_en,}$part"
    done
    if [ -n "${seen["$lang|$term"]:-}" ]; then
      _pnix_keyword_err msg.keyword_duplicate "$file" "$lineno" "$term" "$lang"
      return 1
    fi
    seen["$lang|$term"]=1
    [ -n "$note" ] || note="-"
    printf '%s\t%s\t%s\t%s\n' "$lang" "$term" "$clean_en" "$note"
  done < "$file"
}

pnix_keyword_expand() {
  local query="${1:-}" map rows row lang term en note norm order=0
  local i j shared score denom lang_pref max_score=0 threshold=0
  local -a q=() t=() scored=()
  norm="$(pnix_keyword_normalize "$query")"
  [ -n "$norm" ] || return 1
  map="$(pnix_keyword_map_file)" || return 1
  rows="$(pnix_keyword_map_rows "$map")" || return 1
  read -r -a q <<< "$norm"
  lang_pref="${PNIX_LANG:-}"
  # shellcheck disable=SC2034
  while IFS=$'\t' read -r lang term en note; do
    [ -n "$term" ] || continue
    order=$((order + 1))
    read -r -a t <<< "$term"
    score=0
    if [ "$term" = "$norm" ]; then
      score=1000
    else
      shared=0
      for i in "${q[@]}"; do
        for j in "${t[@]}"; do
          if [ "$i" = "$j" ]; then
            shared=$((shared + 1))
            break
          fi
        done
      done
      if [ "$shared" -gt 0 ]; then
        denom=$((${#q[@]} + ${#t[@]} - shared))
        [ "$denom" -gt 0 ] || denom=1
        score=$((shared * 100 / denom))
        [ "$score" -ge 50 ] || score=0
      fi
      if [ "$score" -eq 0 ]; then
        for i in "${q[@]}"; do
          [ "${#i}" -ge 3 ] || continue
          for j in "${t[@]}"; do
            case "$j" in
              "$i"*)
                score=30
                break 2
                ;;
            esac
          done
        done
      fi
    fi
    [ "$score" -gt 0 ] || continue
    if [ -n "$lang_pref" ] && [ "$lang" = "$lang_pref" ]; then
      score=$((score + 5))
    fi
    scored+=("$score"$'\t'"$order"$'\t'"$en")
  done <<< "$rows"
  [ ${#scored[@]} -gt 0 ] || return 1
  for row in "${scored[@]}"; do
    score="${row%%$'\t'*}"
    [ "$score" -gt "$max_score" ] && max_score="$score"
  done
  [ "$max_score" -ge 50 ] && threshold=50
  printf '%s\n' "${scored[@]}" \
    | awk -F'\t' -v t="$threshold" '$1 >= t' \
    | sort -t $'\t' -k1,1nr -k2,2n \
    | cut -f3 \
    | tr ',' '\n' \
    | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' \
    | awk 'NF && !seen[$0]++' \
    | head -n 2
}

pnix_keyword_explain() {
  local query="${1:-}" terms normalized
  normalized="$(pnix_keyword_normalize "$query")"
  terms="$(pnix_keyword_expand "$query" 2> /dev/null || true)"
  printf '%s\n' "$(pnix_msg msg.keyword_explain_query "$query")"
  printf '%s\n' "$(pnix_msg msg.keyword_explain_normalized "$normalized")"
  if [ -n "$terms" ]; then
    printf '%s\n' "$(pnix_msg msg.keyword_explain_english "$(printf '%s' "$terms" | paste -sd, -)")"
  else
    printf '%s\n' "$(pnix_msg msg.keyword_explain_english "-")"
  fi
}
