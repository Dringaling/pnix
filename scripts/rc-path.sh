#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# shellcheck shell=bash
# scripts/rc-path.sh - Add or remove the ~/.local/bin PATH block in shell rc files.
#
# Sourced by install.sh and uninstall.sh so the block is written in one place.
# Only files that already exist are touched: a bash user never gets a new
# .zshrc. The block is delimited by markers, which makes repeated installs a
# no-op and lets uninstall remove exactly what pnix added.

PNIX_RC_MARK_BEGIN="# >>> pnix path >>>"
PNIX_RC_MARK_END="# <<< pnix path <<<"

# Print the rc files pnix may edit, in a stable order.
# Usage: pnix_rc_files [home]
pnix_rc_files() {
  local home="${1:-${HOME:-}}" name
  [ -n "$home" ] || return 0
  for name in .bashrc .zshrc .profile; do
    [ -f "$home/$name" ] && printf '%s\n' "$home/$name"
  done
  return 0
}

# True when the directory is already in PATH.
# Usage: pnix_rc_dir_in_path <dir>
pnix_rc_dir_in_path() {
  local dir="${1%/}"
  case ":${PATH:-}:" in
    *":$dir:"*) return 0 ;;
  esac
  return 1
}

# True when the file already carries the pnix PATH block.
# Usage: pnix_rc_has_block <file>
pnix_rc_has_block() {
  local file="${1:-}"
  [ -f "$file" ] || return 1
  grep -qxF "$PNIX_RC_MARK_BEGIN" "$file"
}

# Text written into the rc file. The default user directory is spelled with
# $HOME so the block stays correct when the rc belongs to another user (sudo).
_pnix_rc_path_text() {
  local dir="${1%/}" home="${2:-}"
  if [ -n "$home" ] && [ "$dir" = "$home/.local/bin" ]; then
    printf '%s\n' '$HOME/.local/bin'
  else
    printf '%s\n' "$dir"
  fi
}

# Append the PATH block to every existing rc file, unless PATH already has the
# directory or the block is already there.
# Usage: pnix_rc_add_path <dir> [home]
pnix_rc_add_path() {
  local dir="${1%/}" home="${2:-${HOME:-}}" file text changed=0
  if pnix_rc_dir_in_path "$dir"; then
    log_info_t msg.rc_path_present "$dir"
    return 0
  fi
  text="$(_pnix_rc_path_text "$dir" "$home")"
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    if pnix_rc_has_block "$file"; then
      log_info_t msg.rc_path_block_present "$file"
      continue
    fi
    {
      printf '%s\n' "$PNIX_RC_MARK_BEGIN"
      printf 'case ":$PATH:" in\n'
      printf '  *":%s:"*) ;;\n' "$text"
      printf '  *) PATH="%s:$PATH" ;;\n' "$text"
      printf 'esac\n'
      printf 'export PATH\n'
      printf '%s\n' "$PNIX_RC_MARK_END"
    } >> "$file"
    log_info_t msg.rc_path_added "$dir" "$file"
    changed=1
  done < <(pnix_rc_files "$home")
  if [ "$changed" -eq 0 ]; then
    log_warn_t msg.rc_path_no_files "$dir"
  fi
  return 0
}

# Remove the pnix PATH block from every existing rc file. Content outside the
# markers is preserved and the file keeps its owner and mode.
# Usage: pnix_rc_remove_path [home]
pnix_rc_remove_path() {
  local home="${1:-${HOME:-}}" file tmp
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    pnix_rc_has_block "$file" || continue
    if ! tmp="$(mktemp "${file}.pnix.XXXXXX" 2> /dev/null)"; then
      log_warn_t msg.rc_path_cannot_write "$file"
      continue
    fi
    if awk -v b="$PNIX_RC_MARK_BEGIN" -v e="$PNIX_RC_MARK_END" '
      $0 == b { skip = 1; next }
      skip == 1 && $0 == e { skip = 0; next }
      skip != 1 { print }
    ' "$file" > "$tmp"; then
      cat "$tmp" > "$file"
      log_info_t msg.rc_path_removed "$file"
    else
      log_warn_t msg.rc_path_cannot_write "$file"
    fi
    rm -f "$tmp"
  done < <(pnix_rc_files "$home")
  return 0
}
