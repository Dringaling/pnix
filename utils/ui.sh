#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0

_pnix_ui_dir="${BASH_SOURCE[0]%/*}"
[ "$_pnix_ui_dir" = "${BASH_SOURCE[0]}" ] && _pnix_ui_dir="."
[ -f "${_pnix_ui_dir}/gum-theme.sh" ] && . "${_pnix_ui_dir}/gum-theme.sh"
# shellcheck source=ui-run.sh
[ -f "${_pnix_ui_dir}/ui-run.sh" ] && . "${_pnix_ui_dir}/ui-run.sh"
unset _pnix_ui_dir

PNIX_UI_KEY_TOGGLE="tab"
PNIX_UI_KEY_SELECT_ALL="ctrl+a"
PNIX_UI_KEY_CONFIRM="enter"
PNIX_UI_KEY_CANCEL="esc"

pnix_ui_tool() {
  local tool="${1:-}" var candidate arch
  case "$tool" in
    gum) var="PNIX_GUM_BIN" ;;
    fzf) var="PNIX_FZF_BIN" ;;
    *) return 1 ;;
  esac
  candidate="${!var:-}"
  if [ -n "$candidate" ] && [ -x "$candidate" ]; then
    printf '%s\n' "$candidate"
    return 0
  fi
  [ -n "${PNIX_ROOT:-}" ] || return 1
  arch="$(uname -m 2> /dev/null || true)"
  for candidate in \
    ${arch:+"${PNIX_ROOT}/vendor/${tool}/${arch}/${tool}"} \
    "${PNIX_ROOT}/vendor/${tool}/${tool}"; do
    [ -f "$candidate" ] || continue
    [ -x "$candidate" ] || chmod +x "$candidate" 2> /dev/null || true
    if [ -x "$candidate" ]; then
      export "$var=$candidate"
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

pnix_ui_mode() {
  pnix_setting PNIX_UI auto
}

_pnix_ui_enabled() {
  local capture="${1:-0}" mode
  [ "${PNIX_NO_PROMPT:-0}" = "1" ] && return 1
  mode="$(pnix_ui_mode)"
  [ "$mode" = "plain" ] && return 1
  case "$mode" in
    gum | fzf) return 0 ;;
  esac
  [ "${PNIX_ASSUME_TTY:-0}" = "1" ] && return 0
  if [ "$capture" -eq 1 ]; then
    [ -t 0 ] || [ -t 2 ]
  else
    [ -t 0 ] && [ -t 1 ]
  fi
}

pnix_ui_enabled() { _pnix_ui_enabled 0; }

# Interactive check for widgets/commands whose stdout is intentionally captured
# in command substitution (e.g. var="$(...)"), so fd 1 is a pipe while fd 0 or
# fd 2 stays attached to the terminal.
pnix_ui_capture_enabled() { _pnix_ui_enabled 1; }

_pnix_ui_use_tool() {
  local capture="${1:-0}" tool="${2:-}" mode
  [ "${PNIX_NO_PROMPT:-0}" = "1" ] && return 1
  mode="$(pnix_ui_mode)"
  [ "$mode" = "plain" ] && return 1
  case "$mode" in
    gum) [ "$tool" = "gum" ] || return 1 ;;
    fzf) [ "$tool" = "fzf" ] || return 1 ;;
    auto) _pnix_ui_enabled "$capture" || return 1 ;;
  esac
  pnix_ui_tool "$tool" > /dev/null
}

pnix_ui_use_tool() { _pnix_ui_use_tool 0 "${1:-}"; }

# Same as pnix_ui_use_tool, but allows stdout (and stdin for piped pickers) to
# be non-TTY as long as stdin or stderr is connected to the terminal.
pnix_ui_use_tool_capture() { _pnix_ui_use_tool 1 "${1:-}"; }

