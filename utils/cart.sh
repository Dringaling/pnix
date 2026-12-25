#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/cart.sh - Profile-only install cart plus a session package draft (payload-only lists).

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

_pnix_cart_valid_payload() {
  local val="${1:-}"
  [ -n "$val" ] || return 1
  case "$val" in
    *".."* | *"/"* | *" "* | *$'\t'* | *$'\r'*) return 1 ;;
  esac
  [[ "$val" =~ ^[a-z0-9][a-z0-9+._-]*(:[a-zA-Z0-9+._-]+)*$ ]]
}

_pnix_cart_normalize_profile_payload() {
  local val="${1:-}"
  case "$val" in
    profile:*) printf '%s\n' "$val" ;;
    *:*) printf '%s\n' "$val" ;;
    *) printf 'profile:%s\n' "$val" ;;
  esac
}

pnix_cart_profile_name() {
  local payload="${1:-}" rest
  case "$payload" in
    profile:*)
      rest="${payload#profile:}"
      printf '%s\n' "${rest%%:*}"
      ;;
    *)
      printf '%s\n' "$payload"
      ;;
  esac
}

_pnix_listfile_has() {
  local file="${1:-}" key="${2:-}"
  [ -n "$key" ] && [ -n "$file" ] && [ -f "$file" ] || return 1
  grep -Fxq -- "$key" "$file"
}

_pnix_listfile_add() {
  local file_fn="$1" key="${2:-}" bad_msg="$3" file
  [ -n "$key" ] || return 1
  _pnix_cart_valid_payload "$key" || {
    log_err_t "$bad_msg" "$key"
    return 1
  }
  file="$("$file_fn")" || return 1
  _pnix_cart_ensure_file "$file" || return 1
  _pnix_listfile_has "$file" "$key" && return 0
  printf '%s\n' "$key" >> "$file"
}

_pnix_listfile_remove() {
  local file="${1:-}" key="${2:-}" tmp
  [ -n "$key" ] && [ -n "$file" ] && [ -f "$file" ] || return 1
  tmp="$(mktemp "${file}.XXXXXX")" || return 1
  awk -v k="$key" '$0 != k' "$file" > "$tmp"
  chmod 600 "$tmp" 2> /dev/null || true
  mv "$tmp" "$file"
}

_pnix_listfile_list() {
  local file="${1:-}"
  [ -n "$file" ] && [ -f "$file" ] || return 1
  awk 'NF { print }' "$file"
}

_pnix_listfile_count() {
  local file="${1:-}"
  [ -n "$file" ] || return 1
  [ -f "$file" ] || {
    printf '0\n'
    return 0
  }
  awk 'NF { n++ } END { print n + 0 }' "$file"
}

_pnix_listfile_clear() {
  local file="${1:-}"
  [ -n "$file" ] || return 1
  _pnix_cart_ensure_file "$file" || return 1
  : > "$file"
}

pnix_cart_has() {
  local file key
  file="$(pnix_cart_file)" || return 1
  key="$(_pnix_cart_normalize_profile_payload "${1:-}")"
  _pnix_listfile_has "$file" "$key"
}

pnix_cart_add() {
  local raw="${1:-}" key
  _pnix_cart_valid_payload "$raw" || {
    log_err_t msg.flow_bad_profile_name "$raw"
    return 1
  }
  key="$(_pnix_cart_normalize_profile_payload "$raw")"
  _pnix_listfile_add pnix_cart_file "$key" msg.flow_bad_profile_name
}

pnix_cart_remove() {
  local file raw="${1:-}" key
  file="$(pnix_cart_file)" || return 1
  key="$(_pnix_cart_normalize_profile_payload "$raw")"
  _pnix_listfile_remove "$file" "$key"
}

pnix_cart_list() {
  local file
  file="$(pnix_cart_file)" || return 1
  _pnix_listfile_list "$file"
}

pnix_cart_count() {
  local file
  file="$(pnix_cart_file)" || return 1
  _pnix_listfile_count "$file"
}

pnix_cart_clear() {
  local file
  file="$(pnix_cart_file)" || return 1
  _pnix_listfile_clear "$file"
}

_pnix_cart_valid_namespaced_payload() {
  local val="${1:-}"
  [ -n "$val" ] || return 1
  case "$val" in
    *".."* | *"/"* | *" "* | *$'\t'* | *$'\r'*) return 1 ;;
  esac
  [[ "$val" =~ ^[a-z0-9][a-z0-9+._-]*(:[a-zA-Z0-9+._-]+)+$ ]]
}

