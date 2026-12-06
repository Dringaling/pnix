#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0

_pnix_ui_dir="${BASH_SOURCE[0]%/*}"
[ "$_pnix_ui_dir" = "${BASH_SOURCE[0]}" ] && _pnix_ui_dir="."
[ -f "${_pnix_ui_dir}/gum-theme.sh" ] && . "${_pnix_ui_dir}/gum-theme.sh"
unset _pnix_ui_dir

PNIX_UI_KEY_TOGGLE="tab"
PNIX_UI_KEY_SELECT_ALL="ctrl+a"
PNIX_UI_KEY_CONFIRM="enter"
PNIX_UI_KEY_CANCEL="esc"

_pnix_ui_prepare_vendor() {
  local tool candidate var arch
  [ -n "${PNIX_ROOT:-}" ] || return 0
  arch="$(uname -m 2> /dev/null || true)"
  [ -n "$arch" ] || return 0
  for tool in gum fzf; do
    if [ "$tool" = "gum" ]; then
      var="PNIX_GUM_BIN"
    else
      var="PNIX_FZF_BIN"
    fi
    eval "candidate=\${$var:-}"
    [ -n "$candidate" ] && continue
    for candidate in \
      "${PNIX_ROOT}/vendor/${tool}/${arch}/${tool}" \
      "${PNIX_ROOT}/vendor/${tool}/${tool}"; do
      [ -f "$candidate" ] || continue
      [ -x "$candidate" ] || chmod +x "$candidate" 2> /dev/null || true
      [ -x "$candidate" ] || continue
      export "$var=$candidate"
      break
    done
  done
}

pnix_ui_tool() {
  local tool="${1:-}" candidate arch
  _pnix_ui_prepare_vendor
  case "$tool" in
    gum) candidate="${PNIX_GUM_BIN:-}" ;;
    fzf) candidate="${PNIX_FZF_BIN:-}" ;;
    *) return 1 ;;
  esac
  if [ -n "$candidate" ] && [ -x "$candidate" ]; then
    printf '%s\n' "$candidate"
    return 0
  fi
  arch="$(uname -m)"
  for candidate in \
    "${PNIX_ROOT:-}/vendor/${tool}/${arch}/${tool}" \
    "${PNIX_ROOT:-}/vendor/${tool}/${tool}"; do
    if [ -x "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

pnix_ui_mode() {
  pnix_setting PNIX_UI auto
}

pnix_ui_enabled() {
  local mode
  [ "${PNIX_NO_PROMPT:-0}" = "1" ] && return 1
  mode="$(pnix_ui_mode)"
  [ "$mode" = "plain" ] && return 1
  case "$mode" in
    gum | fzf) return 0 ;;
  esac
  [ "${PNIX_ASSUME_TTY:-0}" = "1" ] && return 0
  [ -t 0 ] && [ -t 1 ]
}

# Interactive check for widgets/commands whose stdout is intentionally captured
# in command substitution (e.g. var="$(...)"), so fd 1 is a pipe while fd 0 or
# fd 2 stays attached to the terminal.
pnix_ui_capture_enabled() {
  local mode
  [ "${PNIX_NO_PROMPT:-0}" = "1" ] && return 1
  mode="$(pnix_ui_mode)"
  [ "$mode" = "plain" ] && return 1
  case "$mode" in
    gum | fzf) return 0 ;;
  esac
  [ "${PNIX_ASSUME_TTY:-0}" = "1" ] && return 0
  [ -t 0 ] || [ -t 2 ]
}

pnix_ui_use_tool() {
  local tool="${1:-}" mode
  [ "${PNIX_NO_PROMPT:-0}" = "1" ] && return 1
  mode="$(pnix_ui_mode)"
  [ "$mode" = "plain" ] && return 1
  case "$mode" in
    gum) [ "$tool" = "gum" ] || return 1 ;;
    fzf) [ "$tool" = "fzf" ] || return 1 ;;
    auto)
      if [ "${PNIX_ASSUME_TTY:-0}" != "1" ]; then
        [ -t 0 ] && [ -t 1 ] || return 1
      fi
      ;;
  esac
  pnix_ui_tool "$tool" > /dev/null
}