_pnix_ui_term_dim() {
  local dim="${1:-lines}" fallback="${2:-24}" val="" size=""
  val="$(tput "$dim" 2> /dev/null || true)"
  if [ -z "$val" ]; then
    size="$(stty size 2> /dev/null < /dev/tty || true)"
    if [ "$dim" = "lines" ]; then
      val="${size%% *}"
    else
      val="${size#* }"
    fi
  fi
  case "$val" in
    '' | *[!0-9]*) val="$fallback" ;;
  esac
  printf '%s\n' "$val"
}

# Terminal line limit used to decide when markdown needs the pager.
# Usage: _pnix_ui_markdown_line_limit
# Prints PNIX_UI_MARKDOWN_LINES when set, otherwise the terminal height,
# falling back to 24 rows when neither is available.
_pnix_ui_markdown_line_limit() {
  local lines="${PNIX_UI_MARKDOWN_LINES:-}"

  if [ -n "$lines" ]; then
    case "$lines" in
      '' | *[!0-9]*) lines=24 ;;
    esac
    printf '%s\n' "$lines"
    return 0
  fi
  _pnix_ui_term_dim lines 24
}

# Content width used when wrapping markdown.
# Usage: _pnix_ui_markdown_width
# Prints PNIX_UI_MARKDOWN_WIDTH when set, otherwise the terminal width minus
# the gum indent and pager gutter, falling back to 68 columns.
_pnix_ui_markdown_width() {
  local cols="${PNIX_UI_MARKDOWN_WIDTH:-}" width

  if [ -n "$cols" ]; then
    case "$cols" in
      '' | *[!0-9]*) cols=68 ;;
    esac
    printf '%s\n' "$cols"
    return 0
  fi

  cols="$(_pnix_ui_term_dim cols 80)"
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
        lines="$(_pnix_ui_term_dim lines 24)"
      else
        case "$lines" in
          *[!0-9]*) lines=24 ;;
        esac
      fi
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

_pnix_ui_join_lines() {
  local out="" part
  for part in "$@"; do
    [ -n "$part" ] || continue
    if [ -n "$out" ]; then
      out="${out}"$'\n'"${part}"
    else
      out="$part"
    fi
  done
  printf '%s' "$out"
}

# Runs _pnix_ui_gum_choose; returns 0 on selection (printed), 1 on cancel (130),
# or 2 when gum is unavailable / failed so the caller can fall back.
_pnix_ui_run_gum_choose() {
  local out rc=0
  if out="$(_pnix_ui_gum_choose "$@")"; then
    printf '%s\n' "$out"
    return 0
  else
    rc=$?
  fi
  [ "$rc" -eq 130 ] && return 1
  return 2
}

_pnix_ui_run_fzf() {
  local fzf="$1" out
  shift
  out="$("$fzf" "$@")" || return 1
  [ -n "$out" ] || return 1
  printf '%s\n' "$out"
}

pnix_ui_fzf_list_width() {
  local has_preview="${1:-1}" cols="${COLUMNS:-}" width
  case "$cols" in
    '' | *[!0-9]*) cols="$(_pnix_ui_term_dim cols 100)" ;;
  esac
  if [ "$has_preview" -eq 1 ]; then
    # Preview pane uses right:60%, leaving 40% for the list minus border/pointer.
    width=$((cols * 40 / 100 - 8))
  else
    width=$((cols - 8))
  fi
  [ "$width" -ge 24 ] || width=24
  printf '%s\n' "$width"
}

