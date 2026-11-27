#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/catalog.sh - Catalog parsing, validation and keyword normalization.

_PNIX_KEYWORD_PAIRS=(
  'à|a' 'á|a' 'ả|a' 'ã|a' 'ạ|a' 'ă|a' 'ằ|a' 'ắ|a' 'ẳ|a' 'ẵ|a' 'ặ|a'
  'â|a' 'ầ|a' 'ấ|a' 'ẩ|a' 'ẫ|a' 'ậ|a'
  'è|e' 'é|e' 'ẻ|e' 'ẽ|e' 'ẹ|e' 'ê|e' 'ề|e' 'ế|e' 'ể|e' 'ễ|e' 'ệ|e'
  'ì|i' 'í|i' 'ỉ|i' 'ĩ|i' 'ị|i'
  'ò|o' 'ó|o' 'ỏ|o' 'õ|o' 'ọ|o' 'ô|o' 'ồ|o' 'ố|o' 'ổ|o' 'ỗ|o' 'ộ|o'
  'ơ|o' 'ờ|o' 'ớ|o' 'ở|o' 'ỡ|o' 'ợ|o'
  'ù|u' 'ú|u' 'ủ|u' 'ũ|u' 'ụ|u' 'ư|u' 'ừ|u' 'ứ|u' 'ử|u' 'ữ|u' 'ự|u'
  'ỳ|y' 'ý|y' 'ỷ|y' 'ỹ|y' 'ỵ|y'
  'đ|d'
  'À|a' 'Á|a' 'Ả|a' 'Ã|a' 'Ạ|a' 'Ă|a' 'Ằ|a' 'Ắ|a' 'Ẳ|a' 'Ẵ|a' 'Ặ|a'
  'Â|a' 'Ầ|a' 'Ấ|a' 'Ẩ|a' 'Ẫ|a' 'Ậ|a'
  'È|e' 'É|e' 'Ẻ|e' 'Ẽ|e' 'Ẹ|e' 'Ê|e' 'Ề|e' 'Ế|e' 'Ể|e' 'Ễ|e' 'Ệ|e'
  'Ì|i' 'Í|i' 'Ỉ|i' 'Ĩ|i' 'Ị|i'
  'Ò|o' 'Ó|o' 'Ỏ|o' 'Õ|o' 'Ọ|o' 'Ô|o' 'Ồ|o' 'Ố|o' 'Ổ|o' 'Ỗ|o' 'Ộ|o'
  'Ơ|o' 'Ờ|o' 'Ớ|o' 'Ở|o' 'Ỡ|o' 'Ợ|o'
  'Ù|u' 'Ú|u' 'Ủ|u' 'Ũ|u' 'Ụ|u' 'Ư|u' 'Ừ|u' 'Ứ|u' 'Ử|u' 'Ữ|u' 'Ự|u'
  'Ỳ|y' 'Ý|y' 'Ỷ|y' 'Ỹ|y' 'Ỵ|y'
  'Đ|d'
  'ç|c' 'Ç|c' 'ñ|n' 'Ñ|n' 'ü|u' 'Ü|u' 'ö|o' 'Ö|o' 'ä|a' 'Ä|a'
  'å|a' 'Å|a' 'ø|o' 'Ø|o' 'æ|ae' 'Æ|ae' 'œ|oe' 'Œ|oe' 'ß|ss'
)

_pnix_catalog_err() {
  if declare -F log_err_t > /dev/null 2>&1; then
    log_err_t "$@"
  else
    shift
    printf '[ERROR] %s\n' "$*" >&2
  fi
}

pnix_keyword_normalize() {
  local text="${1:-}" pair from to folded
  for pair in "${_PNIX_KEYWORD_PAIRS[@]}"; do
    from="${pair%%|*}"
    to="${pair##*|}"
    text="${text//"$from"/"$to"}"
  done
  text="${text,,}"
  text="$(printf '%s' "$text" | tr '\t\n\r' '   ')"
  if printf '%s' "$text" | LC_ALL=C grep -q '[^ -~]'; then
    folded="$(printf '%s' "$text" | iconv -f UTF-8 -t ASCII//TRANSLIT 2> /dev/null || true)"
    case "$folded" in
      '' | *\?*) ;;
      *) text="$folded" ;;
    esac
  fi
  text="$(printf '%s' "$text" | LC_ALL=C tr '[:punct:]' ' ')"
  text="$(printf '%s' "$text" | tr -s ' ')"
  text="${text# }"
  text="${text% }"
  printf '%s\n' "$text"
}