# Same as pnix_ui_use_tool, but allows stdout (and stdin for piped pickers) to
# be non-TTY as long as stdin or stderr is connected to the terminal.
pnix_ui_use_tool_capture() {
  local tool="${1:-}" mode
  [ "${PNIX_NO_PROMPT:-0}" = "1" ] && return 1
  mode="$(pnix_ui_mode)"
  [ "$mode" = "plain" ] && return 1
  case "$mode" in
    gum) [ "$tool" = "gum" ] || return 1 ;;
    fzf) [ "$tool" = "fzf" ] || return 1 ;;
    auto)
      if [ "${PNIX_ASSUME_TTY:-0}" != "1" ]; then
        [ -t 0 ] || [ -t 2 ] || return 1
      fi
      ;;
  esac
  pnix_ui_tool "$tool" > /dev/null
}

# Terminal line limit used to decide when markdown needs the pager.
# Usage: _pnix_ui_markdown_line_limit
# Prints PNIX_UI_MARKDOWN_LINES when set, otherwise the terminal height,
# falling back to 24 rows when neither is available.
_pnix_ui_markdown_line_limit() {
  local lines="${PNIX_UI_MARKDOWN_LINES:-}" size

  if [ -z "$lines" ]; then
    lines="$(tput lines 2> /dev/null || true)"
  fi
  if [ -z "$lines" ]; then
    size="$(stty size 2> /dev/null < /dev/tty || true)"
    lines="${size%% *}"
  fi
  case "$lines" in
    '' | *[!0-9]*) lines=24 ;;
  esac
  printf '%s\n' "$lines"
}

# Content width used when wrapping markdown.
# Usage: _pnix_ui_markdown_width
# Prints PNIX_UI_MARKDOWN_WIDTH when set, otherwise the terminal width minus
# the gum indent and pager gutter, falling back to 68 columns.
_pnix_ui_markdown_width() {
  local cols="${PNIX_UI_MARKDOWN_WIDTH:-}" size width

  if [ -n "$cols" ]; then
    case "$cols" in
      '' | *[!0-9]*) cols=68 ;;
    esac
    printf '%s\n' "$cols"
    return 0
  fi

  cols="$(tput cols 2> /dev/null || true)"
  if [ -z "$cols" ]; then
    size="$(stty size 2> /dev/null < /dev/tty || true)"
    cols="${size#* }"
  fi
  case "$cols" in
    '' | *[!0-9]*) cols=80 ;;
  esac
  width=$((cols - 12))
  [ "$width" -ge 30 ] || width=30
  printf '%s\n' "$width"
}

# Render markdown with gum, forcing colour unless the caller opted out.
# Usage: _pnix_ui_markdown_gum <gum_binary>
_pnix_ui_markdown_gum() {
  if [ -n "${NO_COLOR:-}" ]; then
    "$1" format
  else
    CLICOLOR_FORCE=1 "$1" format
  fi
}

# Render markdown files with gum when the UI is interactive.
# Usage: pnix_ui_markdown <file>...
# Returns 0 when the files were rendered; returns 1 without printing anything
# when the caller must fall back to plain cat (non-interactive, plain UI,
# missing gum, or a failed/empty render).
pnix_ui_markdown() {
  local mode gum rendered line_count line_limit use_pager=0
  local width theme file rule first=1

  [ "$#" -gt 0 ] || return 1
  pnix_ui_use_tool gum || return 1
  if [ "${PNIX_ASSUME_TTY:-0}" != "1" ] && [ ! -t 1 ]; then
    return 1
  fi

  mode="$(pnix_setting PNIX_UI_MARKDOWN auto)"
  [ "$mode" = "plain" ] && return 1

  gum="$(pnix_ui_tool gum)" || return 1
  width="$(_pnix_ui_markdown_width)"
  printf -v rule '%*s' "$width" ''
  rule="${rule// /─}"

  theme="${PNIX_ROOT:-}/utils/gum-markdown.json"
  if [ -z "${GUM_FORMAT_THEME:-}" ] && [ -f "$theme" ]; then
    export GUM_FORMAT_THEME="$theme"
  fi

  rendered="$(
    set -o pipefail
    {
      for file in "$@"; do
        if [ "$first" -eq 1 ]; then
          first=0
        else
          printf '\n\n%s\n\n' "$rule"
        fi
        cat "$file"
      done
    } | awk -v width="$width" -f "${PNIX_ROOT:-}/utils/markdown.awk" \
      | _pnix_ui_markdown_gum "$gum" \
      | awk -v width="$width" -f "${PNIX_ROOT:-}/utils/ansi-wrap.awk"
  )" || return 1
  [ -n "$rendered" ] || return 1

  case "$mode" in
    pager) use_pager=1 ;;
    auto)
      line_count="$(printf '%s\n' "$rendered" | wc -l | tr -d ' ')"
      line_limit="$(_pnix_ui_markdown_line_limit)"
      if [ "$line_count" -gt "$line_limit" ]; then
        use_pager=1
      fi
      ;;
  esac

  if [ "$use_pager" -eq 1 ]; then
    printf '%s\n' "$rendered" | "$gum" pager --soft-wrap \
      || printf '%s\n' "$rendered"
  else
    printf '%s\n' "$rendered"
  fi
}