pnix_cart_validate_file() {
  local file="${1:-}" line lineno=0
  [ -f "$file" ] || return 1
  # shellcheck disable=SC2094
  while IFS= read -r line || [ -n "$line" ]; do
    lineno=$((lineno + 1))
    [ -n "$line" ] || continue
    if ! _pnix_cart_valid_namespaced_payload "$line"; then
      log_err_t msg.flow_cart_bad_row "$file" "$lineno" "$line"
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
  local target="${1:-}" file
  [ -n "$target" ] || return 1
  [ "$target" = "none" ] && return 0
  file="$(pnix_cart_file)" || return 1
  [ -f "$file" ] || return 1
  if [ -e "$target" ] && [ "${PNIX_CART_OVERWRITE:-0}" != "1" ]; then
    log_warn_t msg.flow_cart_exists "$target"
    return 2
  fi
  _pnix_cart_replace "$target" "$file"
}

pnix_draft_has() {
  local file
  file="$(pnix_draft_file)" || return 1
  _pnix_listfile_has "$file" "${1:-}"
}

pnix_draft_add() {
  _pnix_listfile_add pnix_draft_file "${1:-}" msg.flow_bad_package_name
}

pnix_draft_remove() {
  local file
  file="$(pnix_draft_file)" || return 1
  _pnix_listfile_remove "$file" "${1:-}"
}

pnix_draft_list() {
  local file
  file="$(pnix_draft_file)" || return 1
  _pnix_listfile_list "$file"
}

pnix_draft_count() {
  local file
  file="$(pnix_draft_file)" || return 1
  _pnix_listfile_count "$file"
}

pnix_draft_clear() {
  local file
  file="$(pnix_draft_file)" || return 1
  _pnix_listfile_clear "$file"
}

pnix_cart_installed_cache() {
  local cache="${PNIX_CART_INSTALLED_CACHE:-}"
  if [ -z "$cache" ]; then
    cache="$(mktemp "${TMPDIR:-/tmp}/pnix-cart-installed.XXXXXX")" || return 1
    PNIX_CART_INSTALLED_CACHE="$cache"
    export PNIX_CART_INSTALLED_CACHE
  fi
  if [ -n "${PNIX_CART_INSTALLED_READY:-}" ] && [ -f "$cache" ]; then
    return 0
  fi
  if [ -s "$cache" ]; then
    export PNIX_CART_INSTALLED_READY=1
    return 0
  fi
  pnix_query_installed_cache --manual "$cache" || return 1
  export PNIX_CART_INSTALLED_READY=1
}

pnix_cart_profile_installed() {
  local payload="${1:-}" name cache="${PNIX_CART_INSTALLED_CACHE:-}" pkg
  [ "${PNIX_CART_INSTALLED_KNOWN:-1}" = "0" ] && return 1
  name="$(pnix_cart_profile_name "$payload")"
  [ -n "$name" ] && [ -f "$cache" ] || return 1
  pkg="$(pnix_pkg_name "$name" 2> /dev/null || true)"
  [ -n "$pkg" ] || return 1
  grep -Fxq -- "$pkg" "$cache"
}

_pnix_cart_replace() {
  local target="${1:-}" source="${2:-}" tmp
  [ -n "$target" ] && [ -f "$source" ] || return 1
  mkdir -p "$(dirname "$target")" || return 1
  tmp="$(mktemp "${target}.XXXXXX")" || return 1
  cp "$source" "$tmp" || {
    rm -f "$tmp"
    return 1
  }
  chmod 600 "$tmp" 2> /dev/null || true
  mv "$tmp" "$target" || {
    rm -f "$tmp"
    return 1
  }
}

pnix_cart_clear_target() {
  local target="${1:-}" tmp
  [ -n "$target" ] || return 1
  tmp="$(mktemp "${TMPDIR:-/tmp}/pnix-cart-empty.XXXXXX")" || return 1
  _pnix_cart_replace "$target" "$tmp" || {
    rm -f "$tmp"
    return 1
  }
  rm -f "$tmp"
}

pnix_cart_backup_corrupt() {
  local target="${1:-}" backup
  [ -f "$target" ] || return 0
  backup="${target}.bak.$(date +%s)"
  mv "$target" "$backup" || return 1
  log_warn_t msg.cart_corrupt_backup "$backup"
}

pnix_cart_clean_file() {
  local source="${1:-}" dest="${2:-}" line
  [ -f "$source" ] || return 1
  : > "$dest"
  while IFS= read -r line || [ -n "$line" ]; do
    [ -n "$line" ] || continue
    _pnix_cart_valid_namespaced_payload "$line" || return 1
    printf '%s\n' "$line" >> "$dest"
  done < "$source"
}

_pnix_cart_prepare_clean() {
  local target="${1:-}" cleaned="${2:-}" out_removed="${3:-}"
  local tmp payload skipped=0
  tmp="$(mktemp "${TMPDIR:-/tmp}/pnix-cart-clean.XXXXXX")" || return 1
  if ! pnix_cart_clean_file "$target" "$tmp"; then
    rm -f "$tmp"
    pnix_cart_backup_corrupt "$target"
    return 1
  fi
  if pnix_cart_installed_cache; then
    export PNIX_CART_INSTALLED_KNOWN=1
  else
    export PNIX_CART_INSTALLED_KNOWN=0
  fi
  : > "$cleaned"
  while IFS= read -r payload; do
    [ -n "$payload" ] || continue
    if [ "${PNIX_CART_INSTALLED_KNOWN:-1}" = "1" ] && pnix_cart_profile_installed "$payload"; then
      log_info_t msg.cart_installed_skipped "$(pnix_cart_profile_name "$payload")"
      skipped=$((skipped + 1))
      continue
    fi
    printf '%s\n' "$payload" >> "$cleaned"
  done < "$tmp"
  rm -f "$tmp"
  [ -n "$out_removed" ] && printf -v "$out_removed" '%s' "$skipped"
  return 0
}

