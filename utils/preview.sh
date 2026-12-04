#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/preview.sh - Generic field-list renderer for the search preview.

pnix_preview_conf_file() {
  local candidate
  if [ -n "${PNIX_FZF_CONF:-}" ]; then
    printf '%s\n' "$PNIX_FZF_CONF"
    return 0
  fi
  for candidate in \
    "${PNIX_PROFILES_ROOT:-}/pnix.fzf.conf" \
    "${PNIX_ROOT:-}/pnix.fzf.conf"; do
    [ -n "$candidate" ] || continue
    [ -f "$candidate" ] || continue
    printf '%s\n' "$candidate"
    return 0
  done
  return 1
}

pnix_preview_label() {
  local field="${1:-}" key lower label
  [ -n "$field" ] || return 1
  lower="${field#@}"
  lower="${lower,,}"
  key="msg.preview_field_${lower}"
  if label="$(pnix_msg "$key" 2> /dev/null)"; then
    printf '%s\n' "$label"
  else
    printf '%s\n' "$field"
  fi
}

pnix_preview_fields() {
  local context="${1:-profile}" file section="" line value field
  local -a defaults=() out=() tokens=()
  local -A seen=()
  case "$context" in
    profile)
      defaults=(@source NAME DESC TAGS @hooks @path VERSION @deps WARNING)
      ;;
    package)
      defaults=(@source NAME DESC TAGS @status @deps @note)
      ;;
    *) return 1 ;;
  esac
  file="$(pnix_preview_conf_file 2> /dev/null || true)"
  if [ -n "$file" ] && [ -f "$file" ]; then
    while IFS= read -r line; do
      line="${line%%#*}"
      line="$(pnix_list_trim "$line")"
      [ -n "$line" ] || continue
      case "$line" in
        \[*\])
          section="${line#[}"
          section="${section%]}"
          section="$(pnix_list_trim "$section")"
          section="${section,,}"
          continue
          ;;
      esac
      [ "$section" = "$context" ] || continue
      case "$line" in
        fields[[:space:]]*=* | fields=*) value="${line#*=}" ;;
        *) continue ;;
      esac
      value="$(printf '%s' "$value" | tr ',' ' ')"
      read -r -a tokens <<< "$value"
      for field in "${tokens[@]}"; do
        case "$field" in
          @*)
            field="@${field#@}"
            field="${field,,}"
            ;;
          *) field="${field^^}" ;;
        esac
        case "$field" in
          @*) [[ "$field" =~ ^@[a-z_][a-z0-9_]*$ ]] || continue ;;
          *) [[ "$field" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue ;;
        esac
        [ -n "${seen[$field]:-}" ] && continue
        seen[$field]=1
        out+=("$field")
      done
    done < "$file"
  fi
  if [ ${#out[@]} -eq 0 ]; then
    out=("${defaults[@]}")
  fi
  printf '%s\n' "${out[@]}"
}

pnix_preview_raw_value() {
  local context="${1:-}" field="${2:-}" conf="${3:-}" name="${4:-}" desc="${5:-}" tags="${6:-}"
  case "$context" in
    profile)
      pnix_list_block "$conf" "$field" 2> /dev/null || true
      ;;
    package)
      case "$field" in
        NAME) printf '%s' "$name" ;;
        DESC) printf '%s' "$desc" ;;
        TAGS) printf '%s' "$tags" ;;
      esac
      ;;
  esac
}

pnix_preview_render() {
  local context="${1:-}" row="${2:-}"
  shift 2 || true
  local source name desc tags installed extra conf field value line key resolver
  local -a fields=()
  local -A ctx=()
  IFS=$'\t' read -r source name desc tags installed extra <<< "$row"
  source="${source#[}"
  source="${source%]}"
  conf=""
  [ "$context" = "profile" ] && conf="$extra"
  # shellcheck disable=SC2034 # read by resolvers through a nameref
  ctx=(
    [context]="$context"
    [source]="$source"
    [name]="$name"
    [desc]="$desc"
    [tags]="$tags"
    [installed]="$installed"
    [extra]="$extra"
    [conf]="$conf"
  )
  if [ "$#" -gt 0 ]; then
    fields=("$@")
  else
    mapfile -t fields < <(pnix_preview_fields "$context")
  fi
  for field in "${fields[@]}"; do
    [ -n "$field" ] || continue
    case "$field" in
      @*)
        field="@${field#@}"
        field="${field,,}"
        ;;
      *) field="${field^^}" ;;
    esac
    case "$field" in
      @*) [[ "$field" =~ ^@[a-z_][a-z0-9_]*$ ]] || continue ;;
      *) [[ "$field" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || continue ;;
    esac
    key="${field#@}"
    key="${key,,}"
    resolver="pnix_preview_line_${key}"
    if declare -F "$resolver" > /dev/null 2>&1; then
      line="$("$resolver" ctx || true)"
    else
      value="$(pnix_preview_raw_value "$context" "$field" "$conf" "$name" "$desc" "$tags")"
      [ -n "$value" ] || continue
      line="$(pnix_preview_label "$field"): $value"
    fi
    [ -n "$line" ] && printf '%s\n' "$line"
  done
  return 0
}
