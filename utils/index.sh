#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/index.sh - Normalized profile/catalog index cache for search.

if ! declare -F pnix_keyword_normalize > /dev/null 2>&1; then
  # shellcheck source=./catalog.sh
  . "${BASH_SOURCE[0]%/*}/catalog.sh"
fi
if ! declare -F pnix_list_entries > /dev/null 2>&1; then
  # shellcheck source=./list.sh
  . "${BASH_SOURCE[0]%/*}/list.sh"
fi

pnix_index_cache_dir() {
  local dir="${PNIX_INDEX_CACHE_DIR:-}"
  if [ -z "$dir" ]; then
    if [ -n "${XDG_CACHE_HOME:-}" ]; then
      dir="${XDG_CACHE_HOME}/pnix/index"
    elif [ -n "${HOME:-}" ]; then
      dir="${HOME}/.cache/pnix/index"
    else
      dir="${TMPDIR:-/tmp}/pnix-index-$(id -u)"
    fi
  fi
  if ! mkdir -p "$dir" 2> /dev/null || [ ! -w "$dir" ]; then
    dir="${TMPDIR:-/tmp}/pnix-index-$(id -u)"
    mkdir -p "$dir" 2> /dev/null || return 1
  fi
  chmod 700 "$dir" 2> /dev/null || true
  printf '%s\n' "$dir"
}

pnix_index_key() {
  local distro="${PNIX_DISTRO:-}" dir
  {
    printf 'v2\t%s\t%s\n' "$distro" "${PNIX_PROFILES_ROOT:-}"
    for dir in "${PNIX_ROOT:-}/catalog" "${PNIX_PROFILES_ROOT:-}/catalog"; do
      [ -d "$dir" ] || continue
      find "$dir" -maxdepth 1 -type f -printf '%p\t%T@\t%s\n' 2> /dev/null
    done
    for dir in \
      "$(pnix_local_profiles_dir 2> /dev/null || true)" \
      "$(pnix_local_cached_dir 2> /dev/null || true)" \
      "$(pnix_upstream_cached_dir 2> /dev/null || true)" \
      "$(pnix_local_unused_dir 2> /dev/null || true)" \
      "${PNIX_PROFILES_ROOT:-}/templates/${distro}"; do
      [ -n "$dir" ] && [ -d "$dir" ] || continue
      find "$dir" -maxdepth 2 -type f \( -name '*.conf' -o -name '*.conf.template' \) \
        -printf '%p\t%T@\t%s\n' 2> /dev/null
    done
  } | if command -v sha256sum > /dev/null 2>&1; then
    sha256sum | cut -d' ' -f1
  else
    cksum | tr ' ' '-'
  fi
}

pnix_index_file() {
  local dir key
  dir="$(pnix_index_cache_dir)" || return 1
  key="$(pnix_index_key)" || return 1
  printf '%s/%s-%s.tsv\n' "$dir" "${PNIX_DISTRO:-unknown}" "$key"
}

pnix_index_build() {
  local file tmp source name path conf desc tags deps haystack
  local catalog keywords package cdesc ctags profiles note extra
  file="$(pnix_index_file)" || return 1
  tmp="$(mktemp "${file}.XXXXXX")" || return 1
  {
    while IFS=$'\t' read -r source name path conf; do
      [ -n "$name" ] || continue
      desc="$(pnix_list_field "$conf" DESC || true)"
      tags="$(pnix_list_field "$conf" TAGS || true)"
      deps="$(pnix_list_block "$conf" DEPS || true)"
      haystack="$(pnix_keyword_normalize "$name $desc $tags $deps $path")"
      printf 'profile\t%s\t%s\t%s\t%s\t%s\t-\t%s\n' \
        "$name" "$desc" "$tags" "$source" "$conf" "$haystack"
    done < <(pnix_list_entries "${PNIX_DISTRO:-}" available 0 "")
    catalog="$(pnix_catalog_file 2> /dev/null || true)"
    if [ -n "$catalog" ]; then
      while IFS=$'\t' read -r keywords package cdesc ctags profiles note; do
        [ -n "$package" ] || continue
        extra="$note"
        [ "$profiles" != "-" ] && extra="${extra} profiles:${profiles}"
        haystack="$(pnix_keyword_normalize "$keywords $package $cdesc $ctags $profiles $note")"
        printf 'catalog\t%s\t%s\t%s\t-\t-\t%s\t%s\n' \
          "$package" "$cdesc" "$ctags" "$extra" "$haystack"
      done < <(pnix_catalog_rows "$catalog" 2> /dev/null || true)
    fi
  } > "$tmp"
  chmod 600 "$tmp" 2> /dev/null || true
  mv "$tmp" "$file" || {
    rm -f "$tmp"
    return 1
  }
}

pnix_index_load() {
  local file
  [ "${PNIX_INDEX_CACHE:-1}" = "0" ] && return 1
  file="$(pnix_index_file)" || return 1
  if [ -f "$file" ] && ! awk -F'\t' 'NF != 8 { exit 1 }' "$file" > /dev/null 2>&1; then
    rm -f "$file"
  fi
  if [ ! -f "$file" ]; then
    pnix_index_build > /dev/null || return 1
  fi
  [ -f "$file" ] || return 1
  cat "$file"
}

pnix_index_refresh() {
  local dir
  dir="$(pnix_index_cache_dir)" || return 1
  rm -f "$dir/${PNIX_DISTRO:-unknown}-"*.tsv
  pnix_index_build
}