pnix_ui_pick() {
  local multi=0 prompt="" query="" preview="" delimiter="" with_nth="" header="" height="" plain=0 tool=auto
  local instruction="" hint="" fzf_header="" header_lines="" reload_cmd=""
  local line fzf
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
      --header-lines)
        header_lines="${2:-}"
        shift 2
        ;;
      --reload-cmd)
        reload_cmd="${2:-}"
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
  if [ "$plain" -eq 0 ] && [ "${PNIX_NO_PROMPT:-0}" != "1" ] && [ "$(pnix_ui_mode)" != "plain" ]; then
    if { [ "$tool" = "auto" ] && pnix_ui_use_tool_capture fzf; } \
      || { [ "$tool" = "fzf" ] && pnix_ui_tool fzf > /dev/null; }; then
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
      fzf_header="$(_pnix_ui_join_lines "$instruction" "$header")"
      [ -n "$prompt" ] && args+=(--prompt "$prompt > ")
      [ -n "$fzf_header" ] && args+=(--header "$fzf_header")
      [ -n "$hint" ] && args+=(--border-label "$hint")
      [ -n "$query" ] && args+=(--query "$query")
      [ -n "$delimiter" ] && args+=(--delimiter "$delimiter")
      [ -n "$with_nth" ] && args+=(--with-nth "$with_nth")
      [ -n "$header_lines" ] && args+=(--header-lines "$header_lines")
      [ -n "$reload_cmd" ] && args+=(--disabled --bind "change:reload:${reload_cmd}")
      [ -n "$preview" ] && args+=(--preview "$preview" --preview-window 'right:60%:wrap' --preview-label "$(pnix_msg msg.ui_pick_preview_scroll)")
      printf '%s\n' "${lines[@]}" | _pnix_ui_run_fzf "$fzf" "${args[@]}"
      return $?
    fi
  fi
  [ "$multi" -eq 1 ] && menu_args+=(--multi)
  [ -n "$header" ] && menu_args+=(--header "$header")
  [ -n "$height" ] && menu_args+=(--height "$height")
  pnix_ui_menu --plain "${menu_args[@]}" -- "${lines[@]}"
}