pnix_ui_banner() {
  local title="${1:-}" subtitle="${2:-}" gum
  local -a text=()
  [ -n "$title" ] || return 0
  [ "${PNIX_NO_PROMPT:-0}" = "1" ] && return 0
  text=("$title")
  [ -n "$subtitle" ] && text+=("$subtitle")
  if [ "$(pnix_ui_mode)" != "plain" ] && gum="$(pnix_ui_tool gum)"; then
    if "$gum" style --border rounded --padding '0 1' --margin '0 1' \
      --foreground "$PNIX_GUM_SLS08_7" \
      --border-foreground "$PNIX_GUM_SLS08_4" -- "${text[@]}"; then
      return 0
    fi
  fi
  if [ -n "$subtitle" ]; then
    printf '%s: %s\n' "$title" "$subtitle"
  else
    printf '%s\n' "$title"
  fi
}

_pnix_ui_result() {
  local label="${1:-}" color="${2:-}" message="${3:-}" gum
  [ -n "$message" ] || return 0
  if [ "${PNIX_NO_PROMPT:-0}" != "1" ] \
    && [ "$(pnix_ui_mode)" != "plain" ] \
    && gum="$(pnix_ui_tool gum)"; then
    if "$gum" style --border rounded --padding '0 1' --margin '0 1' \
      --foreground "$color" \
      --border-foreground "$PNIX_GUM_SLS08_4" -- "$message"; then
      return 0
    fi
  fi
  printf '[%s] %s\n' "$label" "$message"
}

pnix_ui_ok() {
  _pnix_ui_result OK "$PNIX_GUM_SLS08_7" "${1:-}"
}

pnix_ui_err() {
  _pnix_ui_result ERROR "$PNIX_GUM_SLS08_5" "${1:-}"
}

pnix_ui_height() {
  local value pct
  value="$(pnix_setting PNIX_UI_HEIGHT 40%)"
  case "$value" in
    *%)
      pct="${value%\%}"
      case "$pct" in
        '' | *[!0-9]*) value="40%" ;;
        *)
          if [ "$pct" -lt 10 ] || [ "$pct" -gt 100 ]; then
            value="40%"
          fi
          ;;
      esac
      ;;
    *)
      case "$value" in
        '' | *[!0-9]*) value="40%" ;;
      esac
      ;;
  esac
  printf '%s\n' "$value"
}

pnix_ui_gum_height() {
  local value="${1:-}" pct lines
  [ -n "$value" ] || value="$(pnix_ui_height)"
  case "$value" in
    *%)
      pct="${value%\%}"
      case "$pct" in
        '' | *[!0-9]*) pct=40 ;;
      esac
      lines="${LINES:-}"
      if [ -z "$lines" ]; then
        lines="$(tput lines 2> /dev/null || true)"
      fi
      case "$lines" in
        '' | *[!0-9]*) lines=24 ;;
      esac
      value=$((lines * pct / 100))
      [ "$value" -ge 3 ] || value=3
      ;;
    *)
      case "$value" in
        '' | *[!0-9]*) value=10 ;;
      esac
      ;;
  esac
  printf '%s\n' "$value"
}

