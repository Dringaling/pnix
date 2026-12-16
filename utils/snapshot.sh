#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/snapshot.sh - profile snapshots stored under PNIX_STATE_DIR.
#
# A snapshot is a text-only copy of a profile plus a `meta` manifest. It is
# built in staging/ and moved to installed/ only after the backend and hooks
# succeed, so remove/gc can clean up even when the profile definition is gone.

[ -n "${_PNIX_SNAPSHOT_LOADED:-}" ] && return 0
_PNIX_SNAPSHOT_LOADED=1

# shellcheck source=notify.sh
. "${BASH_SOURCE[0]%/*}/notify.sh"

_pnix_snapshot_dir() {
  local sub="$1" name="${2:-}" root
  [ -n "$name" ] || return 1
  root="$(pnix_state_distro_dir)" || return 1
  printf '%s/%s/%s\n' "$root" "$sub" "$name"
}

# Print the installed snapshot directory for a profile.
pnix_snapshot_installed_dir() {
  _pnix_snapshot_dir installed "${1:-}"
}

# Print the staging snapshot directory for a profile.
pnix_snapshot_staging_dir() {
  _pnix_snapshot_dir staging "${1:-}"
}

# Print the quarantine directory for a broken snapshot.
pnix_snapshot_broken_root() {
  local root
  root="$(pnix_state_distro_dir)" || return 1
  printf '%s/broken\n' "$root"
}

# Read one KEY=VALUE field from a snapshot meta file without sourcing it.
pnix_snapshot_meta() {
  local dir="${1:-}" key="${2:-}"
  [ -n "$dir" ] && [ -n "$key" ] || return 1
  pnix_kv_get "${dir}/meta" "$key"
}

# Hash every snapshot file except meta.
pnix_snapshot_hash() {
  _pnix_dir_digest "${1:-}" file meta
}

# Copy one text file into a snapshot, rejecting symlinks and binaries.
_pnix_snapshot_copy_text() {
  local src="${1:-}" dest="${2:-}"
  [ -f "$src" ] && [ ! -L "$src" ] || return 1
  pnix_file_is_text "$src" || return 1
  mkdir -p "$(dirname "$dest")" || return 1
  cp -- "$src" "$dest" || return 1
}

# Build a staging snapshot from a profile definition.
pnix_snapshot_write() {
  local conf="${1:-}" pkg="${2:-}" token="${3:-}" adopted="${4:-0}"
  local stem dir staging installed layout digest hash file rel origin existing_origin
  [ -f "$conf" ] && [ ! -L "$conf" ] || return 1
  [ -n "$pkg" ] && [ -n "$token" ] || return 1
  stem="$(pnix_conf_stem "$conf")" || return 1
  origin="${PNIX_INSTALL_ORIGIN:-manual}"
  case "$origin" in
    manual | pre_dep) ;;
    *) origin="manual" ;;
  esac
  installed="$(pnix_snapshot_installed_dir "$stem" 2> /dev/null || true)"
  if [ "$origin" = "pre_dep" ] && [ -n "$installed" ] && [ -d "$installed" ]; then
    existing_origin="$(pnix_snapshot_meta "$installed" INSTALL_ORIGIN 2> /dev/null || true)"
    if [ "$existing_origin" = "manual" ]; then
      origin="manual"
    fi
  fi
  dir="$(dirname "$conf")"
  staging="$(pnix_snapshot_staging_dir "$stem")" || return 1
  pnix_snapshot_rm "$staging" || return 1
  mkdir -p "$staging" || return 1
  chmod 700 "$staging" 2> /dev/null || true

  _pnix_snapshot_copy_text "$conf" "$staging/${stem}.conf" || return 1
  layout="flat"
  if [ "$(basename "$dir")" = "$stem" ]; then
    layout="dir"
    if [ -e "${dir}/${stem}-hooks.sh" ]; then
      _pnix_snapshot_copy_text "${dir}/${stem}-hooks.sh" \
        "$staging/${stem}-hooks.sh" || return 1
    fi
    for file in "${dir}/${stem}"-hooks.*.log; do
      [ -e "$file" ] || continue
      _pnix_snapshot_copy_text "$file" "$staging/$(basename "$file")" || return 1
    done
    if [ -d "${dir}/assets" ]; then
      if find "${dir}/assets" -type l -print -quit | grep -q .; then
        return 1
      fi
      while IFS= read -r -d '' file; do
        rel="${file#"$dir"/}"
        _pnix_snapshot_copy_text "$file" "$staging/$rel" || return 1
      done < <(find "${dir}/assets" -type f -print0 | LC_ALL=C sort -z)
    fi
  fi

  digest="$(pnix_profile_digest "$conf")" || return 1
  hash="$(pnix_snapshot_hash "$staging")" || return 1
  {
    printf 'PKG_NAME=%s\n' "$pkg"
    printf 'TOKEN=%s\n' "$token"
    printf 'DIGEST=%s\n' "$digest"
    printf 'BACKEND=%s\n' "$PNIX_BACKEND"
    printf 'LAYOUT=%s\n' "$layout"
    printf 'ADOPTED=%s\n' "$adopted"
    printf 'INSTALL_ORIGIN=%s\n' "$origin"
    printf 'CREATED=%s\n' "$(date +%s)"
    printf 'SNAPSHOT_HASH=%s\n' "$hash"
  } > "$staging/meta" || return 1
  return 0
}

