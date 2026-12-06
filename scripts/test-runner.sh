#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Route make test targets cleanly across core groups, drivers, and distro profiles.
set -Eeuo pipefail

PNIX_ROOT="${PNIX_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)}"
export PNIX_ROOT

# shellcheck source=../utils/msg.sh
. "$PNIX_ROOT/utils/msg.sh"
# shellcheck source=../utils/detect.sh
. "$PNIX_ROOT/utils/detect.sh"

TESTS_DIR="${PNIX_TESTS_DIR:-$PNIX_ROOT/tests}"
CORE_DIR="${TESTS_DIR}/core"
DRIVERS_DIR="${TESTS_DIR}/drivers"
PROFILES_TEST_DIR="${TESTS_DIR}/profiles"
CORE_GROUPS=(lib lifecycle discovery overlay hooks ui lang)
VALID_DRIVERS=(xbps apt pacman)
SUPPORTED_DISTROS=(void debian ubuntu mint linuxmint antix arch artix)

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

_print_driver_help() {
  printf 'Available drivers: %s\n' "${VALID_DRIVERS[*]}" >&2
  printf 'Run all drivers with: make test-drivers all\n' >&2
}

_list_tested_distros() {
  local dir found=()
  [ -d "$PROFILES_TEST_DIR" ] || return 0
  for dir in "$PROFILES_TEST_DIR"/*; do
    [ -d "$dir" ] || continue
    found+=("${dir##*/}")
  done
  if [ "${#found[@]}" -gt 0 ]; then
    printf 'Distros with BATS suites: %s\n' "${found[*]}" >&2
  fi
}

_list_tested_profiles() {
  local ddir pdir found=()
  [ -d "$PROFILES_TEST_DIR" ] || return 0
  for ddir in "$PROFILES_TEST_DIR"/*; do
    [ -d "$ddir" ] || continue
    for pdir in "$ddir"/*; do
      [ -d "$pdir" ] || continue
      found+=("${ddir##*/}/${pdir##*/}")
    done
  done
  if [ "${#found[@]}" -gt 0 ]; then
    printf 'Profiles with BATS suites: %s\n' "${found[*]}" >&2
  fi
}