pnix_ui_menu() {
  local multi=0 header="" height="" plain=0 with_desc=0
  local line i item answer fzf selected=""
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
      --with-desc)
        with_desc=1
        shift
        ;;
      --tool)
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
  if [ "$plain" -eq 0 ] && pnix_ui_capture_enabled && pnix_ui_use_tool_capture fzf; then
    fzf="$(pnix_ui_tool fzf)" || return 1
    if [ -z "$height" ]; then
      height="$(pnix_ui_height)"
      case "$height" in
        '~'*) ;;
        *) height="~${height}" ;;
      esac
    fi
    args=(--height "$height" --layout=reverse --border "--color=$PNIX_UI_FZF_COLOR")
    args+=(--bind "${PNIX_UI_KEY_CONFIRM}:accept" --bind "${PNIX_UI_KEY_CANCEL}:abort")
    [ "$multi" -eq 1 ] && args+=(--multi --marker='✓ ' --pointer='▶')
    [ -n "$header" ] && args+=(--header "$header")
    if [ "$with_desc" -eq 1 ]; then
      args+=(
        --delimiter=$'\t'
        --with-nth=1
        --nth=1
        '--preview=printf "%s\n" {2}'
        '--preview-window=right:50%:wrap,<80(down:4:wrap)'
      )
    fi
    selected="$(printf '%s\n' "${lines[@]}" | _pnix_ui_run_fzf "$fzf" "${args[@]}")" || return 1
    [ -n "$selected" ] || return 1
    if [ "$with_desc" -eq 1 ]; then
      while IFS= read -r item; do
        [ -n "$item" ] || continue
        printf '%s\n' "${item%%$'\t'*}"
      done <<< "$selected"
    else
      printf '%s\n' "$selected"
    fi
    return 0
  fi
  [ -n "$header" ] && printf '\n==> %s\n' "$header" >&2
  i=1
  for item in "${lines[@]}"; do
    if [ "$with_desc" -eq 1 ] && [[ "$item" == *$'\t'* ]]; then
      printf '  %2d) %s — %s\n' "$i" "${item%%$'\t'*}" "${item#*$'\t'}" >&2
    else
      printf '  %2d) %s\n' "$i" "$item" >&2
    fi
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
    line="${lines[$((item - 1))]}"
    [ "$with_desc" -eq 1 ] && line="${line%%$'\t'*}"
    picked+=("$line")
  done
  [ ${#picked[@]} -gt 0 ] || return 1
  printf '%s\n' "${picked[@]}"
}

pnix_ui_ask() {
  local prompt="" default="" plain=0 answer="" gum rc=0
  local -a args=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --prompt)
        prompt="${2:-}"
        shift 2
        ;;
      --default)
        default="${2:-}"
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
    [ -n "$default" ] && args+=(--value "$default")
    rc=0
    answer="$("$gum" "${args[@]}")" || rc=$?
    if [ "$rc" -ne 0 ]; then
      [ "$rc" -eq 130 ] && return 130
      return 1
    fi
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
  local prompt="" default="no" plain=0 answer suffix gum rc=0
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
      --plain)
        plain=1
        shift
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
    if [ "$default" = "yes" ]; then
      args+=(--default)
    else
      args+=(--default=false)
    fi
    args+=("$prompt")
    rc=0
    "$gum" "${args[@]}" || rc=$?
    [ "$rc" -eq 0 ] && return 0
    [ "$rc" -eq 130 ] && return 130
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
  local title="" op="" target="" log="" tail=20 plain=0 gum rc=0 keep=0 interactive=0 live_tail=8
  local -a cmd=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --title)
        title="${2:-}"
        shift 2
        ;;
      --op)
        op="${2:-}"
        shift 2
        ;;
      --target)
        target="${2:-}"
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
  if [ "$plain" -eq 1 ] || ! pnix_ui_use_tool gum || ! gum="$(pnix_ui_tool gum)"; then
    pnix_ui_run_plain --title "$title" -- "${cmd[@]}"
    return $?
  fi
  if [ -n "$log" ]; then
    keep=1
  elif [ -n "$op" ]; then
    if log="$(pnix_log_init "$op" "$target")"; then
      keep=1
    else
      pnix_ui_run_plain --title "$title" -- "${cmd[@]}"
      return $?
    fi
  elif ! log="$(mktemp "${TMPDIR:-/tmp}/pnix-ui-run-XXXXXX.log" 2> /dev/null)"; then
    pnix_ui_run_plain --title "$title" -- "${cmd[@]}"
    return $?
  fi
  if [ "$keep" -eq 1 ]; then
    log_info_t msg.ui_log_file "$log" || true
  fi
  if [ "${PNIX_NO_PROMPT:-0}" != "1" ] \
    && { [ "${PNIX_ASSUME_TTY:-0}" = "1" ] || { [ -t 0 ] && [ -t 1 ]; }; }; then
    interactive=1
  fi
  if [ "$interactive" -eq 1 ] && [ -t 0 ] && [ -t 1 ] && command -v tput > /dev/null 2>&1; then
    live_tail="${PNIX_UI_TAIL_LINES:-8}"
    case "$live_tail" in
      '' | *[!0-9]*) live_tail=8 ;;
    esac
    [ "$live_tail" -gt 0 ] || live_tail=8
    _pnix_ui_run_live "$gum" "$title" "$log" "$live_tail" "${cmd[@]}"
    rc=$?
  else
    _pnix_ui_run_spin "$gum" "$title" "$log" "${cmd[@]}"
    rc=$?
  fi
  if [ "$rc" -eq 0 ]; then
    [ "$keep" -eq 1 ] || rm -f "$log"
    return 0
  fi
  if [ "$rc" -eq 130 ]; then
    [ "$keep" -eq 1 ] || rm -f "$log"
    return 130
  fi
  log_err_t msg.ui_run_failed "$rc" >&2 || true
  if [ -r "$log" ]; then
    tail -n "$tail" "$log" | pnix_log_sanitize >&2 || true
  fi
  log_err_t msg.ui_log_path "$log" >&2 || true
  if [ "$interactive" -eq 1 ] \
    && pnix_ui_confirm --default yes --prompt "$(pnix_msg msg.ui_open_log_pager)"; then
    pnix_ui_pager "$log" || true
  fi
  return "$rc"
}

pnix_ui_spin() {
  local title=""
  local -a args=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --log | --tail)
        args+=("$1" "${2:-}")
        shift 2
        ;;
      --plain)
        args+=("$1")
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
  pnix_ui_run "${args[@]}" -- "$@"
}