_pnix_ui_gum_choose() {
  local multi="${1:-0}" header="${2:-}" height="${3:-}"
  shift 3
  local gum out rc
  local -a args=(choose --show-help --select-if-one)
  gum="$(pnix_ui_tool gum)" || return 127
  if [ "$multi" -eq 1 ]; then
    args+=(--no-limit)
  else
    args+=(--limit 1)
  fi
  [ -n "$header" ] && args+=(--header "$header")
  args+=(--height "$(pnix_ui_gum_height "$height")")
  if out="$("$gum" "${args[@]}" -- "$@")"; then
    [ -n "$out" ] || return 1
    printf '%s\n' "$out"
    return 0
  else
    rc=$?
  fi
  return "$rc"
}

pnix_ui_pick() {
  local multi=0 prompt="" query="" preview="" delimiter="" with_nth="" header="" height="" plain=0 tool=auto
  local instruction="" hint="" gum_header="" fzf_header=""
  local line fzf out rc
  local -a lines=() args=() menu_args=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --multi)
        multi=1
        shift
        ;;
      --prompt)
        prompt="${2:-}"
        shift 2
        ;;
      --query)
        query="${2:-}"
        shift 2
        ;;
      --preview)
        preview="${2:-}"
        shift 2
        ;;
      --delimiter)
        delimiter="${2:-}"
        shift 2
        ;;
      --with-nth)
        with_nth="${2:-}"
        shift 2
        ;;
      --header)
        header="${2:-}"
        shift 2
        ;;
      --instruction)
        instruction="${2:-}"
        shift 2
        ;;
      --height)
        height="${2:-}"
        shift 2
        ;;
      --plain)
        plain=1
        shift
        ;;
      --tool)
        tool="${2:-auto}"
        shift 2
        ;;
      --)
        shift
        break
        ;;
      *) break ;;
    esac
  done
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    lines+=("$line")
  done
  [ ${#lines[@]} -gt 0 ] || return 1
  [ -n "$height" ] || height="$(pnix_ui_height)"
  if [ "$multi" -eq 1 ]; then
    hint="$(pnix_msg msg.ui_pick_multi_hint)"
  fi
  gum_header="$header"
  if [ -n "$instruction" ]; then
    if [ -n "$hint" ] && [ -n "$gum_header" ]; then
      gum_header="${instruction}"$'\n'"${hint}"$'\n'"${gum_header}"
    elif [ -n "$hint" ]; then
      gum_header="${instruction}"$'\n'"${hint}"
    elif [ -n "$gum_header" ]; then
      gum_header="${instruction}"$'\n'"${gum_header}"
    else
      gum_header="$instruction"
    fi
  elif [ -n "$hint" ]; then
    if [ -n "$gum_header" ]; then
      gum_header="${hint}"$'\n'"${gum_header}"
    else
      gum_header="$hint"
    fi
  fi
  if [ "$plain" -eq 0 ] && [ "$tool" = "gum" ] && [ "${PNIX_NO_PROMPT:-0}" != "1" ]; then
    if out="$(_pnix_ui_gum_choose "$multi" "$gum_header" "$height" "${lines[@]}")"; then
      printf '%s\n' "$out"
      return 0
    else
      rc=$?
    fi
    [ "$rc" -eq 130 ] && return 1
  fi
  if [ "$plain" -eq 0 ] && [ "${PNIX_NO_PROMPT:-0}" != "1" ] \
    && { { [ "$tool" = "auto" ] && pnix_ui_use_tool_capture fzf; } \
      || { [ "$tool" != "auto" ] && pnix_ui_tool fzf > /dev/null; }; }; then
    fzf="$(pnix_ui_tool fzf)" || return 1
    args=(--height "$height" --layout=reverse --border "--color=$PNIX_UI_FZF_COLOR")
    args+=(--bind "${PNIX_UI_KEY_CONFIRM}:accept" --bind "${PNIX_UI_KEY_CANCEL}:abort")
    args+=(--bind 'shift-up:preview-up' --bind 'shift-down:preview-down'
      --bind 'shift-page-up:preview-page-up' --bind 'shift-page-down:preview-page-down')
    # Terminals often keep Shift+arrows for scrollback; these always reach fzf.
    args+=(--bind 'ctrl-u:preview-half-page-up' --bind 'ctrl-d:preview-half-page-down'
      --bind 'alt-up:preview-up' --bind 'alt-down:preview-down')
    if [ "$multi" -eq 1 ]; then
      args+=(--multi --marker='✓ ' --pointer='▶'
        --bind "${PNIX_UI_KEY_TOGGLE}:toggle+down"
        --bind "${PNIX_UI_KEY_SELECT_ALL//+/-}:select-all")
    fi
    fzf_header="$header"
    if [ -n "$instruction" ]; then
      if [ -n "$fzf_header" ]; then
        fzf_header="${instruction}"$'\n'"${fzf_header}"
      else
        fzf_header="$instruction"
      fi
    fi
    [ -n "$prompt" ] && args+=(--prompt "$prompt > ")
    [ -n "$fzf_header" ] && args+=(--header "$fzf_header")
    [ -n "$hint" ] && args+=(--border-label "$hint")
    [ -n "$query" ] && args+=(--query "$query")
    [ -n "$delimiter" ] && args+=(--delimiter "$delimiter")
    [ -n "$with_nth" ] && args+=(--with-nth "$with_nth")
    [ -n "$preview" ] && args+=(--preview "$preview" --preview-window 'right:60%:wrap' --preview-label "$(pnix_msg msg.ui_pick_preview_scroll)")
    if out="$(printf '%s\n' "${lines[@]}" | "$fzf" "${args[@]}")"; then
      rc=0
    else
      rc=$?
    fi
    [ "$rc" -eq 0 ] || return 1
    [ -n "$out" ] || return 1
    printf '%s\n' "$out"
    return 0
  fi
  if [ "$plain" -eq 0 ] && [ "$tool" = "fzf" ] && [ "${PNIX_NO_PROMPT:-0}" != "1" ]; then
    if out="$(_pnix_ui_gum_choose "$multi" "$gum_header" "$height" "${lines[@]}")"; then
      printf '%s\n' "$out"
      return 0
    else
      rc=$?
    fi
    [ "$rc" -eq 130 ] && return 1
  fi
  [ "$multi" -eq 1 ] && menu_args+=(--multi)
  [ -n "$header" ] && menu_args+=(--header "$header")
  [ -n "$height" ] && menu_args+=(--height "$height")
  [ "$plain" -eq 1 ] && menu_args+=(--plain)
  pnix_ui_menu "${menu_args[@]}" -- "${lines[@]}"
}

pnix_ui_menu() {
  local multi=0 header="" height="" plain=0 tool=gum
  local line i item answer mode fzf out rc
  local -a lines=() args=() tokens=() picked=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --multi)
        multi=1
        shift
        ;;
      --header)
        header="${2:-}"
        shift 2
        ;;
      --height)
        height="${2:-}"
        shift 2
        ;;
      --plain)
        plain=1
        shift
        ;;
      --tool)
        tool="${2:-gum}"
        shift 2
        ;;
      --)
        shift
        break
        ;;
      *) break ;;
    esac
  done
  if [ "$#" -gt 0 ]; then
    lines=("$@")
  else
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      lines+=("$line")
    done
  fi
  [ ${#lines[@]} -gt 0 ] || return 1
  mode="$(pnix_ui_mode)"
  [ "$mode" = "fzf" ] && tool=fzf
  if [ "$plain" -eq 0 ] && [ "${PNIX_NO_PROMPT:-0}" != "1" ] && [ "$mode" != "plain" ]; then
    if [ "$tool" != "fzf" ]; then
      if out="$(_pnix_ui_gum_choose "$multi" "$header" "$height" "${lines[@]}")"; then
        printf '%s\n' "$out"
        return 0
      else
        rc=$?
      fi
      [ "$rc" -eq 130 ] && return 1
    fi
    if fzf="$(pnix_ui_tool fzf)"; then
      args=(--height "${height:-$(pnix_ui_height)}" --layout=reverse --border "--color=$PNIX_UI_FZF_COLOR")
      [ "$multi" -eq 1 ] && args+=(--multi --marker='✓ ' --pointer='▶')
      [ -n "$header" ] && args+=(--header "$header")
      if out="$(printf '%s\n' "${lines[@]}" | "$fzf" "${args[@]}")"; then
        [ -n "$out" ] || return 1
        printf '%s\n' "$out"
        return 0
      fi
      return 1
    fi
  fi
  i=1
  for item in "${lines[@]}"; do
    printf '  %2d) %s\n' "$i" "$item" >&2
    i=$((i + 1))
  done
  printf '> ' >&2
  if ! IFS= read -r answer; then
    if [ -r /dev/tty ]; then
      IFS= read -r answer < /dev/tty || return 1
    else
      return 1
    fi
  fi
  [ -n "$answer" ] || return 1
  answer="${answer//,/ }"
  if [ "$multi" -eq 0 ]; then
    case "$answer" in
      *[[:space:]]*) return 1 ;;
    esac
  fi
  read -r -a tokens <<< "$answer"
  for item in "${tokens[@]}"; do
    case "$item" in
      '' | *[!0-9]*) return 1 ;;
    esac
    if [ "$item" -lt 1 ] || [ "$item" -gt ${#lines[@]} ]; then
      return 1
    fi
    picked+=("${lines[$((item - 1))]}")
  done
  [ ${#picked[@]} -gt 0 ] || return 1
  printf '%s\n' "${picked[@]}"
}

pnix_ui_ask() {
  local prompt="" placeholder="" default="" password=0 plain=0 answer="" gum
  local -a args=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --prompt)
        prompt="${2:-}"
        shift 2
        ;;
      --placeholder)
        placeholder="${2:-}"
        shift 2
        ;;
      --default)
        default="${2:-}"
        shift 2
        ;;
      --password)
        password=1
        shift
        ;;
      --plain)
        plain=1
        shift
        ;;
      --tool)
        tool="${2:-auto}"
        shift 2
        ;;
      --)
        shift
        break
        ;;
      *) break ;;
    esac
  done
  if [ "${PNIX_NO_PROMPT:-0}" = "1" ]; then
    [ -n "$default" ] || return 1
    printf '%s\n' "$default"
    return 0
  fi
  if [ "$plain" -eq 0 ] && pnix_ui_use_tool_capture gum; then
    gum="$(pnix_ui_tool gum)" || return 1
    args=(input)
    [ -n "$prompt" ] && args+=(--prompt "$prompt > ")
    [ -n "$placeholder" ] && args+=(--placeholder "$placeholder")
    [ -n "$default" ] && args+=(--value "$default")
    [ "$password" -eq 1 ] && args+=(--password)
    answer="$("$gum" "${args[@]}")" || return 1
    [ -n "$answer" ] || answer="$default"
    [ -n "$answer" ] || return 1
    printf '%s\n' "$answer"
    return 0
  fi
  [ -n "$prompt" ] && printf '[?] %s: ' "$prompt" >&2
  IFS= read -r answer || return 1
  [ -n "$answer" ] || answer="$default"
  [ -n "$answer" ] || return 1
  printf '%s\n' "$answer"
}

