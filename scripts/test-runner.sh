#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Route make test targets cleanly across core groups, core suites, and profiles.
set -Eeuo pipefail

PNIX_ROOT="${PNIX_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)}"
export PNIX_ROOT

TESTS_DIR="${PNIX_TESTS_DIR:-$PNIX_ROOT/tests}"
CORE_DIR="${TESTS_DIR}/core"
PROFILES_TEST_DIR="${TESTS_DIR}/profiles"
CORE_GROUPS=(lib lifecycle discovery overlay hooks ui lang)

BATS_BIN="${PNIX_BATS_BIN:-bats}"
DRY_RUN="${PNIX_TEST_RUNNER_DRY:-0}"

_resolve_profiles_root() {
  local cand data_home
  if [ -n "${PNIX_PROFILES_ROOT:-}" ]; then
    printf '%s\n' "$PNIX_PROFILES_ROOT"
    return 0
  fi
  data_home="${XDG_DATA_HOME:-}"
  if [ -z "$data_home" ] && [ -n "${HOME:-}" ]; then
    data_home="${HOME}/.local/share"
  fi
  for cand in \
    "$PNIX_ROOT" \
    "$PNIX_ROOT/pnix-profiles" \
    "$PNIX_ROOT/../pnix-profiles" \
    "${data_home:+${data_home}/pnix/pnix-profiles}"; do
    [ -n "$cand" ] || continue
    if [ -d "$cand/profiles" ] || [ -d "$cand/cached_profiles" ] || [ -d "$cand/templates" ]; then
      (cd "$cand" && pwd -P)
      return 0
    fi
  done
  printf '%s\n' "$PNIX_ROOT"
}

PROFILES_ROOT="$(_resolve_profiles_root)"
export PNIX_PROFILES_ROOT
LOCAL_PROFILES_ROOT="${PNIX_LOCAL_PROFILES_ROOT:-${XDG_CONFIG_HOME:-${HOME:-}/.config}/pnix/local}"

_print_core_help() {
  printf 'Available core groups: %s\n' "${CORE_GROUPS[*]}" >&2
  printf 'Run full core suite with: make test-cores\n' >&2
}

_list_tested_profiles() {
  local dir name found=()
  [ -d "$PROFILES_TEST_DIR" ] || return 0
  for dir in "$PROFILES_TEST_DIR"/*; do
    [ -d "$dir" ] || continue
    name="${dir##*/}"
    found+=("$name")
  done
  if [ "${#found[@]}" -gt 0 ]; then
    printf 'Profiles with BATS suites: %s\n' "${found[*]}" >&2
  fi
}

_run_cmd() {
  if [ "$DRY_RUN" = "1" ]; then
    printf 'DRY_RUN'
    printf ' %s' "$@"
    printf '\n'
    return 0
  fi
  "$@"
}

_run_bats() {
  local rc=0
  if [ "$DRY_RUN" = "1" ]; then
    printf 'DRY_RUN %s --tap' "$BATS_BIN"
    printf ' %s' "$@"
    printf '\n'
    return 0
  fi
  setsid "$BATS_BIN" --tap "$@" < /dev/null 2>&1 | awk '
    { print; fflush() }
    /^not ok/ { flag=1; err=1 }
    /^ok / { flag=0 }
    flag { summary = summary $0 "\n" }
    END {
      if (err) {
        print "\n========== SUMMARY ERRORS TEST =========="
        printf "%s", summary
        exit 1
      }
    }' || rc=$?
  return "$rc"
}

