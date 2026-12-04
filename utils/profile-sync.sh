#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/profile-sync.sh - compare local profile forks with upstream.

pnix_sync_local_dir() {
  printf '%s/%s\n' "$(pnix_local_cached_dir)" "${1:-}"
}

pnix_sync_upstream_dir() {
  printf '%s/%s\n' "$(pnix_upstream_cached_dir)" "${1:-}"
}

pnix_sync_local_names() {
  local dir
  dir="$(pnix_local_cached_dir)"
  [ -d "$dir" ] || return 0
  find "$dir" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2> /dev/null | LC_ALL=C sort
}

pnix_sync_rel_files() {
  local dir="${1:-}"
  [ -d "$dir" ] || return 0
  (
    cd "$dir" || exit 1
    find . -type f -print0 2> /dev/null \
      | while IFS= read -r -d '' file; do
        file="${file#./}"
        case "$file" in
          .pnix-origin) continue ;;
        esac
        printf '%s\n' "$file"
      done \
      | LC_ALL=C sort
  )
}

pnix_sync_tree_digest() {
  pnix_profile_tree_digest "${1:-}"
}

pnix_sync_base_digest() {
  local commit="${1:-}" path="${2:-}" file rel
  [ -n "$commit" ] && [ -n "$path" ] || return 1
  git -C "$PNIX_PROFILES_ROOT" cat-file -e "${commit}^{commit}" 2> /dev/null || return 1
  {
    while IFS= read -r file; do
      [ -n "$file" ] || continue
      rel="${file#"$path"/}"
      case "$rel" in
        .pnix-origin) continue ;;
      esac
      printf 'file %s\n' "$rel"
      git -C "$PNIX_PROFILES_ROOT" show "${commit}:${file}" || return 1
    done < <(git -C "$PNIX_PROFILES_ROOT" ls-tree -r --name-only "$commit" -- "$path" 2> /dev/null | LC_ALL=C sort)
  } | _pnix_sha256_stdin
}

pnix_sync_origin_fields() {
  local dir="${1:-}" origin commit path digest
  origin="$(pnix_profile_origin_read "$dir" 2> /dev/null || true)"
  [ -n "$origin" ] || return 1
  commit="$(printf '%s\n' "$origin" | sed -n 's/^commit=//p')"
  path="$(printf '%s\n' "$origin" | sed -n 's/^path=//p')"
  digest="$(printf '%s\n' "$origin" | sed -n 's/^digest=//p')"
  [ -n "$path" ] || return 1
  [ -n "$commit" ] || [ -n "$digest" ] || return 1
  printf '%s\n%s\n%s\n' "$commit" "$path" "$digest"
}

# Print one of: up-to-date, local-changed, upstream-changed, both-changed,
# removed, unknown, local-only.
pnix_sync_classify() {
  local name="${1:-}" local_dir upstream_dir commit path origin_digest
  local base_digest="" local_digest upstream_digest
  [ -n "$name" ] || return 1
  local_dir="$(pnix_sync_local_dir "$name")"
  upstream_dir="$(pnix_sync_upstream_dir "$name")"
  [ -d "$local_dir" ] || {
    printf 'local-only\n'
    return 0
  }
  if [ ! -d "$upstream_dir" ]; then
    if pnix_profile_origin_read "$local_dir" > /dev/null 2>&1; then
      printf 'removed\n'
    else
      printf 'local-only\n'
    fi
    return 0
  fi
  {
    read -r commit || true
    read -r path || true
    read -r origin_digest || true
  } < <(pnix_sync_origin_fields "$local_dir" || true)
  if [ -z "${path:-}" ] || { [ -z "${commit:-}" ] && [ -z "${origin_digest:-}" ]; }; then
    printf 'unknown\n'
    return 0
  fi
  if [ -n "${commit:-}" ]; then
    base_digest="$(pnix_sync_base_digest "$commit" "$path" 2> /dev/null || true)"
  fi
  if [ -z "$base_digest" ] && [ -n "${origin_digest:-}" ]; then
    base_digest="$origin_digest"
  fi
  if [ -z "$base_digest" ]; then
    printf 'unknown\n'
    return 0
  fi
  local_digest="$(pnix_sync_tree_digest "$local_dir" 2> /dev/null || true)"
  upstream_digest="$(pnix_sync_tree_digest "$upstream_dir" 2> /dev/null || true)"
  if [ "$local_digest" = "$upstream_digest" ]; then
    printf 'up-to-date\n'
  elif [ "$base_digest" = "$local_digest" ]; then
    printf 'upstream-changed\n'
  elif [ "$base_digest" = "$upstream_digest" ]; then
    printf 'local-changed\n'
  else
    printf 'both-changed\n'
  fi
}