pnix_catalog_file() {
  local distro="${1:-${PNIX_DISTRO:-void}}" file
  if [ -n "${PNIX_CATALOG_FILE:-}" ]; then
    file="$PNIX_CATALOG_FILE"
  else
    file="${PNIX_PROFILES_ROOT:-${PNIX_ROOT:-}}/catalog/${distro}-catalog.tsv"
  fi
  [ -f "$file" ] || return 1
  printf '%s\n' "$file"
}

pnix_catalog_validate_row() {
  local keywords="$1" package="$2" desc="$3" file="$4" lineno="$5" desc_len
  [ -n "$keywords" ] || {
    _pnix_catalog_err msg.catalog_empty_keywords "$file" "$lineno"
    return 1
  }
  [[ "$package" =~ ^[a-z0-9][a-z0-9+._-]*$ ]] || {
    _pnix_catalog_err msg.catalog_bad_package "$file" "$lineno" "$package"
    return 1
  }
  desc_len="$(printf '%s' "$desc" | wc -m)"
  [ "$desc_len" -le 80 ] || {
    _pnix_catalog_err msg.catalog_desc_too_long "$file" "$lineno"
    return 1
  }
}

pnix_catalog_rows() {
  local file="${1:-}" line lineno=0 keywords package desc tags profiles note bad
  [ -f "$file" ] || {
    _pnix_catalog_err msg.catalog_missing_file "$file"
    return 1
  }
  bad="$(awk -F'\t' '
    {
      sub(/\r$/, "", $0)
      if ($0 == "" || $0 ~ /^[[:space:]]*#/) next
      if (NF != 6) {
        print NR ":" NF
        exit
      }
    }
  ' "$file")"
  if [ -n "$bad" ]; then
    _pnix_catalog_err msg.catalog_bad_columns "$file" "${bad%%:*}" "${bad#*:}"
    return 1
  fi
  # shellcheck disable=SC2094
  while IFS= read -r line || [ -n "$line" ]; do
    lineno=$((lineno + 1))
    line="${line%$'\r'}"
    case "$line" in
      '' | '#'*) continue ;;
    esac
    IFS=$'\t' read -r keywords package desc tags profiles note <<< "$line"
    pnix_catalog_validate_row "$keywords" "$package" "$desc" "$file" "$lineno" || return 1
    [ -n "$tags" ] || tags="-"
    [ -n "$profiles" ] || profiles="-"
    [ -n "$note" ] || note="-"
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
      "$keywords" "$package" "$desc" "$tags" "$profiles" "$note"
  done < "$file"
}

pnix_catalog_match() {
  local file="${1:-}" query="${2:-}" row keywords package desc tags profiles note
  local norm_query haystack word matched=0
  local -a query_words=()
  [ -f "$file" ] || return 1
  norm_query="$(pnix_keyword_normalize "$query")"
  if [ -n "$norm_query" ]; then
    read -r -a query_words <<< "$norm_query"
  fi
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    if [ ${#query_words[@]} -eq 0 ]; then
      printf '%s\n' "$row"
      matched=1
      continue
    fi
    IFS=$'\t' read -r keywords package desc tags profiles note <<< "$row"
    haystack="$(pnix_keyword_normalize "$keywords $package $desc $tags $profiles $note")"
    for word in "${query_words[@]}"; do
      case "$haystack" in
        *"$word"*) ;;
        *) continue 2 ;;
      esac
    done
    printf '%s\n' "$row"
    matched=1
  done < <(pnix_catalog_rows "$file")
  [ "$matched" -eq 1 ]
}

pnix_catalog_dedupe() {
  local row package
  local -A seen=()
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    package="$(printf '%s' "$row" | cut -f2)"
    [ -n "${seen[$package]:-}" ] && continue
    seen["$package"]=1
    printf '%s\n' "$row"
  done
}
