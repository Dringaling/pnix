#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/cli.sh - Shared CLI argument and interactivity helpers for frontends.

# Return 0 when interactive prompts are allowed on the current run.
# Honors PNIX_NO_PROMPT=1 (always non-interactive) and PNIX_ASSUME_TTY=1
# (forces interactive mode in tests).
pnix_is_interactive() {
  if [ "${PNIX_NO_PROMPT:-0}" = "1" ]; then
    return 1
  fi
  if [ "${PNIX_ASSUME_TTY:-0}" = "1" ]; then
    return 0
  fi
  [ -t 0 ]
}

# Resolve precedence between yes-flags and --assume-no.
# --assume-no always wins; when both are enabled, emit the standard warning
# and clear the yes variable (preserving 0/1 vs false/true conventions).
# Usage: pnix_cli_resolve_yes_no <yes_var_name> <no_var_name_or_value>
pnix_cli_resolve_yes_no() {
  local yes_name="${1:-}" no_arg="${2:-}" yes_val no_val
  local yes_on=0 no_on=0
  [ -n "$yes_name" ] && [ -n "$no_arg" ] || return 1
  yes_val="${!yes_name:-0}"
  case "$no_arg" in
    0 | 1 | true | false) no_val="$no_arg" ;;
    *) no_val="${!no_arg:-0}" ;;
  esac
  case "$yes_val" in
    1 | true) yes_on=1 ;;
  esac
  case "$no_val" in
    1 | true) no_on=1 ;;
  esac
  if [ "$yes_on" -eq 1 ] && [ "$no_on" -eq 1 ]; then
    log_warn_t msg.y_yes_assume_yes_no_confirm
  fi
  if [ "$no_on" -eq 1 ]; then
    case "$yes_val" in
      true | false) printf -v "$yes_name" '%s' "false" ;;
      *) printf -v "$yes_name" '%s' "0" ;;
    esac
  fi
}

# Collect package names from positional arguments, a comma/newline-separated
# string (--packages), and/or a file (--from-file, stripping # comments and
# surrounding whitespace) into the named array variable.
# Usage: pnix_cli_collect_packages <out_array_name> <csv_packages> <from_file> [positional...]
pnix_cli_collect_packages() {
  local out_name="${1:-}" csv_packages="${2:-}" from_file="${3:-}"
  shift 3 || return 1
  local -n _pnix_pkgs_out="$out_name"
  local pkg
  _pnix_pkgs_out=()
  if [ "$#" -gt 0 ]; then
    _pnix_pkgs_out+=("$@")
  fi
  if [ -n "$csv_packages" ]; then
    while IFS= read -r pkg || [ -n "$pkg" ]; do
      pkg="${pkg#"${pkg%%[![:space:]]*}"}"
      pkg="${pkg%"${pkg##*[![:space:]]}"}"
      [ -n "$pkg" ] && _pnix_pkgs_out+=("$pkg")
    done < <(printf '%s\n' "$csv_packages" | tr ',' '\n')
  fi
  if [ -n "$from_file" ]; then
    if [ ! -f "$from_file" ]; then
      log_err_t msg.profile_bad_file "$from_file"
      return 1
    fi
    while IFS= read -r pkg || [ -n "$pkg" ]; do
      pkg="${pkg%%#*}"
      pkg="${pkg#"${pkg%%[![:space:]]*}"}"
      pkg="${pkg%"${pkg##*[![:space:]]}"}"
      [ -n "$pkg" ] && _pnix_pkgs_out+=("$pkg")
    done < "$from_file"
  fi
  return 0
}

# Parse --token <HEX> or --token=<HEX> and validate the token value.
# Usage: pnix_cli_parse_token <out_var> <shift_var> <needs_msg> <bad_msg> <arg1> [arg2]
pnix_cli_parse_token() {
  local out_name="${1:-}" shift_name="${2:-}" needs_msg="${3:-}" bad_msg="${4:-}"
  local arg1="${5:-}" arg2="${6:-}" val="" shift_n=1
  case "$arg1" in
    --token)
      if [ "$#" -lt 6 ]; then
        log_err_t "$needs_msg"
        return 1
      fi
      val="$arg2"
      shift_n=2
      ;;
    --token=*)
      val="${arg1#--token=}"
      ;;
    *)
      return 1
      ;;
  esac
  if ! pnix_token_is_valid "$val"; then
    log_err_t "$bad_msg" "$val"
    return 1
  fi
  printf -v "$out_name" '%s' "$val"
  printf -v "$shift_name" '%s' "$shift_n"
}

# Ensure a value-taking CLI option has a following argument (empty string allowed).
# Usage: pnix_cli_require_arg "$@"
pnix_cli_require_arg() {
  [ "$#" -ge 2 ] || {
    log_err_t msg.list_missing_value "${1:-}"
    exit 1
  }
}