# Make a snapshot read-only.
pnix_snapshot_seal() {
  local dir="${1:-}"
  [ -d "$dir" ] || return 1
  find "$dir" -type f -exec chmod 400 {} + || return 1
  find "$dir" -type d -exec chmod 500 {} + || return 1
}

# Rewrite TOKEN and PKG_NAME in an installed snapshot's meta without touching
# the profile content. SNAPSHOT_HASH excludes meta, so the snapshot stays valid.
# Usage: pnix_snapshot_retoken <name> <new_token> <new_pkg>
pnix_snapshot_retoken() {
  local name="${1:-}" token="${2:-}" pkg="${3:-}" dir file tmp line
  local found_token=0 found_pkg=0
  [ -n "$name" ] && [ -n "$token" ] && [ -n "$pkg" ] || return 1
  dir="$(pnix_snapshot_installed_dir "$name")" || return 1
  file="${dir}/meta"
  [ -f "$file" ] || return 1
  tmp="${file}.$$"
  chmod u+w "$dir" 2> /dev/null || true
  chmod u+w "$file" 2> /dev/null || true
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      TOKEN=*)
        line="TOKEN=$token"
        found_token=1
        ;;
      PKG_NAME=*)
        line="PKG_NAME=$pkg"
        found_pkg=1
        ;;
    esac
    printf '%s\n' "$line" >> "$tmp" || return 1
  done < "$file"
  [ "$found_token" -eq 1 ] || printf 'TOKEN=%s\n' "$token" >> "$tmp"
  [ "$found_pkg" -eq 1 ] || printf 'PKG_NAME=%s\n' "$pkg" >> "$tmp"
  mv -f "$tmp" "$file" || return 1
  chmod 400 "$file" 2> /dev/null || true
  chmod 500 "$dir" 2> /dev/null || true
  return 0
}

# Update INSTALL_ORIGIN in an installed snapshot's meta without touching
# profile content. SNAPSHOT_HASH excludes meta, so the snapshot stays valid.
# Usage: pnix_snapshot_set_origin <name> <manual|pre_dep>
pnix_snapshot_set_origin() {
  local name="${1:-}" origin="${2:-}" dir file tmp line found=0
  [ -n "$name" ] || return 1
  case "$origin" in
    manual | pre_dep) ;;
    *) return 1 ;;
  esac
  dir="$(pnix_snapshot_installed_dir "$name")" || return 1
  file="${dir}/meta"
  [ -f "$file" ] || return 1
  tmp="${file}.$$"
  chmod u+w "$dir" 2> /dev/null || true
  chmod u+w "$file" 2> /dev/null || true
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      INSTALL_ORIGIN=*)
        line="INSTALL_ORIGIN=$origin"
        found=1
        ;;
    esac
    printf '%s\n' "$line" >> "$tmp" || return 1
  done < "$file"
  [ "$found" -eq 1 ] || printf 'INSTALL_ORIGIN=%s\n' "$origin" >> "$tmp"
  mv -f "$tmp" "$file" || return 1
  chmod 400 "$file" 2> /dev/null || true
  chmod 500 "$dir" 2> /dev/null || true
  return 0
}

# Remove a snapshot or staging directory, making it writable first.
pnix_snapshot_rm() {
  local dir="${1:-}"
  [ -n "$dir" ] || return 1
  [ -e "$dir" ] || return 0
  chmod -R u+w "$dir" 2> /dev/null || true
  rm -rf -- "$dir"
}