pnix_ui_confirm() {
  local prompt="" default="no" affirmative="" negative="" plain=0 answer suffix gum
  local -a args=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --prompt)
        prompt="${2:-}"
        shift 2
        ;;
      --default)
        default="${2:-no}"
        shift 2
        ;;
      --affirmative)
        affirmative="${2:-}"
        shift 2
        ;;
      --negative)
        negative="${2:-}"
        shift 2
        ;;
      --plain)
        plain=1
        shift
        ;;
      --tool)
        tool="${2:-auto}"
        shift 2
        ;;
      --)
        shift
        break
        ;;
      *)
        prompt="$1"
        shift
        ;;
    esac
  done
  case "$default" in
    yes | no) ;;
    *) default="no" ;;
  esac
  if [ "${PNIX_NO_PROMPT:-0}" = "1" ]; then
    [ "$default" = "yes" ]
    return
  fi
  if [ "$plain" -eq 0 ] && pnix_ui_use_tool_capture gum; then
    gum="$(pnix_ui_tool gum)" || return 1
    args=(confirm)
    [ "$default" = "yes" ] && args+=(--default)
    [ -n "$affirmative" ] && args+=(--affirmative "$affirmative")
    [ -n "$negative" ] && args+=(--negative "$negative")
    args+=("$prompt")
    if "$gum" "${args[@]}"; then
      return 0
    fi
    return 1
  fi
  if [ "$default" = "yes" ]; then
    suffix="[Y/n]"
  else
    suffix="[y/N]"
  fi
  printf '[?] %s %s ' "$prompt" "$suffix" >&2
  IFS= read -r answer || answer=""
  case "$answer" in
    y | Y | yes | YES) return 0 ;;
    n | N | no | NO) return 1 ;;
    *) [ "$default" = "yes" ] ;;
  esac
}

