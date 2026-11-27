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

pnix_cart_installed_cache() {
  local cache="${PNIX_CART_INSTALLED_CACHE:-}" driver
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
  driver="${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-query.sh"
  [ -x "$driver" ] || return 1
  "$driver" --manual > "$cache" 2> /dev/null || return 1
  export PNIX_CART_INSTALLED_READY=1
}

pnix_cart_profile_installed() {
  local name="${1:-}" cache="${PNIX_CART_INSTALLED_CACHE:-}" pkg
  [ "${PNIX_CART_INSTALLED_KNOWN:-1}" = "0" ] && return 1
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
  local source="${1:-}" dest="${2:-}" line nfields kind name target origin note
  [ -f "$source" ] || return 1
  : > "$dest"
  while IFS= read -r line || [ -n "$line" ]; do
    [ -n "$line" ] || continue
    nfields="$(awk -F'\t' '{ print NF }' <<< "$line")"
    case "$nfields" in
      3)
        IFS=$'\t' read -r name origin note <<< "$line"
        _pnix_cart_valid_name "$name" || return 1
        printf '%s\t%s\t%s\n' "$name" "$origin" "$note" >> "$dest"
        ;;
      5)
        IFS=$'\t' read -r kind name target origin note <<< "$line"
        case "$kind" in
          profile)
            _pnix_cart_valid_name "$name" || return 1
            log_warn_t msg.cart_legacy_profile "$name"
            printf '%s\t%s\t%s\n' "$name" "$origin" "$note" >> "$dest"
            ;;
          package)
            log_warn_t msg.cart_legacy_package_skipped "$name"
            ;;
          *)
            return 1
            ;;
        esac
        ;;
      *)
        return 1
        ;;
    esac
  done < "$source"
}

pnix_cart_resume() {
  local target="${1:-${PNIX_CART_FILE:-}}" tmp cleaned installed_cache=""
  local name origin note choice
  [ -n "$target" ] && [ "$target" != "none" ] || return 0
  [ -f "$target" ] && [ -s "$target" ] || return 0
  tmp="$(mktemp "${TMPDIR:-/tmp}/pnix-cart-resume.XXXXXX")" || return 0
  cleaned="$(mktemp "${TMPDIR:-/tmp}/pnix-cart-clean.XXXXXX")" || {
    rm -f "$tmp"
    return 0
  }
  if ! pnix_cart_clean_file "$target" "$tmp"; then
    rm -f "$tmp" "$cleaned"
    pnix_cart_backup_corrupt "$target"
    return 0
  fi
  if [ -z "${PNIX_CART_INSTALLED_CACHE:-}" ]; then
    installed_cache="$(mktemp "${TMPDIR:-/tmp}/pnix-cart-installed.XXXXXX")"
    PNIX_CART_INSTALLED_CACHE="$installed_cache"
    export PNIX_CART_INSTALLED_CACHE
  fi
  if pnix_cart_installed_cache; then
    export PNIX_CART_INSTALLED_KNOWN=1
  else
    export PNIX_CART_INSTALLED_KNOWN=0
  fi
  while IFS=$'\t' read -r name origin note; do
    [ -n "$name" ] || continue
    if [ "${PNIX_CART_INSTALLED_KNOWN:-1}" = "1" ] && pnix_cart_profile_installed "$name"; then
      log_info_t msg.cart_installed_skipped "$name"
      continue
    fi
    printf '%s\t%s\t%s\n' "$name" "$origin" "$note" >> "$cleaned"
  done < "$tmp"
  rm -f "$tmp"
  if [ ! -s "$cleaned" ]; then
    rm -f "$cleaned" "$installed_cache"
    log_info_t msg.cart_all_installed
    if pnix_ui_flow_confirm --default no --prompt "$(pnix_msg msg.cart_clear_installed)"; then
      pnix_cart_clear_target "$target"
    fi
    return 0
  fi
  log_info_t msg.cart_previous_profiles
  while IFS=$'\t' read -r name origin note; do
    [ -n "$name" ] && printf '  - %s\n' "$name"
  done < "$cleaned"
  while true; do
    choice="$(pnix_ui_flow_action -- \
      "$(pnix_msg msg.cart_reuse)" \
      "$(pnix_msg msg.cart_reset)" \
      "$(pnix_msg msg.cart_details)" \
      "$(pnix_msg msg.cart_exit)")" || {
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
        pnix_ui_flow_confirm --default no --prompt "$(pnix_msg msg.cart_reset_confirm)" || continue
        pnix_cart_clear_target "$target"
        rm -f "$cleaned" "$installed_cache"
        return 0
        ;;
      "$(pnix_msg msg.cart_details)")
        while IFS=$'\t' read -r name origin note; do
          [ -n "$name" ] && printf '  - %s (%s) %s\n' "$name" "$origin" "$note"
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
  local target="${1:-$(pnix_cart_file 2> /dev/null || true)}" tmp cleaned installed_cache=""
  local name origin note removed=0
  [ -n "$target" ] && [ -f "$target" ] || return 0
  tmp="$(mktemp "${TMPDIR:-/tmp}/pnix-cart-prune.XXXXXX")" || return 1
  cleaned="$(mktemp "${TMPDIR:-/tmp}/pnix-cart-prune-clean.XXXXXX")" || {
    rm -f "$tmp"
    return 1
  }
  if ! pnix_cart_clean_file "$target" "$tmp"; then
    rm -f "$tmp" "$cleaned"
    pnix_cart_backup_corrupt "$target"
    return 1
  fi
  if [ -z "${PNIX_CART_INSTALLED_CACHE:-}" ]; then
    installed_cache="$(mktemp "${TMPDIR:-/tmp}/pnix-cart-installed.XXXXXX")"
    PNIX_CART_INSTALLED_CACHE="$installed_cache"
    export PNIX_CART_INSTALLED_CACHE
  fi
  if pnix_cart_installed_cache; then
    export PNIX_CART_INSTALLED_KNOWN=1
  else
    export PNIX_CART_INSTALLED_KNOWN=0
  fi
  while IFS=$'\t' read -r name origin note; do
    [ -n "$name" ] || continue
    if [ "${PNIX_CART_INSTALLED_KNOWN:-1}" = "1" ] && pnix_cart_profile_installed "$name"; then
      log_info_t msg.cart_installed_skipped "$name"
      removed=$((removed + 1))
      continue
    fi
    printf '%s\t%s\t%s\n' "$name" "$origin" "$note" >> "$cleaned"
  done < "$tmp"
  _pnix_cart_replace "$target" "$cleaned" || {
    rm -f "$tmp" "$cleaned" "$installed_cache"
    return 1
  }
  rm -f "$tmp" "$cleaned" "$installed_cache"
  log_info_t msg.cart_prune_done "$removed"
}