pnix_cart_resume() {
  local target="${1:-${PNIX_CART_FILE:-}}" cleaned owned_cache="" installed_cache=""
  local payload choice
  [ -n "$target" ] && [ "$target" != "none" ] || return 0
  [ -f "$target" ] && [ -s "$target" ] || return 0
  cleaned="$(mktemp "${TMPDIR:-/tmp}/pnix-cart-clean.XXXXXX")" || return 0
  [ -z "${PNIX_CART_INSTALLED_CACHE:-}" ] && owned_cache=1
  if ! _pnix_cart_prepare_clean "$target" "$cleaned"; then
    [ -n "$owned_cache" ] && installed_cache="${PNIX_CART_INSTALLED_CACHE:-}"
    rm -f "$cleaned" "$installed_cache"
    return 0
  fi
  [ -n "$owned_cache" ] && installed_cache="${PNIX_CART_INSTALLED_CACHE:-}"
  if [ ! -s "$cleaned" ]; then
    rm -f "$cleaned" "$installed_cache"
    log_info_t msg.cart_all_installed
    if pnix_ui_confirm --default no --prompt "$(pnix_msg msg.cart_clear_installed)"; then
      pnix_cart_clear_target "$target"
    fi
    return 0
  fi
  log_info_t msg.cart_previous_profiles
  while IFS= read -r payload; do
    [ -n "$payload" ] && printf '  - %s\n' "$payload"
  done < "$cleaned"
  while true; do
    choice="$(pnix_ui_menu --with-desc -- \
      "$(pnix_msg msg.cart_reuse)"$'\t'"$(pnix_msg msg.cart_reuse_desc)" \
      "$(pnix_msg msg.cart_reset)"$'\t'"$(pnix_msg msg.cart_reset_desc)" \
      "$(pnix_msg msg.cart_details)"$'\t'"$(pnix_msg msg.cart_details_desc)" \
      "$(pnix_msg msg.cart_exit)"$'\t'"$(pnix_msg msg.cart_exit_desc)")" || {
        rm -f "$cleaned" "$installed_cache"
        return 1
      }
    case "$choice" in
      "$(pnix_msg msg.cart_reuse)")
        PNIX_FLOW_CART_LOADED=1
        PNIX_CART_OVERWRITE=1
        export PNIX_FLOW_CART_LOADED PNIX_CART_OVERWRITE
        if ! pnix_cart_load "$cleaned"; then
          rm -f "$cleaned" "$installed_cache"
          return 1
        fi
        pnix_cart_save "$target" > /dev/null || true
        rm -f "$cleaned" "$installed_cache"
        return 0
        ;;
      "$(pnix_msg msg.cart_reset)")
        pnix_ui_confirm --default no --prompt "$(pnix_msg msg.cart_reset_confirm)" || continue
        pnix_cart_clear_target "$target"
        rm -f "$cleaned" "$installed_cache"
        return 0
        ;;
      "$(pnix_msg msg.cart_details)")
        while IFS= read -r payload; do
          [ -n "$payload" ] && printf '  - %s\n' "$payload"
        done < "$cleaned"
        ;;
      *)
        rm -f "$cleaned" "$installed_cache"
        return 1
        ;;
    esac
  done
}

pnix_cart_prune() {
  local target="${1:-$(pnix_cart_file 2> /dev/null || true)}" cleaned owned_cache="" installed_cache=""
  local removed=0
  [ -n "$target" ] && [ -f "$target" ] || return 0
  cleaned="$(mktemp "${TMPDIR:-/tmp}/pnix-cart-prune-clean.XXXXXX")" || return 1
  [ -z "${PNIX_CART_INSTALLED_CACHE:-}" ] && owned_cache=1
  if ! _pnix_cart_prepare_clean "$target" "$cleaned" removed; then
    [ -n "$owned_cache" ] && installed_cache="${PNIX_CART_INSTALLED_CACHE:-}"
    rm -f "$cleaned" "$installed_cache"
    return 1
  fi
  [ -n "$owned_cache" ] && installed_cache="${PNIX_CART_INSTALLED_CACHE:-}"
  _pnix_cart_replace "$target" "$cleaned" || {
    rm -f "$cleaned" "$installed_cache"
    return 1
  }
  rm -f "$cleaned" "$installed_cache"
  log_info_t msg.cart_prune_done "$removed"
}
