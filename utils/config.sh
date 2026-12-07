#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/config.sh - User configuration file, editor detection, and language helpers.

[ -n "${_PNIX_CONFIG_LOADED:-}" ] && return 0
_PNIX_CONFIG_LOADED=1

# Path to the tracked config template.
pnix_config_template_file() {
  printf '%s\n' "${PNIX_ROOT:-}/.pnix.config"
}

# Path to the active user config file (XDG config by default).
# PNIX_CONFIG_FILE overrides the default and must resolve to an absolute path.
pnix_config_file() {
  local file="${PNIX_CONFIG_FILE:-}"
  if [ -n "$file" ]; then
    _pnix_abs_path "$file"
    return $?
  fi
  if [ -n "${XDG_CONFIG_HOME:-}" ]; then
    _pnix_abs_path "${XDG_CONFIG_HOME%/}/pnix/config"
    return $?
  fi
  [ -n "${HOME:-}" ] || return 1
  _pnix_abs_path "${HOME}/.config/pnix/config"
}

# Create the active user config from the template when it does not exist yet.
# The template is never modified; the user copy is always made user-writable.
pnix_config_ensure() {
  local file template
  file="$(pnix_config_file)" || return 1
  template="$(pnix_config_template_file)"
  [ -f "$file" ] && return 0
  mkdir -p "$(dirname "$file")" || return 1
  if [ -f "$template" ]; then
    cp -- "$template" "$file" || return 1
  else
    : > "$file" || return 1
  fi
  chmod 644 "$file" 2> /dev/null || true
}

# Print the value of a KEY=VALUE entry from one config file.
# The file is parsed, never executed: comments and blank lines are skipped,
# whitespace around the key and value is trimmed, and optional single/double
# quotes around the value are stripped. Prints the last match; returns 1 when
# the file or the key is missing.
# Usage: _pnix_config_read <KEY> <file>
_pnix_config_read() {
  local key="${1:-}" file="${2:-}" line name value
  [ -n "$key" ] || return 1
  [ -r "$file" ] || return 1
  value=""
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      '' | '#'*) continue ;;
    esac
    line="${line%%#*}"
    case "$line" in
      *=*) ;;
      *) continue ;;
    esac
    name="${line%%=*}"
    name="${name//[[:space:]]/}"
    [ "$name" = "$key" ] || continue
    value="${line#*=}"
    value="${value#"${value%%[![:space:]]*}"}"
    value="${value%"${value##*[![:space:]]}"}"
    value="${value%\"}"
    value="${value#\"}"
    value="${value%\'}"
    value="${value#\'}"
  done < "$file"
  [ -n "$value" ] || return 1
  printf '%s\n' "$value"
}

# Print a config value. Once the active file exists it is the source of truth;
# the tracked template is only used before install/configure creates it.
# Usage: pnix_config_get <KEY>
pnix_config_get() {
  local key="${1:-}" file template
  [ -n "$key" ] || return 1
  file="$(pnix_config_file)"
  if [ -r "$file" ]; then
    _pnix_config_read "$key" "$file"
    return
  fi
  template="$(pnix_config_template_file)"
  _pnix_config_read "$key" "$template"
}

# Update or append a KEY=VALUE line in the active config (or a given file),
# preserving comments and other keys. An empty value comments the key out.
# The tracked template is never modified: writes to the default file ensure
# `.pnix.local.config` exists first.
# Usage: pnix_config_set <KEY> <value> [file]
pnix_config_set() {
  local key="${1:-}" value="${2:-}" file="${3:-}" tmp line replaced=0 has_active=0 default_file
  [ -n "$key" ] || return 1
  [[ "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || return 1
  default_file="$(pnix_config_file)"
  file="${file:-$default_file}"
  if [ "$file" = "$default_file" ]; then
    pnix_config_ensure || return 1
  fi
  mkdir -p "$(dirname "$file")" || return 1
  [ -f "$file" ] || : > "$file"
  if grep -Eq "^[[:space:]]*${key}[[:space:]]*=" "$file"; then
    has_active=1
  fi
  tmp="${file}.$$"
  : > "$tmp" || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    if [[ "$line" =~ ^[[:space:]]*${key}[[:space:]]*= ]]; then
      if [ "$replaced" -eq 0 ]; then
        if [ -n "$value" ]; then
          printf '%s=%s\n' "$key" "$value" >> "$tmp"
        else
          printf '# %s=\n' "$key" >> "$tmp"
        fi
        replaced=1
      fi
      continue
    fi
    if [ "$has_active" -eq 0 ] && [ "$replaced" -eq 0 ] \
      && [[ "$line" =~ ^[[:space:]]*#[[:space:]]*${key}[[:space:]]*= ]]; then
      if [ -n "$value" ]; then
        printf '%s=%s\n' "$key" "$value" >> "$tmp"
        replaced=1
      fi
      printf '%s\n' "$line" >> "$tmp"
      continue
    fi
    printf '%s\n' "$line" >> "$tmp"
  done < "$file"
  if [ "$replaced" -eq 0 ] && [ -n "$value" ]; then
    printf '%s=%s\n' "$key" "$value" >> "$tmp"
  fi
  if [ -e "$file" ]; then
    chmod --reference="$file" "$tmp" 2> /dev/null || true
  fi
  mv -f "$tmp" "$file"
}

# Read a setting with precedence: environment > active config (or template before install) > default.
# Usage: pnix_setting <KEY> [default]
pnix_setting() {
  local key="${1:-}" default="${2:-}" value
  [ -n "$key" ] || return 1
  value="${!key:-}"
  [ -n "$value" ] || value="$(pnix_config_get "$key" || true)"
  printf '%s\n' "${value:-$default}"
}

# Path to the list of editors offered by the installer.
pnix_editor_list_file() {
  printf '%s\n' "${PNIX_ROOT:-}/utils/editors.list"
}

# Print the bundled micro binary when it is executable.
# Checks the architecture slot first, then the flat fallback slot.
pnix_bundled_micro() {
  local arch candidate
  arch="$(uname -m)"
  for candidate in \
    "${PNIX_ROOT:-}/vendor/micro/${arch}/micro" \
    "${PNIX_ROOT:-}/vendor/micro/micro"; do
    if [ -x "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

# Print editors from the list that are installed, as "command|label|note".
# File order is preserved, so the list doubles as the preference order.
# Returns 1 when the list cannot be read.
# Usage: pnix_detect_editors [listfile]
pnix_detect_editors() {
  local file="${1:-}" cmd label note
  file="${file:-$(pnix_editor_list_file)}"
  [ -r "$file" ] || return 1
  while IFS='|' read -r cmd label note || [ -n "$cmd" ]; do
    case "$cmd" in
      '' | '#'*) continue ;;
    esac
    [ -n "$label" ] || label="$cmd"
    command -v "$cmd" > /dev/null 2>&1 || continue
    printf '%s|%s|%s\n' "$cmd" "$label" "$note"
  done < "$file"
}

# Print the languages offered by the installer as "code|label" lines.
pnix_languages() {
  printf '%s\n' \
    'en|English' \
    'vi|Tiếng Việt' \
    'zh|中文' \
    'ja|日本語' \
    'fr|Français' \
    'de|Deutsch' \
    'es|Español'
}