# Move a staging snapshot into installed/, keeping the old one until success.
pnix_snapshot_commit() {
  local name="${1:-}" staging installed backup=""
  [ -n "$name" ] || return 1
  staging="$(pnix_snapshot_staging_dir "$name")" || return 1
  installed="$(pnix_snapshot_installed_dir "$name")" || return 1
  [ -d "$staging" ] || return 1
  mkdir -p "$(dirname "$installed")" || return 1
  if [ -e "$installed" ]; then
    backup="${installed}.old.$(date +%s).$$"
    chmod -R u+w "$installed" 2> /dev/null || true
    mv "$installed" "$backup" || return 1
  fi
  if ! mv "$staging" "$installed"; then
    [ -n "$backup" ] && mv "$backup" "$installed"
    return 1
  fi
  if ! pnix_snapshot_seal "$installed"; then
    [ -n "$backup" ] && {
      rm -rf "$installed"
      mv "$backup" "$installed"
    }
    return 1
  fi
  [ -n "$backup" ] && rm -rf "$backup"
  return 0
}

# Validate a snapshot's owner, layout and syntax, without checking the hash.
pnix_snapshot_validate_structure() {
  local dir="${1:-}" stem file
  [ -d "$dir" ] && [ ! -L "$dir" ] || return 1
  pnix_state_owner_ok "$dir" || return 1
  if find "$dir" -type l -print -quit | grep -q .; then
    return 1
  fi
  while IFS= read -r -d '' file; do
    pnix_file_is_text "$file" || return 1
  done < <(find "$dir" -type f -print0)
  stem="$(basename "$dir")"
  [ -f "${dir}/${stem}.conf" ] || return 1
  pnix_bash_syntax_ok "${dir}/${stem}.conf" || return 1
  if [ -f "${dir}/${stem}-hooks.sh" ]; then
    pnix_bash_syntax_ok "${dir}/${stem}-hooks.sh" || return 1
  fi
  return 0
}

# Validate a snapshot before sourcing anything from it.
pnix_snapshot_validate() {
  local dir="${1:-}" hash
  pnix_snapshot_validate_structure "$dir" || return 1
  hash="$(pnix_snapshot_hash "$dir")" || return 1
  [ "$hash" = "$(pnix_snapshot_meta "$dir" SNAPSHOT_HASH)" ] || return 1
  return 0
}

# Print the status of an installed snapshot:
#   missing, token-mismatch, valid, struct-ok, or corrupted.
# Usage: pnix_snapshot_status <name> [tok] [allow_struct]
pnix_snapshot_status() {
  local name="${1:-}" tok="${2:-}" allow_struct="${3:-0}" dir snap_tok
  dir="$(pnix_snapshot_installed_dir "$name" 2> /dev/null || true)"
  if [ -z "$dir" ] || [ ! -d "$dir" ]; then
    printf 'missing\n'
    return 0
  fi
  if [ -n "$tok" ]; then
    snap_tok="$(pnix_snapshot_meta "$dir" TOKEN 2> /dev/null || true)"
    if [ -n "$snap_tok" ] && [ "$snap_tok" != "$tok" ]; then
      printf 'token-mismatch\n'
      return 0
    fi
  fi
  if pnix_snapshot_validate "$dir" > /dev/null 2>&1; then
    printf 'valid\n'
  elif [ "$allow_struct" = "1" ] \
    && pnix_snapshot_validate_structure "$dir" > /dev/null 2>&1; then
    printf 'struct-ok\n'
  else
    printf 'corrupted\n'
  fi
}

# Move a broken installed snapshot into broken/<name>.<timestamp>.
# Usage: pnix_snapshot_quarantine <name>
pnix_snapshot_quarantine() {
  local name="${1:-}" installed broken_root base dest n=0
  [ -n "$name" ] || return 1
  installed="$(pnix_snapshot_installed_dir "$name")" || return 1
  [ -d "$installed" ] || return 0
  broken_root="$(pnix_snapshot_broken_root)" || return 1
  mkdir -p "$broken_root" || return 1
  chmod -R u+w "$installed" 2> /dev/null || true
  base="${broken_root}/${name}.$(date +%s)"
  dest="$base"
  while [ -e "$dest" ] || [ -L "$dest" ]; do
    n=$((n + 1))
    dest="${base}.${n}"
  done
  mv "$installed" "$dest" || return 1
  printf '%s\n' "$dest"
}

# Print the OWNED_PATHS declared by the snapshot's conf.
pnix_snapshot_owned_paths() {
  local dir="${1:-}" stem
  [ -n "$dir" ] || return 1
  stem="$(basename "$dir")"
  pnix_owned_paths "${dir}/${stem}.conf"
}

