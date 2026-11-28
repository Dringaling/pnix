#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/notify.sh - profile CONFIG_PATHS/NOTES and the trash prompt.
#
# Paths are metadata, not hook code. They are read with pnix_conf_field (a
# subshell) and only moved to the user's trash, never deleted in place.

# Print the safe CONFIG_PATHS entries, one per line, with ~ expanded.
pnix_config_paths() {
  local conf="${1:-}" raw line path
  [ -n "$conf" ] || return 1
  raw="$(pnix_conf_field "$conf" CONFIG_PATHS || true)"
  [ -n "$raw" ] || return 0
  while IFS= read -r line; do
    line="${line%%#*}"
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [ -n "$line" ] || continue
    if [ "$line" = "~" ]; then
      path="$HOME"
    elif [ "${line#\~/}" != "$line" ]; then
      path="$HOME/${line#\~/}"
    else
      path="$line"
    fi
    pnix_config_path_ok "$path" || continue
    printf '%s\n' "$path"
  done <<< "$raw"
}

# Return 0 when a path is safe to move to the trash.
pnix_config_path_ok() {
  local path="${1:-}"
  [ -n "$path" ] || return 1
  [ -n "${HOME:-}" ] || return 1
  case "$path" in
    / | "$HOME") return 1 ;;
  esac
  case "$path" in
    "$HOME"/*) ;;
    *) return 1 ;;
  esac
  case "$path" in
    *..* | *\** | *\?* | *\[* | *$'\n'*) return 1 ;;
  esac
  [ -L "$path" ] && return 1
  return 0
}

# Return 0 when a path is safe to delete or trash as pnix-owned.
# Files and symlinks under $HOME only; real directories are rejected.
pnix_owned_path_ok() {
  local path="${1:-}"
  [ -n "$path" ] || return 1
  [ -n "${HOME:-}" ] || return 1
  case "$path" in
    / | "$HOME") return 1 ;;
  esac
  case "$path" in
    "$HOME"/*) ;;
    *) return 1 ;;
  esac
  case "$path" in
    *..* | *\** | *\?* | *\[* | *$'\n'*) return 1 ;;
  esac
  [ -d "$path" ] && [ ! -L "$path" ] && return 1
  if [ -e "$path" ] && [ ! -f "$path" ] && [ ! -L "$path" ]; then
    return 1
  fi
  return 0
}

# Print safe OWNED_PATHS entries, one per line, with ~ expanded.
pnix_owned_paths() {
  local conf="${1:-}" raw line path seen=$'\n'
  [ -n "$conf" ] || return 1
  raw="$(pnix_conf_field "$conf" OWNED_PATHS || true)"
  [ -n "$raw" ] || return 0
  while IFS= read -r line; do
    line="${line%%#*}"
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    [ -n "$line" ] || continue
    if [ "$line" = "~" ]; then
      path="$HOME"
    elif [ "${line#\~/}" != "$line" ]; then
      path="$HOME/${line#\~/}"
    else
      path="$line"
    fi
    pnix_owned_path_ok "$path" || continue
    case "$seen" in
      *$'\n'"$path"$'\n'*) continue ;;
    esac
    seen+="$path"$'\n'
    printf '%s\n' "$path"
  done <<< "$raw"
}

# Delete or trash pnix-owned files according to the remove policy.
pnix_remove_owned_paths() {
  local conf="${1:-}" name="${2:-}" paths path action choice
  local header delete_label trash_label keep_label
  [ -n "$conf" ] || return 0
  [ "${PNIX_NO_HOOKS:-0}" = "1" ] && return 0
  paths="$(pnix_owned_paths "$conf")"
  [ -n "$paths" ] || return 0

  if [ "${ASSUME_NO:-false}" = "true" ]; then
    action="trash"
  elif [ "${ASSUME_YES:-false}" = "true" ]; then
    action="delete"
  elif [ "$(pnix_conf_field "$conf" REMOVE_OWNED_PROMPT || true)" = "false" ]; then
    action="trash"
  elif [ "${PNIX_NO_PROMPT:-0}" = "1" ] \
    || { [ "${PNIX_ASSUME_TTY:-0}" != "1" ] && [ ! -t 0 ]; }; then
    action="trash"
  else
    header="$(pnix_msg msg.hook_remove_owned "$name")"
    delete_label="$(pnix_msg msg.hook_remove_owned_delete)"
    trash_label="$(pnix_msg msg.hook_remove_owned_trash)"
    keep_label="$(pnix_msg msg.hook_remove_owned_keep)"
    while IFS= read -r path; do
      printf '    %s\n' "$path" >&2
    done <<< "$paths"
    choice="$(pnix_ui_menu --header "$header" -- \
      "$delete_label" "$trash_label" "$keep_label")" || choice="$trash_label"
    case "$choice" in
      "$delete_label") action="delete" ;;
      "$keep_label") action="keep" ;;
      *) action="trash" ;;
    esac
  fi

  [ "$action" = "keep" ] && return 0
  while IFS= read -r path; do
    [ -e "$path" ] || [ -L "$path" ] || continue
    if [ "$action" = "delete" ]; then
      if rm -f -- "$path"; then
        log_info_t msg.hook_owned_deleted "$path"
      else
        log_warn_t msg.hook_owned_delete_failed "$path"
      fi
    elif pnix_trash_move "$path"; then
      log_info_t msg.hook_owned_trashed "$path"
    else
      log_warn_t msg.hook_owned_trash_failed "$path"
    fi
  done <<< "$paths"
  return 0
}

# Print NOTES, dropping blank lines.
pnix_profile_notes() {
  local conf="${1:-}" raw line
  [ -n "$conf" ] || return 1
  raw="$(pnix_conf_field "$conf" NOTES || true)"
  [ -n "$raw" ] || return 0
  while IFS= read -r line; do
    [ -n "${line//[[:space:]]/}" ] || continue
    printf '%s\n' "$line"
  done <<< "$raw"
}

# Print the post-install summary in a result box (plain [OK] in CI).
pnix_print_install_summary() {
  local conf="${1:-}" pkg="${2:-}" version="${3:-}" paths notes msg line
  [ -n "$conf" ] || return 1
  [ -n "$pkg" ] || return 1
  paths="$(pnix_config_paths "$conf")"
  notes="$(pnix_profile_notes "$conf")"
  [ -n "$paths" ] || [ -n "$notes" ] || return 0
  msg="$(pnix_msg msg.hook_installed "$pkg")"
  [ -n "$version" ] && msg+=" ${version}"
  if [ -n "$paths" ]; then
    msg+=$'\n'"$(pnix_msg msg.hook_config_files)"
    while IFS= read -r line; do
      msg+=$'\n'"  ${line}"
    done <<< "$paths"
  fi
  if [ -n "$notes" ]; then
    msg+=$'\n'"$(pnix_msg msg.hook_notes)"
    while IFS= read -r line; do
      msg+=$'\n'"  ${line}"
    done <<< "$notes"
  fi
  pnix_ui_ok "$msg"
}

# Percent-encode a path for a .trashinfo file (byte-wise, locale independent).
pnix_urlencode() {
  local LC_ALL=C
  local input="${1:-}" out="" i c
  for ((i = 0; i < ${#input}; i++)); do
    c="${input:i:1}"
    case "$c" in
      [a-zA-Z0-9/._~-]) out+="$c" ;;
      *)
        printf -v c '%%%02X' "'$c"
        out+="$c"
        ;;
    esac
  done
  printf '%s' "$out"
}

# Move one path to the user's trash. Never deletes in place.
pnix_trash_move() {
  local path="${1:-}" bin data files info name dest stamp n=1 no_auto=0
  [ -n "$path" ] || return 1
  bin="${PNIX_TRASH_BIN:-}"
  if [ "$bin" = "none" ]; then
    bin=""
    no_auto=1
  fi
  if [ -z "$bin" ] && [ "$no_auto" -eq 0 ]; then
    if command -v gio > /dev/null 2>&1; then
      bin="$(command -v gio)"
    elif command -v trash-put > /dev/null 2>&1; then
      bin="$(command -v trash-put)"
    fi
  fi
  if [ -n "$bin" ]; then
    case "$(basename "$bin")" in
      gio) "$bin" trash -- "$path" ;;
      *) "$bin" -- "$path" ;;
    esac
    return $?
  fi
  data="${XDG_DATA_HOME:-${HOME}/.local/share}"
  files="${data}/Trash/files"
  info="${data}/Trash/info"
  mkdir -p "$files" "$info" || return 1
  name="$(basename "$path")"
  dest="${files}/${name}"
  while [ -e "$dest" ] || [ -e "${info}/${name}.trashinfo" ]; do
    name="$(basename "$path").${n}"
    dest="${files}/${name}"
    n=$((n + 1))
  done
  mv -- "$path" "$dest" || return 1
  stamp="$(date '+%Y-%m-%dT%H:%M:%S')"
  if ! {
    printf '[Trash Info]\n'
    printf 'Path=%s\n' "$(pnix_urlencode "$path")"
    printf 'DeletionDate=%s\n' "$stamp"
  } > "${info}/${name}.trashinfo"; then
    mv -- "$dest" "$path" || true
    return 1
  fi
  return 0
}

# Ask whether to move CONFIG_PATHS to the trash. Safe default: no.
pnix_prompt_remove_config() {
  local conf="${1:-}" name="${2:-}" paths path setting assume_yes=0
  [ -n "$conf" ] || return 0
  paths="$(pnix_config_paths "$conf")"
  [ -n "$paths" ] || return 0
  setting="$(pnix_conf_field "$conf" REMOVE_CONFIG_PROMPT || true)"
  [ "${setting,,}" = "false" ] && return 0
  [ "${PNIX_NO_HOOKS:-0}" = "1" ] && return 0
  [ "${ASSUME_NO:-false}" = "true" ] && return 0
  if [ "${ASSUME_YES:-false}" = "true" ]; then
    assume_yes=1
  elif [ "${PNIX_NO_PROMPT:-0}" = "1" ] \
    || { [ "${PNIX_ASSUME_TTY:-0}" != "1" ] && [ ! -t 0 ]; }; then
    return 0
  fi
  if [ "$assume_yes" -eq 0 ]; then
    while IFS= read -r path; do
      printf '    %s\n' "$path" >&2
    done <<< "$paths"
    pnix_ui_confirm --default no \
      --prompt "$(pnix_msg msg.hook_remove_config "$name")" || return 0
  fi
  while IFS= read -r path; do
    if pnix_trash_move "$path"; then
      log_info_t msg.hook_config_moved "$path"
    else
      log_warn_t msg.hook_trash_failed "$path"
    fi
  done <<< "$paths"
  return 0
}