pnix_ui_run() {
  local title="" log="" tail=20 plain=0 gum rc=0 keep=0
  local -a cmd=() args=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --title)
        title="${2:-}"
        shift 2
        ;;
      --log)
        log="${2:-}"
        shift 2
        ;;
      --tail)
        tail="${2:-20}"
        shift 2
        ;;
      --plain)
        plain=1
        shift
        ;;
      --tool)
        tool="${2:-auto}"
        shift 2
        ;;
      --)
        shift
        cmd=("$@")
        break
        ;;
      *)
        cmd=("$@")
        break
        ;;
    esac
  done
  [ ${#cmd[@]} -gt 0 ] || return 1
  # gum spin keeps reading stdin while the child runs. Commands that need the
  # terminal (sudo/doas password prompts) must run directly, otherwise the
  # prompt is hidden and keystrokes are swallowed.
  case "${cmd[0]:-}" in
    elevate) plain=1 ;;
  esac
  case "$tail" in
    '' | *[!0-9]*) tail=20 ;;
  esac
  if [ "$plain" -eq 1 ] || ! pnix_ui_use_tool gum; then
    "${cmd[@]}"
    return $?
  fi
  gum="$(pnix_ui_tool gum)" || return 1
  if [ -z "$log" ]; then
    if ! log="$(mktemp "${TMPDIR:-/tmp}/pnix-ui-run-XXXXXX.log" 2> /dev/null)"; then
      "${cmd[@]}"
      return $?
    fi
  else
    keep=1
  fi
  args=(spin --spinner dot)
  [ -n "$title" ] && args+=(--title "$title")
  args+=(-- bash -c 'set -Eeuo pipefail; log="$1"; shift; . "${PNIX_ROOT}/utils/common.sh"; "$@" >"$log" 2>&1' _ "$log" "${cmd[@]}")
  if "$gum" "${args[@]}"; then
    rc=0
  else
    rc=$?
  fi
  if [ "$rc" -eq 0 ]; then
    [ "$keep" -eq 1 ] || rm -f "$log"
    return 0
  fi
  log_err_t msg.ui_run_failed "$rc" >&2 || true
  if [ -r "$log" ]; then
    tail -n "$tail" "$log" >&2 || true
  fi
  log_err_t msg.ui_log_path "$log" >&2 || true
  return "$rc"
}