_resolve_core_target() {
  local target="$1" rel cand match
  local -a matches=()

  # Group directory always takes precedence over similarly named suite files
  # (e.g., "ui" resolves to tests/core/ui/ rather than test_ui.bats).
  if [ -d "$CORE_DIR/$target" ]; then
    printf '%s\n' "$CORE_DIR/$target"
    return 0
  fi

  rel="${target#tests/core/}"
  rel="${rel#core/}"
  for cand in \
    "$CORE_DIR/$rel" \
    "$CORE_DIR/${rel}.bats"; do
    if [ -f "$cand" ]; then
      printf '%s\n' "$cand"
      return 0
    fi
  done

  if [[ "$rel" == */* ]]; then
    local group="${rel%%/*}"
    local leaf="${rel#*/}"
    leaf="${leaf%.bats}"
    cand="$CORE_DIR/$group/test_${leaf}.bats"
    if [ -f "$cand" ]; then
      printf '%s\n' "$cand"
      return 0
    fi
  fi

  shopt -s nullglob
  for cand in \
    "$CORE_DIR"/*/"$target" \
    "$CORE_DIR"/*/"${target}.bats" \
    "$CORE_DIR"/*/"test_${target}.bats"; do
    [ -f "$cand" ] || continue
    matches+=("$cand")
  done
  shopt -u nullglob

  if [ "${#matches[@]}" -eq 0 ]; then
    return 1
  fi
  for match in "${matches[@]}"; do
    printf '%s\n' "$match"
  done
}

_profile_exists() {
  local name="$1" base sub cand had_ng=0
  local -a roots=("$PROFILES_ROOT" "$PROFILES_ROOT/local" "$LOCAL_PROFILES_ROOT")
  shopt -q nullglob && had_ng=1
  shopt -s nullglob
  for base in "${roots[@]}"; do
    [ -n "$base" ] || continue
    for sub in cached_profiles profiles; do
      for cand in \
        "$base/$sub/$name" \
        "$base/$sub/${name}.conf" \
        "$base/$sub"/*/"$name" \
        "$base/$sub"/*/"${name}.conf"; do
        if [ -e "$cand" ] || [ -L "$cand" ]; then
          [ "$had_ng" -eq 1 ] || shopt -u nullglob
          return 0
        fi
      done
    done
  done
  [ "$had_ng" -eq 1 ] || shopt -u nullglob
  return 1
}

cmd_cores() {
  if [ "$#" -gt 0 ]; then
    printf 'Error: test-cores does not take arguments (got: %s). Use: make test-core <target>\n' "$*" >&2
    _print_core_help
    return 1
  fi
  if [ ! -d "$CORE_DIR" ]; then
    printf 'Error: core tests directory not found: %s\n' "$CORE_DIR" >&2
    return 1
  fi
  _run_bats -r "$CORE_DIR"
}

cmd_core() {
  local target line
  local -a resolved=() seen=()
  local -A seen_map=()

  if [ "$#" -eq 0 ]; then
    printf 'Error: make test-core requires a group or suite name (e.g., make test-core ui or make test-core recover).\n' >&2
    _print_core_help
    return 1
  fi

  for target in "$@"; do
    local matched=0
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      matched=1
      if [ -z "${seen_map[$line]:-}" ]; then
        seen_map["$line"]=1
        seen+=("$line")
      fi
    done < <(_resolve_core_target "$target" || true)

    if [ "$matched" -eq 0 ]; then
      printf 'Error: unknown core test target: %s\n' "$target" >&2
      _print_core_help
      return 1
    fi
  done

  resolved=("${seen[@]}")
  _run_bats -r "${resolved[@]}"
}

cmd_profiles() {
  if [ "$#" -gt 0 ]; then
    printf 'Error: test-profiles does not take arguments (got: %s). Use: make test-profile <name>\n' "$*" >&2
    _list_tested_profiles
    return 1
  fi
  _run_cmd "$PNIX_ROOT/scripts/check-profiles.sh" "$PROFILES_ROOT"
  _run_cmd "$PNIX_ROOT/scripts/catalog-check.sh"
  if [ ! -d "$PROFILES_TEST_DIR" ]; then
    printf 'Error: profile tests directory not found: %s\n' "$PROFILES_TEST_DIR" >&2
    return 1
  fi
  _run_bats -r "$PROFILES_TEST_DIR"
}

cmd_profile() {
  local name file notice
  local -a suites=() notices=()

  if [ "$#" -eq 0 ]; then
    printf 'Error: make test-profile requires a profile name (e.g., make test-profile tmux).\n' >&2
    _list_tested_profiles
    printf 'Run full profile validation with: make test-profiles\n' >&2
    return 1
  fi

  for name in "$@"; do
    shopt -s nullglob
    local -a files=("$PROFILES_TEST_DIR/$name"/*.bats)
    shopt -u nullglob
    if [ "${#files[@]}" -gt 0 ]; then
      for file in "${files[@]}"; do
        suites+=("$file")
      done
    elif _profile_exists "$name"; then
      notices+=("[INFO] No BATS suite yet for profile '$name'; running static profile check only.")
    else
      printf 'Error: unknown profile "%s" (not found in %s or %s).\n' \
        "$name" "$PROFILES_TEST_DIR" "$PROFILES_ROOT" >&2
      _list_tested_profiles
      printf 'Run full profile validation with: make test-profiles\n' >&2
      return 1
    fi
  done

  _run_cmd "$PNIX_ROOT/scripts/check-profiles.sh" "$PROFILES_ROOT"

  for notice in "${notices[@]}"; do
    printf '%s\n' "$notice"
  done

  if [ "${#suites[@]}" -gt 0 ]; then
    _run_bats "${suites[@]}"
  fi
}

cmd_all() {
  if [ "$#" -gt 0 ]; then
    printf 'Error: tests does not take arguments (got: %s).\n' "$*" >&2
    return 1
  fi
  cmd_cores
  cmd_profiles
}

usage() {
  cat << 'EOF'
Usage: scripts/test-runner.sh [-n|--dry-run] <command> [args...]

Commands:
  all                 Run core suite first, then profile static checks & profile suites
  cores               Run all tests/core/ suites
  core <target...>    Run a core group (lib, lifecycle, discovery, overlay, hooks, ui, lang)
                      or a single suite (e.g., recover, test_ui, test_recover.bats)
  profiles            Run check-profiles.sh, catalog-check.sh, and all tests/profiles/ suites
  profile <name...>   Run check-profiles.sh and BATS suite for specific profile(s)
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    -n | --dry-run)
      DRY_RUN=1
      shift
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      break
      ;;
  esac
done

cmd="${1:-}"
if [ -z "$cmd" ]; then
  usage >&2
  exit 1
fi
shift

case "$cmd" in
  all) cmd_all "$@" ;;
  cores) cmd_cores "$@" ;;
  core) cmd_core "$@" ;;
  profiles) cmd_profiles "$@" ;;
  profile) cmd_profile "$@" ;;
  *)
    printf 'Error: unknown test-runner command: %s\n' "$cmd" >&2
    usage >&2
    exit 1
    ;;
esac
