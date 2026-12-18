#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/help.sh - Help file resolution, display, and BATS backend test hook.

[ -n "${_PNIX_HELP_LOADED:-}" ] && return 0
_PNIX_HELP_LOADED=1

# Resolve the help language: PNIX_LANG env -> .pnix.local.config -> template -> en.
# No system LANG fallback: the checkout's config decides the interface language.
_pnix_help_lang() {
  local lang=""
  if [ -n "${PNIX_LANG:-}" ]; then
    lang="$PNIX_LANG"
  else
    lang="$(pnix_config_get PNIX_LANG || true)"
  fi
  # Normalize: strip encoding (after '.') and territory (after '_').
  lang="${lang%%.*}"
  lang="${lang%%_*}"
  if [ -z "$lang" ]; then
    lang="en"
  fi
  printf '%s\n' "$lang"
}

# Map a command or driver script name to its relative path under lang/<lang>/help/.
# Frontend commands (pnix-*) live at the top level; backend drivers (<backend>ix-*)
# live under drivers/<backend>/.
_pnix_help_rel() {
  local name="$1" backend
  name="${name%.sh}"
  case "$name" in
    pnix-*)
      printf '%s.help\n' "$name"
      ;;
    ?*ix-*)
      backend="${name%%ix-*}"
      printf 'drivers/%s/%s.help\n' "$backend" "$name"
      ;;
    *)
      printf '%s.help\n' "$name"
      ;;
  esac
}

# Resolve the help file for a command, honoring language fallback.
# A trailing ".sh" is stripped, so callers may pass "$(basename "$0")" directly.
# Usage: _pnix_help_file <script_name> [search_dir]
# When search_dir is empty, looks under ${PNIX_ROOT}/lang/<lang>/help/ with an
# English fallback. When search_dir is given (used by test fixtures), looks
# inside that directory for <name>.<lang>.help then <name>.en.help.
# Prints the file path and returns 0, or returns 1 when no file exists.
_pnix_help_file() {
  local name="$1" dir="${2:-}" lang rel root candidate
  local -a candidates=()
  name="${name%.sh}"
  lang="$(_pnix_help_lang)"

  if [ -n "$dir" ]; then
    candidates+=("${dir}/${name}.${lang}.help")
    if [ "$lang" != "en" ]; then
      candidates+=("${dir}/${name}.en.help")
    fi
  else
    root="${PNIX_ROOT:-}"
    if [ -z "$root" ]; then
      root="$(_pnix_msg_root)"
    fi
    rel="$(_pnix_help_rel "$name")"
    if [ "$lang" != "en" ]; then
      candidates+=("${root}/lang/${lang}/help/${rel}")
    fi
    candidates+=("${root}/lang/en/help/${rel}")
  fi

  for candidate in "${candidates[@]}"; do
    if [ -f "$candidate" ]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done

  return 1
}

# Test hook: when running under BATS, record which backend driver was invoked.
# Usage: pnix_mark_backend_called <driver_name>
pnix_mark_backend_called() {
  if [ -n "${BATS_TEST_TMPDIR:-}" ]; then
    printf '%s\n' "$1" > "${BATS_TEST_TMPDIR}/backend-called"
  fi
}

# Extract whitespace- or comma-separated help targets from static
# "# PNIX_EXTRA_HELP: <name>..." comment lines in a file without executing it.
_pnix_help_extra_from_file() {
  local file="$1"
  [ -f "$file" ] || return 0
  awk '
    /^[[:space:]]*#[[:space:]]*PNIX_EXTRA_HELP:[[:space:]]*/ {
      sub(/^[[:space:]]*#[[:space:]]*PNIX_EXTRA_HELP:[[:space:]]*/, "")
      gsub(/[,;]/, " ")
      for (i = 1; i <= NF; i++) {
        if ($i != "") {
          print $i
        }
      }
    }
  ' "$file"
}

# Resolve static "# PNIX_EXTRA_HELP:" targets for a command or driver.
# Prefers the driver script (.sh) over the canonical en help file.
# Usage: _pnix_help_extra <script_name> [search_dir]
_pnix_help_extra() {
  local name="$1" dir="${2:-}" backend root rel candidate extra
  local -a sources=()
  name="${name%.sh}"

  if [ -n "$dir" ]; then
    sources+=("${dir}/${name}.sh")
    sources+=("${dir}/${name}.en.help")
  else
    root="${PNIX_ROOT:-}"
    if [ -z "$root" ]; then
      root="$(_pnix_msg_root)"
    fi
    case "$name" in
      ?*ix-*)
        backend="${name%%ix-*}"
        sources+=("${root}/drivers/${backend}/${name}.sh")
        ;;
    esac
    rel="$(_pnix_help_rel "$name")"
    sources+=("${root}/lang/en/help/${rel}")
  fi

  for candidate in "${sources[@]}"; do
    [ -f "$candidate" ] || continue
    extra="$(_pnix_help_extra_from_file "$candidate")"
    if [ -n "$extra" ]; then
      printf '%s\n' "$extra"
      return 0
    fi
  done

  return 0
}

# Show help for a pnix command, concatenating pnix, backend, and any static
# "# PNIX_EXTRA_HELP:" sub-backend help files (deduplicated, cycle-safe).
# Usage: show_help <script_name> [search_dir] [backend_script_name]
#   script_name         e.g. "pnix-install"
#   search_dir          optional fixture directory holding <name>.<lang>.help
#                       (empty uses ${PNIX_ROOT}/lang/<lang>/help/)
#   backend_script_name e.g. "xbpsix-install" (optional)
# Returns 0 on success, 1 if no help file could be found.
show_help() {
  local name="$1" search_dir="${2:-}" backend_name="${3:-}"
  local candidate base_name base_backend item extra
  local idx=0
  local -a help_files=()
  local -a queue=()
  local -A seen=()

  base_name="${name%.sh}"
  queue+=("$base_name")
  seen["$base_name"]=1

  if [ -n "$backend_name" ]; then
    base_backend="${backend_name%.sh}"
    if [ -z "${seen[$base_backend]+x}" ]; then
      queue+=("$base_backend")
      seen["$base_backend"]=1
    fi
  fi

  while [ "$idx" -lt "${#queue[@]}" ]; do
    item="${queue[$idx]}"
    idx=$((idx + 1))

    if candidate="$(_pnix_help_file "$item" "$search_dir")"; then
      help_files+=("$candidate")
    fi

    while IFS= read -r extra; do
      [ -n "$extra" ] || continue
      extra="${extra%.sh}"
      if [ -z "${seen[$extra]+x}" ]; then
        seen["$extra"]=1
        queue+=("$extra")
      fi
    done < <(_pnix_help_extra "$item" "$search_dir")
  done

  if [ "${#help_files[@]}" -eq 0 ]; then
    log_err_t msg.no_help_file_found_for "${name}" >&2
    return 1
  fi

  if pnix_ui_markdown "${help_files[@]}"; then
    return 0
  fi

  cat "${help_files[@]}"
}