pnix_sync_diff() {
  local name="${1:-}" local_dir upstream_dir rel
  local -a local_files=() upstream_files=()
  [ -n "$name" ] || return 1
  local_dir="$(pnix_sync_local_dir "$name")"
  upstream_dir="$(pnix_sync_upstream_dir "$name")"
  mapfile -t local_files < <(pnix_sync_rel_files "$local_dir")
  mapfile -t upstream_files < <(pnix_sync_rel_files "$upstream_dir")

  for rel in "${local_files[@]}"; do
    [ -n "$rel" ] || continue
    if [ ! -f "${upstream_dir}/${rel}" ]; then
      log_info_t msg.sync_diff_removed "$rel"
    elif ! cmp -s "${local_dir}/${rel}" "${upstream_dir}/${rel}"; then
      diff -u --label "local/${rel}" --label "upstream/${rel}" \
        "${local_dir}/${rel}" "${upstream_dir}/${rel}" || true
    fi
  done
  for rel in "${upstream_files[@]}"; do
    [ -n "$rel" ] || continue
    [ -f "${local_dir}/${rel}" ] || log_info_t msg.sync_diff_added "$rel"
  done
}

pnix_sync_backup() {
  local name="${1:-}" local_dir backup
  [ -n "$name" ] || return 1
  local_dir="$(pnix_sync_local_dir "$name")"
  [ -d "$local_dir" ] || return 1
  backup="$(pnix_local_profiles_root)/backup/${PNIX_DISTRO}/${name}.$(date +%s)"
  mkdir -p "$(dirname "$backup")" || return 1
  cp -a "$local_dir" "$backup" || return 1
  printf '%s\n' "$backup"
}

pnix_sync_take_upstream() {
  local name="${1:-}" local_dir upstream_dir backup commit digest path
  [ -n "$name" ] || return 1
  local_dir="$(pnix_sync_local_dir "$name")"
  upstream_dir="$(pnix_sync_upstream_dir "$name")"
  [ -d "$local_dir" ] && [ -d "$upstream_dir" ] || return 1
  backup="$(pnix_sync_backup "$name")" || {
    log_err_t msg.sync_backup_failed "$name"
    return 1
  }
  log_info_t msg.sync_backup "$backup"
  rm -rf -- "$local_dir" || return 1
  mkdir -p "$local_dir" || return 1
  if ! _pnix_profile_copy_unit "$upstream_dir" "$local_dir"; then
    rm -rf -- "$local_dir"
    cp -a "$backup" "$local_dir" || true
    log_err_t msg.sync_take_failed "$name"
    return 1
  fi
  commit="$(git -C "$PNIX_PROFILES_ROOT" rev-parse HEAD 2> /dev/null || true)"
  digest="$(pnix_profile_tree_digest "$local_dir" 2> /dev/null || true)"
  path="cached_profiles/${PNIX_DISTRO}/${name}"
  if [ -n "$commit" ] || [ -n "$digest" ]; then
    pnix_profile_origin_write "$local_dir" "$commit" "$path" "$digest" || true
  fi
  log_info_t msg.sync_taken "$name"
}
