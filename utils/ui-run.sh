#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/ui-run.sh - Log files, log pager, plain runner, live tail, and the
# command runner behind pnix_ui_run/pnix_ui_spin.

# Log directory: PNIX_LOG_DIR, else XDG state, falling back to /tmp/pnix-<uid>.
# Usage: pnix_log_dir
# Prints the writable directory, creating it when needed.
pnix_log_dir() {
  local dir="" fallback
  if [ -n "${PNIX_LOG_DIR:-}" ]; then
    dir="$PNIX_LOG_DIR"
  elif [ -n "${XDG_STATE_HOME:-}" ]; then
    dir="${XDG_STATE_HOME%/}/pnix/logs"
  elif [ -n "${HOME:-}" ]; then
    dir="${HOME}/.local/state/pnix/logs"
  fi
  if [ -n "$dir" ] && mkdir -p "$dir" 2> /dev/null && [ -w "$dir" ]; then
    printf '%s\n' "$dir"
    return 0
  fi
  fallback="/tmp/pnix-$(id -u)/logs"
  mkdir -p "$fallback" 2> /dev/null || return 1
  chmod 700 "/tmp/pnix-$(id -u)" "$fallback" 2> /dev/null || true
  printf '%s\n' "$fallback"
}

# Delete the oldest regular *.log files beyond the keep limit.
# Usage: pnix_log_prune [dir] [keep]
# keep defaults to PNIX_LOG_KEEP (30); 0 disables pruning. Symlinks such as
# latest.log are never counted or removed.
pnix_log_prune() {
  local dir="${1:-}" keep="${2:-${PNIX_LOG_KEEP:-30}}" file stamp
  local -a files=() sorted=()
  [ -n "$dir" ] || dir="$(pnix_log_dir)" || return 1
  case "$keep" in
    '' | *[!0-9]*) keep=30 ;;
  esac
  [ "$keep" -gt 0 ] || return 0
  [ -d "$dir" ] || return 0
  while IFS= read -r -d '' file; do
    files+=("$file")
  done < <(find "$dir" -maxdepth 1 -type f -name '*.log' -print0 2> /dev/null)
  [ "${#files[@]}" -gt "$keep" ] || return 0
  while IFS= read -r file; do
    sorted+=("$file")
  done < <(
    for file in "${files[@]}"; do
      stamp="$(stat -c '%Y' "$file" 2> /dev/null || printf '0')"
      printf '%s\t%s\n' "$stamp" "$file"
    done | sort -t $'\t' -k1,1n | cut -f2-
  )
  local remove_count=$((${#sorted[@]} - keep)) i
  for ((i = 0; i < remove_count; i++)); do
    rm -f -- "${sorted[i]}"
  done
}

# Create a fresh log file and point latest.log at it.
# Usage: pnix_log_init <op> [target]
# Prints the new log path. Names become <YYYYMMDD-HHMMSS>-<op>[-<target>].log
# with every character outside [A-Za-z0-9._-] replaced by an underscore.
pnix_log_init() {
  local op="${1:-run}" target="${2:-}" dir stamp base safe_op safe_target log suffix=0
  dir="$(pnix_log_dir)" || return 1
  pnix_log_prune "$dir" || true
  safe_op="$(printf '%s' "$op" | tr -c 'A-Za-z0-9._-' '_')"
  safe_target="$(printf '%s' "$target" | tr -c 'A-Za-z0-9._-' '_')"
  stamp="$(date +%Y%m%d-%H%M%S)"
  base="${stamp}-${safe_op}"
  [ -n "$safe_target" ] && base="${base}-${safe_target}"
  log="${dir}/${base}.log"
  while [ -e "$log" ]; do
    suffix=$((suffix + 1))
    log="${dir}/${base}-${suffix}.log"
  done
  : > "$log" || return 1
  chmod 600 "$log" 2> /dev/null || true
  ln -sfn "$(basename "$log")" "${dir}/latest.log" 2> /dev/null || true
  printf '%s\n' "$log"
}

# Strip carriage-return redraws and non-SGR control sequences from stdin.
# Usage: pnix_log_sanitize [--keep-sgr]
# Each line keeps only the text after its last carriage return. With
# --keep-sgr colour escapes survive and a reset is appended to the stream.
pnix_log_sanitize() {
  local keep=0
  [ "${1:-}" = "--keep-sgr" ] && keep=1
  awk -v keep="$keep" '
    BEGIN {
      esc = sprintf("%c", 27)
      bel = sprintf("%c", 7)
      cr = sprintf("%c", 13)
      emitted = 0
    }
    {
      line = $0
      cut = 0
      for (i = 1; i <= length(line); i++) {
        if (substr(line, i, 1) == cr) cut = i
      }
      if (cut > 0) line = substr(line, cut + 1)
      out = ""
      i = 1
      while (i <= length(line)) {
        ch = substr(line, i, 1)
        if (ch == esc) {
          nxt = substr(line, i + 1, 1)
          if (nxt == "[") {
            j = i + 2
            params = ""
            while (j <= length(line)) {
              p = substr(line, j, 1)
              if (p ~ /[0-9;?<=>]/) {
                params = params p
                j++
              } else {
                break
              }
            }
            final = substr(line, j, 1)
            if (final == "m" && keep) {
              out = out esc "[" params "m"
              emitted = 1
            }
            i = (final == "" ? length(line) + 1 : j + 1)
            continue
          }
          if (nxt == "]") {
            j = i + 2
            while (j <= length(line)) {
              p = substr(line, j, 1)
              if (p == bel) {
                j++
                break
              }
              if (p == esc && substr(line, j + 1, 1) == "\\") {
                j += 2
                break
              }
              j++
            }
            i = j
            continue
          }
          if (nxt ~ /[()#%]/) {
            i += 3
            continue
          }
          i += 2
          continue
        }
        out = out ch
        i++
      }
      print out
    }
    END {
      if (keep && emitted) printf "%s[0m", esc
    }
  '
}

# Show a log file in gum pager when interactive, otherwise cat it.
# Usage: pnix_ui_pager <file>
# Content always passes through pnix_log_sanitize first.
pnix_ui_pager() {
  local file="${1:-}" gum
  [ -n "$file" ] && [ -r "$file" ] || return 1
  if pnix_ui_use_tool gum && gum="$(pnix_ui_tool gum)"; then
    pnix_log_sanitize --keep-sgr < "$file" | "$gum" pager --soft-wrap --show-line-numbers
    return $?
  fi
  pnix_log_sanitize < "$file"
}

# Run a command directly on the TTY, framed by a title and a status line.
# Usage: pnix_ui_run_plain [--title <title>] [--] <cmd...>
# stdin, stdout, stderr and the exit code stay untouched so sudo/doas and
# interactive prompts keep working.
pnix_ui_run_plain() {
  local title="" rc=0
  local -a cmd=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --title)
        title="${2:-}"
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
  [ -n "$title" ] && printf '\n── %s ──\n' "$title"
  "${cmd[@]}"
  rc=$?
  if [ "$rc" -eq 0 ]; then
    log_info_t msg.ui_plain_ok "${title:-${cmd[0]}}" || true
  else
    log_err_t msg.ui_plain_err "$rc" "${title:-${cmd[0]}}" || true
  fi
  return "$rc"
}

# Run a command with NO_COLOR and line-buffered output when stdbuf exists.
# Usage: _pnix_ui_run_exec <cmd...>
# Shell functions cannot go through stdbuf, so they run as-is.
_pnix_ui_run_exec() {
  export NO_COLOR=1
  if command -v stdbuf > /dev/null 2>&1 && ! declare -F "${1:-}" > /dev/null 2>&1; then
    stdbuf -oL -eL "$@"
    return $?
  fi
  "$@"
}

# Run a command under gum spin while a marker file signals completion.
# Usage: _pnix_ui_run_spin <gum> <title> <log> <cmd...>
_pnix_ui_run_spin() {
  local gum="$1" title="$2" log="$3" marker="" rc=0 spinner_pid=""
  local -a spin_args=()
  shift 3
  marker="$(mktemp "${TMPDIR:-/tmp}/pnix-ui-run-done-XXXXXX" 2> /dev/null || true)"
  if [ -n "$marker" ]; then
    rm -f "$marker"
    spin_args=(spin --spinner dot)
    [ -n "$title" ] && spin_args+=(--title "$title")
    spin_args+=(-- bash -c 'while [ ! -e "$1" ]; do sleep 0.1; done' _ "$marker")
    "$gum" "${spin_args[@]}" < /dev/null > /dev/null 2>&1 &
    spinner_pid=$!
  fi
  (_pnix_ui_run_exec "$@") > "$log" 2>&1 < /dev/null
  rc=$?
  if [ -n "$marker" ]; then
    : > "$marker"
    [ -n "$spinner_pid" ] && wait "$spinner_pid" 2> /dev/null || true
    rm -f "$marker"
  fi
  return "$rc"
}

# Redraw the live tail block and record how many lines it occupies.
# Usage: _pnix_ui_run_live_draw <title> <hint> <log> <tail> <frame> <rendered>
# Sets _PNIX_UI_LIVE_RENDERED for the caller.
_pnix_ui_run_live_draw() {
  local title="$1" hint="$2" log="$3" tail="$4" frame="$5" rendered="$6"
  local width="${COLUMNS:-80}" line
  local -a lines=()
  case "$width" in
    '' | *[!0-9]*) width=80 ;;
  esac
  mapfile -t lines < <(tail -n "$tail" "$log" 2> /dev/null | pnix_log_sanitize | cut -c "1-${width}")
  [ "$rendered" -gt 0 ] && printf '\033[%dA' "$rendered"
  printf '\r\033[J'
  printf '%s %s\n' "$frame" "$title"
  printf '%s\n' "$hint"
  for line in "${lines[@]}"; do
    printf '%s\n' "$line"
  done
  _PNIX_UI_LIVE_RENDERED=$((2 + ${#lines[@]}))
}

# Clear the live tail block so normal output can resume.
# Usage: _pnix_ui_run_live_clear <rendered>
_pnix_ui_run_live_clear() {
  local rendered="$1"
  [ "$rendered" -gt 0 ] && printf '\033[%dA' "$rendered"
  printf '\r\033[J'
}

# Restore the terminal and stop the child after Ctrl+C or SIGTERM.
_pnix_ui_run_live_abort() {
  [ -n "${_PNIX_UI_LIVE_PID:-}" ] && kill "$_PNIX_UI_LIVE_PID" 2> /dev/null || true
  printf '\033[?25h'
  [ -n "${_PNIX_UI_LIVE_STTY:-}" ] && stty "$_PNIX_UI_LIVE_STTY" 2> /dev/null || true
  [ -n "${_PNIX_UI_LIVE_RCFILE:-}" ] && rm -f "$_PNIX_UI_LIVE_RCFILE"
  trap - INT TERM
  exit 130
}

# Run a command in the background with a spinner and a 5-10 line live tail.
# Usage: _pnix_ui_run_live <gum> <title> <log> <tail> <cmd...>
# Ctrl+O opens the log in the pager and returns to the live view.
_pnix_ui_run_live() {
  local gum="$1" title="$2" log="$3" tail="$4"
  local rcfile="" pid="" rc=0 saved="" frame=0 rendered=0 key="" hint=""
  local -a frames=('|' '/' '-' "\\")
  shift 4
  rcfile="$(mktemp "${TMPDIR:-/tmp}/pnix-ui-run-rc-XXXXXX" 2> /dev/null || true)"
  if [ -z "$rcfile" ]; then
    _pnix_ui_run_spin "$gum" "$title" "$log" "$@"
    return $?
  fi
  hint="$(pnix_msg msg.ui_live_log_hint)"
  saved="$(stty -g 2> /dev/null || true)"
  _PNIX_UI_LIVE_PID=""
  _PNIX_UI_LIVE_STTY="$saved"
  _PNIX_UI_LIVE_RCFILE="$rcfile"
  trap '_pnix_ui_run_live_abort' INT TERM
  [ -n "$saved" ] && stty -echo 2> /dev/null || true
  printf '\033[?25l'
  (
    _pnix_ui_run_exec "$@"
    printf '%s\n' "$?" > "$rcfile"
  ) > "$log" 2>&1 < /dev/null &
  pid=$!
  _PNIX_UI_LIVE_PID="$pid"
  while [ ! -s "$rcfile" ]; do
    _pnix_ui_run_live_draw "$title" "$hint" "$log" "$tail" "${frames[$frame]}" "$rendered"
    rendered="$_PNIX_UI_LIVE_RENDERED"
    frame=$(((frame + 1) % 4))
    key=""
    IFS= read -rsn1 -t 0.15 key || true
    if [ "$key" = $'\017' ]; then
      _pnix_ui_run_live_clear "$rendered"
      rendered=0
      printf '\033[?25h'
      [ -n "$saved" ] && stty "$saved" 2> /dev/null || true
      pnix_ui_pager "$log" || true
      saved="$(stty -g 2> /dev/null || true)"
      _PNIX_UI_LIVE_STTY="$saved"
      [ -n "$saved" ] && stty -echo 2> /dev/null || true
      printf '\033[?25l'
    fi
  done
  wait "$pid" 2> /dev/null || true
  rc="$(cat "$rcfile" 2> /dev/null || printf '1')"
  case "$rc" in
    '' | *[!0-9]*) rc=1 ;;
  esac
  _pnix_ui_run_live_clear "$rendered"
  printf '\033[?25h'
  [ -n "$saved" ] && stty "$saved" 2> /dev/null || true
  rm -f "$rcfile"
  _PNIX_UI_LIVE_PID=""
  _PNIX_UI_LIVE_RCFILE=""
  trap - INT TERM
  return "$rc"
}