# Print the first OWNED_PATHS entry that another installed snapshot also declares.
pnix_snapshot_duplicate_owned() {
  local conf="${1:-}" name="${2:-}" root dir path
  local -A want=()
  [ -f "$conf" ] || return 1
  root="$(pnix_state_distro_dir)/installed"
  [ -d "$root" ] || return 1
  while IFS= read -r path; do
    [ -n "$path" ] && want["$path"]=1
  done < <(pnix_owned_paths "$conf")
  [ ${#want[@]} -gt 0 ] || return 1
  for dir in "$root"/*; do
    [ -d "$dir" ] || continue
    [ "$(basename "$dir")" = "$name" ] && continue
    while IFS= read -r path; do
      if [ -n "$path" ] && [[ -v want["$path"] ]]; then
        printf '%s\n' "$path"
        return 0
      fi
    done < <(pnix_snapshot_owned_paths "$dir" 2> /dev/null || true)
  done
  return 1
}

# Prune OWNED_PATHS that the new manifest no longer declares.
# Paths still owned by CONFIG_PATHS or another snapshot are kept.
pnix_snapshot_prune_paths() {
  local old_dir="${1:-}" new_conf="${2:-}" name="${3:-}"
  local path dir installed_root
  local -A keep=()
  [ -d "$old_dir" ] && [ -f "$new_conf" ] || return 0
  while IFS= read -r path; do
    [ -n "$path" ] && keep["$path"]=1
  done < <(pnix_owned_paths "$new_conf")
  while IFS= read -r path; do
    [ -n "$path" ] && keep["$path"]=1
  done < <(pnix_config_paths "$new_conf")
  installed_root="$(pnix_state_distro_dir)/installed"
  if [ -d "$installed_root" ]; then
    for dir in "$installed_root"/*; do
      [ -d "$dir" ] || continue
      [ "$(basename "$dir")" = "$name" ] && continue
      while IFS= read -r path; do
        [ -n "$path" ] && keep["$path"]=1
      done < <(pnix_snapshot_owned_paths "$dir")
    done
  fi
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    [ -n "${keep[$path]:-}" ] && continue
    pnix_owned_path_ok "$path" || continue
    [ -e "$path" ] || [ -L "$path" ] || continue
    if rm -f -- "$path"; then
      log_info_t msg.pruned_path "$path"
    else
      log_warn_t msg.prune_failed "$path"
    fi
  done < <(pnix_snapshot_owned_paths "$old_dir")
}

# Prepare the staging snapshot for an install and check backend isolation.
pnix_snapshot_prepare() {
  local conf="${1:-}" name="${2:-}" pkg="${3:-}" token="${4:-}"
  local installed backend adopted=0
  installed="$(pnix_snapshot_installed_dir "$name")" || return 1
  if [ -e "$installed" ]; then
    backend="$(pnix_snapshot_meta "$installed" BACKEND || true)"
    if [ -n "$backend" ] && [ "$backend" != "$PNIX_BACKEND" ]; then
      log_err_t msg.snapshot_backend_mismatch "$installed" "$backend" "$PNIX_BACKEND"
      return 1
    fi
  elif [ -n "$(pnix_record_get "$pkg" || true)" ]; then
    # The package is recorded but the snapshot is gone: this is an adoption.
    adopted=1
  fi
  pnix_snapshot_write "$conf" "$pkg" "$token" "$adopted" || {
    log_err_t msg.snapshot_failed "$name"
    return 1
  }
  log_info_t msg.snapshot_staged "$(pnix_snapshot_staging_dir "$name")"
  return 0
}

# Commit the staging snapshot, skipping an identical installed snapshot.
pnix_snapshot_finalize() {
  local name="${1:-}" staging installed old_digest new_digest old_origin req_origin
  staging="$(pnix_snapshot_staging_dir "$name")" || return 1
  installed="$(pnix_snapshot_installed_dir "$name")" || return 1
  [ -d "$staging" ] || return 0
  if [ -d "$installed" ]; then
    old_digest="$(pnix_snapshot_meta "$installed" DIGEST || true)"
    new_digest="$(pnix_snapshot_meta "$staging" DIGEST || true)"
    if [ -n "$old_digest" ] && [ "$old_digest" = "$new_digest" ]; then
      old_origin="$(pnix_snapshot_meta "$installed" INSTALL_ORIGIN 2> /dev/null || true)"
      req_origin="${PNIX_INSTALL_ORIGIN:-manual}"
      if [ "$old_origin" = "pre_dep" ] && [ "$req_origin" = "manual" ]; then
        pnix_snapshot_set_origin "$name" "manual" || return 1
      fi
      pnix_snapshot_rm "$staging"
      return 0
    fi
  fi
  pnix_snapshot_commit "$name" || {
    log_err_t msg.snapshot_failed "$name"
    return 1
  }
  log_info_t msg.snapshot_saved "$installed"
  return 0
}