_detect_host_env() {
  local kind="$1"
  PNIX_DISTRO=""
  PNIX_BACKEND=""
  if ! pnix_detect_env > /dev/null 2>&1; then
    if [ "$kind" = "driver" ]; then
      printf 'Error: could not detect host backend (set PNIX_FORCE_BACKEND=<xbps|apt|pacman>, DRIVER=<backend>, or run make test-drivers all).\n' >&2
    else
      printf 'Error: could not detect host distro (set PNIX_FORCE_DISTRO=<distro>, DISTRO=<distro>, or run make test-profiles all).\n' >&2
    fi
    return 1
  fi
  if [ "$kind" = "driver" ]; then
    printf '%s\n' "$PNIX_BACKEND"
  else
    printf '%s\n' "$PNIX_DISTRO"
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

  # Group directory takes precedence over similarly named suites (e.g., ui vs test_ui.bats).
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

_is_valid_driver() {
  local name="$1" d
  for d in "${VALID_DRIVERS[@]}"; do
    [ "$d" = "$name" ] && return 0
  done
  return 1
}

_distro_has_profiles_data() {
  local distro="$1" base had_ng=0
  local -a roots=("$PROFILES_ROOT" "$PROFILES_ROOT/local" "$LOCAL_PROFILES_ROOT")
  [ -f "$PROFILES_ROOT/catalog/${distro}-catalog.tsv" ] && return 0
  shopt -q nullglob && had_ng=1
  shopt -s nullglob
  for base in "${roots[@]}"; do
    [ -n "$base" ] || continue
    local -a hits=("$base/cached_profiles/$distro"/* "$base/profiles/$distro"/*)
    if [ "${#hits[@]}" -gt 0 ]; then
      [ "$had_ng" -eq 1 ] || shopt -u nullglob
      return 0
    fi
  done
  [ "$had_ng" -eq 1 ] || shopt -u nullglob
  return 1
}

_is_supported_distro() {
  local distro="$1"
  [ -n "$distro" ] || return 1
  case "$distro" in
    */* | *..*) return 1 ;;
  esac
  [ -d "$PROFILES_TEST_DIR/$distro" ] && return 0
  [ -d "$PROFILES_ROOT/templates/$distro" ] && return 0
  _distro_has_profiles_data "$distro" && return 0
  _pnix_backend_for_distro "$distro" > /dev/null 2>&1
}

_distro_has_bats() {
  local distro="$1" had_ng=0
  [ -d "$PROFILES_TEST_DIR/$distro" ] || return 1
  shopt -q nullglob && had_ng=1
  shopt -s nullglob
  local -a files=("$PROFILES_TEST_DIR/$distro"/*/*.bats "$PROFILES_TEST_DIR/$distro"/*.bats)
  [ "$had_ng" -eq 1 ] || shopt -u nullglob
  [ "${#files[@]}" -gt 0 ]
}

_profile_exists_in_distro() {
  local distro="$1" name="$2" base sub cand
  local -a roots=("$PROFILES_ROOT" "$PROFILES_ROOT/local" "$LOCAL_PROFILES_ROOT")
  for base in "${roots[@]}"; do
    [ -n "$base" ] || continue
    for sub in cached_profiles profiles; do
      for cand in \
        "$base/$sub/$distro/$name" \
        "$base/$sub/$distro/${name}.conf"; do
        if [ -e "$cand" ] || [ -L "$cand" ]; then
          return 0
        fi
      done
    done
  done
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

_resolve_driver_targets() {
  local -a raw=()
  local tok d
  local -A seen_drv_map=()

  if [ "$#" -gt 0 ]; then
    raw=("$@")
  elif [ "${ALL:-0}" = "1" ]; then
    raw=("all")
  elif [ -n "${DRIVER:-}" ]; then
    read -r -a raw <<< "$DRIVER"
  else
    raw=("$(_detect_host_env driver)") || return 1
  fi

  for tok in "${raw[@]}"; do
    if [ "$tok" = "all" ]; then
      for d in "${VALID_DRIVERS[@]}"; do
        if [ -z "${seen_drv_map[$d]:-}" ]; then
          seen_drv_map["$d"]=1
          printf '%s\n' "$d"
        fi
      done
    elif _is_valid_driver "$tok"; then
      if [ -z "${seen_drv_map[$tok]:-}" ]; then
        seen_drv_map["$tok"]=1
        printf '%s\n' "$tok"
      fi
    else
      printf 'Error: unknown driver "%s".\n' "$tok" >&2
      _print_driver_help
      return 1
    fi
  done
}

cmd_drivers() {
  local drv resolved_out
  local -a dirs=()
  resolved_out="$(_resolve_driver_targets "$@")" || return 1
  while IFS= read -r drv; do
    [ -n "$drv" ] || continue
    if [ ! -d "$DRIVERS_DIR/$drv" ]; then
      printf 'Error: driver test directory not found: %s\n' "$DRIVERS_DIR/$drv" >&2
      return 1
    fi
    dirs+=("$DRIVERS_DIR/$drv")
  done <<< "$resolved_out"

  [ "${#dirs[@]}" -gt 0 ] || return 1
  _run_bats -r "${dirs[@]}"
}

cmd_driver() {
  local tok
  local -a raw=()
  if [ "$#" -gt 0 ]; then
    raw=("$@")
  elif [ -n "${DRIVER:-}" ]; then
    read -r -a raw <<< "$DRIVER"
  else
    printf 'Error: make test-driver requires a backend name (e.g., make test-driver xbps).\n' >&2
    _print_driver_help
    return 1
  fi

  for tok in "${raw[@]}"; do
    if [ "$tok" = "all" ] || ! _is_valid_driver "$tok"; then
      printf 'Error: unknown or non-specific driver "%s" for test-driver (use make test-drivers all for all backends).\n' "$tok" >&2
      _print_driver_help
      return 1
    fi
  done
  cmd_drivers "${raw[@]}"
}

_resolve_distro_targets() {
  local -a raw=()
  local tok
  local -A seen_distro_map=()

  if [ "$#" -gt 0 ]; then
    raw=("$@")
  elif [ "${ALL:-0}" = "1" ]; then
    raw=("all")
  elif [ -n "${DISTRO:-}" ]; then
    read -r -a raw <<< "$DISTRO"
  else
    raw=("$(_detect_host_env distro)") || return 1
  fi

  for tok in "${raw[@]}"; do
    if [ "$tok" = "all" ]; then
      printf 'all\n'
      return 0
    fi
    if ! _is_supported_distro "$tok"; then
      printf 'Error: unknown distro "%s".\n' "$tok" >&2
      _list_tested_distros
      printf 'Supported distros: %s\n' "${SUPPORTED_DISTROS[*]}" >&2
      printf 'Run full profile validation with: make test-profiles all\n' >&2
      return 1
    fi
    if [ -z "${seen_distro_map[$tok]:-}" ]; then
      seen_distro_map["$tok"]=1
      printf '%s\n' "$tok"
    fi
  done
}

cmd_profiles() {
  local d resolved_out
  local -a targets=() bats_dirs=()

  resolved_out="$(_resolve_distro_targets "$@")" || return 1
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    targets+=("$d")
  done <<< "$resolved_out"

  [ "${#targets[@]}" -gt 0 ] || return 1

  if [ "${targets[0]:-}" = "all" ]; then
    _run_cmd "$PNIX_ROOT/scripts/check-profiles.sh" "$PROFILES_ROOT"
    _run_cmd "$PNIX_ROOT/scripts/catalog-check.sh"
    if [ ! -d "$PROFILES_TEST_DIR" ]; then
      printf 'Error: profile tests directory not found: %s\n' "$PROFILES_TEST_DIR" >&2
      return 1
    fi
    _run_bats -r "$PROFILES_TEST_DIR"
    return 0
  fi

  for d in "${targets[@]}"; do
    local has_data=0 has_bats=0
    _distro_has_profiles_data "$d" && has_data=1
    _distro_has_bats "$d" && has_bats=1

    if [ "$has_data" -eq 1 ]; then
      _run_cmd "$PNIX_ROOT/scripts/check-profiles.sh" --distro "$d" "$PROFILES_ROOT"
      _run_cmd "$PNIX_ROOT/scripts/catalog-check.sh" --distro "$d"
    fi

    if [ "$has_bats" -eq 1 ]; then
      bats_dirs+=("$PROFILES_TEST_DIR/$d")
    elif [ "$has_data" -eq 1 ]; then
      printf '[INFO] No BATS suite yet for distro '\''%s'\''; static checks completed.\n' "$d"
    else
      printf '[INFO] No profiles or BATS suites yet for distro '\''%s'\'' (run '\''make test-profiles all'\'' to run all distros).\n' "$d"
    fi
  done

  if [ "${#bats_dirs[@]}" -gt 0 ]; then
    _run_bats -r "${bats_dirs[@]}"
  fi
}

_suggest_other_distro_profile() {
  local name="$1" skip_distro="$2" ddir
  local -a alt=()
  [ -d "$PROFILES_TEST_DIR" ] || return 0
  for ddir in "$PROFILES_TEST_DIR"/*; do
    [ -d "$ddir" ] || continue
    local d="${ddir##*/}"
    [ "$d" = "$skip_distro" ] && continue
    [ -d "$ddir/$name" ] && alt+=("$d/$name")
  done
  if [ "${#alt[@]}" -gt 0 ]; then
    printf 'Hint: found suite under: %s\n' "${alt[*]}" >&2
  fi
}

cmd_profile() {
  local arg distro name file notice default_distro=""
  local -a suites=() notices=() distros_to_check=()
  local -A checked_distro=()

  if [ "$#" -eq 0 ]; then
    printf 'Error: make test-profile requires a profile name (e.g., make test-profile tmux or make test-profile void/tmux).\n' >&2
    _list_tested_profiles
    printf 'Run distro profile suite with: make test-profiles\n' >&2
    return 1
  fi

  for arg in "$@"; do
    if [[ "$arg" == */* ]]; then
      distro="${arg%%/*}"
      name="${arg#*/}"
      if [ -z "$distro" ] || [ -z "$name" ] || [[ "$name" == */* ]]; then
        printf 'Error: invalid profile spec "%s" (expected [<distro>/]<profile>).\n' "$arg" >&2
        return 1
      fi
      if ! _is_supported_distro "$distro"; then
        printf 'Error: unknown distro "%s" in "%s".\n' "$distro" "$arg" >&2
        _list_tested_distros
        return 1
      fi
    else
      if [ -z "$default_distro" ]; then
        if [ -n "${DISTRO:-}" ]; then
          default_distro="$DISTRO"
        else
          default_distro="$(_detect_host_env distro)" || return 1
        fi
        if ! _is_supported_distro "$default_distro"; then
          printf 'Error: unknown distro "%s".\n' "$default_distro" >&2
          return 1
        fi
      fi
      distro="$default_distro"
      name="$arg"
    fi

    shopt -s nullglob
    local -a files=("$PROFILES_TEST_DIR/$distro/$name"/*.bats)
    shopt -u nullglob
    if [ "${#files[@]}" -gt 0 ]; then
      for file in "${files[@]}"; do
        suites+=("$file")
      done
    elif _profile_exists_in_distro "$distro" "$name"; then
      notices+=("[INFO] No BATS suite yet for profile '$distro/$name'; running static profile check only.")
    else
      printf 'Error: unknown profile "%s" for distro "%s" (not found under %s/%s or %s).\n' \
        "$name" "$distro" "$PROFILES_TEST_DIR" "$distro" "$PROFILES_ROOT" >&2
      _suggest_other_distro_profile "$name" "$distro"
      _list_tested_profiles
      printf 'Run full profile validation with: make test-profiles all\n' >&2
      return 1
    fi

    if [ -z "${checked_distro[$distro]:-}" ]; then
      checked_distro["$distro"]=1
      distros_to_check+=("$distro")
    fi
  done

  for distro in "${distros_to_check[@]}"; do
    _run_cmd "$PNIX_ROOT/scripts/check-profiles.sh" --distro "$distro" "$PROFILES_ROOT"
  done

  for notice in "${notices[@]}"; do
    printf '%s\n' "$notice"
  done

  if [ "${#suites[@]}" -gt 0 ]; then
    _run_bats "${suites[@]}"
  fi
}

cmd_host() {
  if [ "$#" -gt 0 ]; then
    printf 'Error: test-host does not take arguments (got: %s).\n' "$*" >&2
    return 1
  fi
  cmd_cores
  ALL=0 DRIVER="" cmd_drivers
  ALL=0 DISTRO="" cmd_profiles
}

cmd_all() {
  if [ "$#" -gt 0 ]; then
    printf 'Error: tests does not take arguments (got: %s).\n' "$*" >&2
    return 1
  fi
  cmd_cores
  cmd_drivers all
  cmd_profiles all
}

usage() {
  cat << 'EOF'
Usage: scripts/test-runner.sh [-n|--dry-run] <command> [args...]

Commands:
  all                          Run core suite, all drivers (xbps, apt, pacman), and all profiles
  host                         Run core suite, detected host driver, and detected host distro profiles
  cores                        Run all tests/core/ suites
  core <target...>             Run a core group (lib, lifecycle, discovery, overlay, hooks, ui, lang)
                               or a single suite (e.g., recover, test_ui, test_recover.bats)
  drivers [backend...|all]     Run host driver by default, all drivers (all/ALL=1), or named driver(s)
  driver <backend...>          Run specific driver test suite(s) (xbps, apt, pacman)
  profiles [distro...|all]     Run host distro static checks + BATS by default, all (all/ALL=1), or named distro(s)
  profile [<distro>/]<name...> Run static check + BATS for profile(s) in current or explicit distro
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
  host) cmd_host "$@" ;;
  cores) cmd_cores "$@" ;;
  core) cmd_core "$@" ;;
  drivers) cmd_drivers "$@" ;;
  driver) cmd_driver "$@" ;;
  profiles) cmd_profiles "$@" ;;
  profile) cmd_profile "$@" ;;
  *)
    printf 'Error: unknown test-runner command: %s\n' "$cmd" >&2
    usage >&2
    exit 1
    ;;
esac