pnix_ui_spin() {
  local title="" log="" tail="" plain=0
  local -a args=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --log)
        log="${2:-}"
        shift 2
        ;;
      --tail)
        tail="${2:-}"
        shift 2
        ;;
      --plain)
        plain=1
        shift
        ;;
      --)
        shift
        break
        ;;
      *)
        [ -n "$title" ] || title="$1"
        shift
        ;;
    esac
  done
  [ "$#" -gt 0 ] || return 1
  [ -n "$title" ] && args+=(--title "$title")
  [ -n "$log" ] && args+=(--log "$log")
  [ -n "$tail" ] && args+=(--tail "$tail")
  [ "$plain" -eq 1 ] && args+=(--plain)
  args+=(-- "$@")
  pnix_ui_run "${args[@]}"
}

pnix_ui_flow_begin() {
  pnix_ui_banner "${1:-}" "${2:-}"
}

pnix_ui_flow_select() {
  pnix_ui_pick "$@"
}

pnix_ui_flow_action() {
  pnix_ui_menu "$@"
}

pnix_ui_flow_confirm() {
  pnix_ui_confirm "$@"
}

pnix_ui_flow_run() {
  pnix_ui_spin "$@"
}

pnix_ui_flow_done() {
  pnix_ui_ok "${1:-}"
}

pnix_ui_flow_fail() {
  pnix_ui_err "${1:-}"
}
