#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/cart.sh - Profile-only install cart plus a session package draft.

pnix_cart_file() {
  local file="${PNIX_FLOW_CART_FILE:-${PNIX_CART_FILE:-}}"
  [ -n "$file" ] || return 1
  [ "$file" = "none" ] && return 1
  printf '%s\n' "$file"
}

pnix_draft_file() {
  local file="${PNIX_FLOW_DRAFT_FILE:-}"
  [ -n "$file" ] || return 1
  printf '%s\n' "$file"
}

_pnix_cart_ensure_file() {
  local file="$1" dir
  [ -n "$file" ] || return 1
  dir="$(dirname "$file")"
  mkdir -p "$dir" || return 1
  if [ ! -f "$file" ]; then
    (umask 077 && : > "$file") || return 1
  fi
  chmod 600 "$file" 2> /dev/null || true
}

pnix_cart_init() {
  local file
  file="$(pnix_cart_file)" || return 1
  _pnix_cart_ensure_file "$file"
}

pnix_draft_init() {
  local file
  file="$(pnix_draft_file)" || return 1
  _pnix_cart_ensure_file "$file"
}

_pnix_cart_valid_name() {
  [[ "${1:-}" =~ ^[a-z0-9][a-z0-9+._-]*$ ]]
}

pnix_cart_has() {
  local name="${1:-}" file
  [ -n "$name" ] || return 1
  file="$(pnix_cart_file)" || return 1
  [ -f "$file" ] || return 1
  awk -F'\t' -v n="$name" '$1 == n { found = 1 } END { exit !found }' "$file"
}

pnix_cart_add() {
  local name="${1:-}" origin="${2:-manual}" note="${3:-}" file
  [ -n "$name" ] || return 1
  _pnix_cart_valid_name "$name" || {
    log_err_t msg.flow_bad_profile_name "$name"
    return 1
  }
  file="$(pnix_cart_file)" || return 1
  pnix_cart_init || return 1
  pnix_cart_has "$name" && return 0
  printf '%s\t%s\t%s\n' "$name" "$origin" "$note" >> "$file"
}

pnix_cart_remove() {
  local name="${1:-}" file tmp
  [ -n "$name" ] || return 1
  file="$(pnix_cart_file)" || return 1
  [ -f "$file" ] || return 1
  tmp="$(mktemp "${file}.XXXXXX")" || return 1
  awk -F'\t' -v n="$name" '$1 != n' "$file" > "$tmp"
  chmod 600 "$tmp" 2> /dev/null || true
  mv "$tmp" "$file"
}

pnix_cart_list() {
  local file
  file="$(pnix_cart_file)" || return 1
  [ -f "$file" ] || return 1
  awk 'NF { print }' "$file"
}

pnix_cart_count() {
  local file
  file="$(pnix_cart_file)" || return 1
  [ -f "$file" ] || {
    printf '0\n'
    return 0
  }
  awk 'NF { n++ } END { print n + 0 }' "$file"
}

pnix_cart_clear() {
  local file
  file="$(pnix_cart_file)" || return 1
  pnix_cart_init || return 1
  : > "$file"
}

pnix_cart_validate_file() {
  local file="${1:-}" line lineno=0 name origin note nfields
  [ -f "$file" ] || return 1
  # shellcheck disable=SC2094
  while IFS= read -r line || [ -n "$line" ]; do
    lineno=$((lineno + 1))
    [ -n "$line" ] || continue
    nfields="$(awk -F'\t' '{ print NF }' <<< "$line")"
    if [ "$nfields" -ne 3 ]; then
      log_err_t msg.flow_cart_bad_row "$file" "$lineno" "$nfields"
      return 1
    fi
    IFS=$'\t' read -r name origin note <<< "$line"
    if ! _pnix_cart_valid_name "$name"; then
      log_err_t msg.flow_bad_profile_name "$name"
      return 1
    fi
  done < "$file"
}

pnix_cart_load() {
  local source="${1:-}" file
  [ -f "$source" ] || return 1
  pnix_cart_validate_file "$source" || return 1
  file="$(pnix_cart_file)" || return 1
  _pnix_cart_ensure_file "$file" || return 1
  cp "$source" "$file"
  chmod 600 "$file" 2> /dev/null || true
}

pnix_cart_save() {
  local target="${1:-}" file tmp
  [ -n "$target" ] || return 1
  [ "$target" = "none" ] && return 0
  file="$(pnix_cart_file)" || return 1
  [ -f "$file" ] || return 1
  if [ -e "$target" ] && [ "${PNIX_CART_OVERWRITE:-0}" != "1" ]; then
    log_warn_t msg.flow_cart_exists "$target"
    return 2
  fi
  mkdir -p "$(dirname "$target")" || return 1
  tmp="$(mktemp "${target}.XXXXXX")" || return 1
  cp "$file" "$tmp" || {
    rm -f "$tmp"
    return 1
  }
  chmod 600 "$tmp" 2> /dev/null || true
  mv "$tmp" "$target" || {
    rm -f "$tmp"
    return 1
  }
}

pnix_draft_has() {
  local package="${1:-}" file
  [ -n "$package" ] || return 1
  file="$(pnix_draft_file)" || return 1
  [ -f "$file" ] || return 1
  awk -F'\t' -v p="$package" '$1 == p { found = 1 } END { exit !found }' "$file"
}

pnix_draft_add() {
  local package="${1:-}" origin="${2:-search}" note="${3:-}" file
  [ -n "$package" ] || return 1
  _pnix_cart_valid_name "$package" || {
    log_err_t msg.flow_bad_package_name "$package"
    return 1
  }
  file="$(pnix_draft_file)" || return 1
  pnix_draft_init || return 1
  pnix_draft_has "$package" && return 0
  printf '%s\t%s\t%s\n' "$package" "$origin" "$note" >> "$file"
}

pnix_draft_remove() {
  local package="${1:-}" file tmp
  [ -n "$package" ] || return 1
  file="$(pnix_draft_file)" || return 1
  [ -f "$file" ] || return 1
  tmp="$(mktemp "${file}.XXXXXX")" || return 1
  awk -F'\t' -v p="$package" '$1 != p' "$file" > "$tmp"
  chmod 600 "$tmp" 2> /dev/null || true
  mv "$tmp" "$file"
}

pnix_draft_list() {
  local file
  file="$(pnix_draft_file)" || return 1
  [ -f "$file" ] || return 1
  awk 'NF { print }' "$file"
}

pnix_draft_count() {
  local file
  file="$(pnix_draft_file)" || return 1
  [ -f "$file" ] || {
    printf '0\n'
    return 0
  }
  awk 'NF { n++ } END { print n + 0 }' "$file"
}

pnix_draft_clear() {
  local file
  file="$(pnix_draft_file)" || return 1
  pnix_draft_init || return 1
  : > "$file"
}
