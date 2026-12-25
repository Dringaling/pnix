#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# scripts/vm-test.sh - Opt-in E2E test wrapper bridging Makefile to pnix-vm (single & multi-worker).
set -Eeuo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" > /dev/null 2>&1 && pwd)"
PNIX_ROOT="${PNIX_ROOT:-$(cd -P "${SCRIPT_DIR}/.." > /dev/null 2>&1 && pwd)}"

PNIX_VM="${PNIX_VM:-pnix-vm}"
VM_SLOT="${VM:-pnix-void-t1}"
DISTRO_PREFIX="${PNIX_DISTRO:-void}"
PROFILE="${PROFILE:-}"
PROFILES_RAW="${PROFILES:-}"
PHASE="${PHASE:-install}"
SKIP_REMOVE="${SKIP_REMOVE:-0}"
NO_RESET="${NO_RESET:-0}"
STOP="${STOP:-0}"
TRANSFER="${TRANSFER:-ssh}"
RELEASE_MODE=0
JOBS="${JOBS:-1}"
VM_LOG_ROOT="${PNIX_VM_LOG_ROOT:-${XDG_DATA_HOME:-${HOME}/.local/share}/pnix-vm-data/logs}"
VM_LOCK_DIR="${PNIX_VM_LOCK_DIR:-${XDG_DATA_HOME:-${HOME}/.local/share}/pnix-vm-data/state/locks}"

usage() {
  cat << 'EOF'
Usage: scripts/vm-test.sh [options]

Opt-in E2E test runner delegating VM lifecycle to pnix-vm (Modules 213-215).

Options:
  --vm <slot>           VM slot name (default: pnix-void-t1; slots t1..t10 -> .10..19)
  --profile <name>      Profile name to test (optional for smoke test)
  --profiles <a,b,...>  Comma-separated list of profiles for batch / multi-worker runs
  --phase <p>           install | remove | full (default: install)
  --skip-remove         Skip remove phase even when --phase full is requested
  --no-reset            Reuse running VM state without resetting overlay
  --stop                Stop VM after run finishes (auto-enabled when --jobs >= 2)
  --transfer <mode>     ssh | http (default: ssh)
  --release             Package working tree/git archive as tarball via HTTP transfer
  --jobs <N>            Parallel worker count (1..10, default: 1; recommended <= 3)
  -h, --help            Show this help
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help)
      usage
      exit 0
      ;;
    --vm)
      VM_SLOT="${2:?--vm requires a value}"
      shift 2
      ;;
    --profile)
      PROFILE="${2:?--profile requires a value}"
      shift 2
      ;;
    --profiles)
      PROFILES_RAW="${2:?--profiles requires a value}"
      shift 2
      ;;
    --phase)
      PHASE="${2:?--phase requires a value}"
      shift 2
      ;;
    --skip-remove)
      SKIP_REMOVE=1
      shift
      ;;
    --no-reset)
      NO_RESET=1
      shift
      ;;
    --stop)
      STOP=1
      shift
      ;;
    --transfer)
      TRANSFER="${2:?--transfer requires a value}"
      shift 2
      ;;
    --release)
      RELEASE_MODE=1
      TRANSFER="http"
      shift
      ;;
    --jobs)
      JOBS="${2:?--jobs requires a value}"
      shift 2
      ;;
    *)
      echo "error: unknown option: $1" >&2
      exit 2
      ;;
  esac
done

case "$PHASE" in
  install | remove | full) ;;
  *)
    echo "error: invalid --phase '$PHASE' (expected install|remove|full)" >&2
    exit 2
    ;;
esac

case "$TRANSFER" in
  ssh | http) ;;
  *)
    echo "error: invalid --transfer '$TRANSFER' (expected ssh|http)" >&2
    exit 2
    ;;
esac

if ! [[ "$JOBS" =~ ^[0-9]+$ ]] || [ "$JOBS" -lt 1 ] || [ "$JOBS" -gt 10 ]; then
  echo "error: invalid --jobs '$JOBS' (expected integer 1..10 for slots 192.168.122.10..19)" >&2
  exit 2
fi

if [ "$JOBS" -gt 3 ]; then
  echo "warn: --jobs $JOBS exceeds recommended 2-3 workers on USB SSD box; I/O contention may occur" >&2
fi

if [ "$JOBS" -ge 2 ]; then
  STOP=1
fi

if [ "$SKIP_REMOVE" = "1" ] && [ "$PHASE" = "full" ]; then
  PHASE="install"
fi

# Validate VM slot maps into static IP range 192.168.122.10..19 (t1..t10).
validate_slot() {
  local slot="$1" num
  if [[ "$slot" =~ ^pnix-[a-z0-9-]+-t([0-9]+)$ ]]; then
    num="${BASH_REMATCH[1]}"
    if [ "$num" -ge 1 ] && [ "$num" -le 10 ]; then
      return 0
    fi
  fi
  echo "error: invalid VM slot '$slot' (expected pnix-<distro>-t1..t10 for 192.168.122.10..19)" >&2
  return 1
}

validate_slot "$VM_SLOT" || exit 1

resolve_pnix_vm() {
  if [[ "$PNIX_VM" == */* ]]; then
    [ -x "$PNIX_VM" ] && {
      printf '%s\n' "$PNIX_VM"
      return 0
    }
  elif command -v "$PNIX_VM" > /dev/null 2>&1; then
    command -v "$PNIX_VM"
    return 0
  fi
  echo "error: '$PNIX_VM' not found. Install local profile 'pnix-vm-lab' or set PNIX_VM=/path/to/pnix-vm." >&2
  return 1
}

VM_BIN="$(resolve_pnix_vm)" || exit 1

TMP_WORK="$(mktemp -d "${TMPDIR:-/tmp}/pnix-vm-test.XXXXXX")"
# shellcheck disable=SC2329
cleanup() {
  rm -rf -- "$TMP_WORK"
}
trap cleanup EXIT INT TERM

GIT_COMMIT="$(git -C "$PNIX_ROOT" rev-parse --short HEAD 2> /dev/null || echo unknown)"
GIT_DIRTY="0"
if [ -n "$(git -C "$PNIX_ROOT" status --porcelain 2> /dev/null || true)" ]; then
  GIT_DIRTY="1"
fi

SOURCE_ARG="$PNIX_ROOT"
if [ "$RELEASE_MODE" -eq 1 ] || [ "$TRANSFER" = "http" ]; then
  TARBALL="${TMP_WORK}/pnix-release-${GIT_COMMIT}.tar.gz"
  if [ "$GIT_DIRTY" = "0" ] && git -C "$PNIX_ROOT" rev-parse --is-inside-work-tree > /dev/null 2>&1; then
    git -C "$PNIX_ROOT" archive --format=tar.gz --prefix=pnix-cores/ -o "$TARBALL" HEAD
  else
    tar --exclude='.git' -czf "$TARBALL" -C "$(dirname "$PNIX_ROOT")" "$(basename "$PNIX_ROOT")"
  fi
  SOURCE_ARG="$TARBALL"
fi

build_guest_cmd() {
  local phase="$1" prof="$2"
  local cmd="set -Eeuo pipefail; mkdir -p /tmp/pnix-e2e"
  if [ "$phase" = "install" ] || [ "$phase" = "full" ]; then
    cmd="${cmd}; xbps-query -m | sort -u > /tmp/pnix-e2e/baseline-pkgs.txt"
    cmd="${cmd}; bash /tmp/pnix-test/install.sh --yes"
    if [ -n "$prof" ]; then
      cmd="${cmd}; pnix-install -y '${prof}'"
      cmd="${cmd}; pnix-list --installed --names | grep -Fx '${prof}'"
      cmd="${cmd}; ls /usr/share/pnix/packages/pnix-*-'${prof}'.meta > /dev/null"
    else
      cmd="${cmd}; pnix-list --plain > /dev/null"
    fi
  fi
  if [ "$phase" = "remove" ] || [ "$phase" = "full" ]; then
    if [ -n "$prof" ]; then
      cmd="${cmd}; pnix-remove -y '${prof}'; pnix-gc -y"
      cmd="${cmd}; ! ls /usr/share/pnix/packages/pnix-*-'${prof}'.meta > /dev/null 2>&1"
      cmd="${cmd}; if [ -f /tmp/pnix-e2e/baseline-pkgs.txt ]; then xbps-query -m | sort -u > /tmp/pnix-e2e/after-pkgs.txt; comm -23 /tmp/pnix-e2e/baseline-pkgs.txt /tmp/pnix-e2e/after-pkgs.txt > /tmp/pnix-e2e/lost-pkgs.txt; [ ! -s /tmp/pnix-e2e/lost-pkgs.txt ]; fi"
    fi
  fi
  printf '%s' "$cmd"
}

run_one_job() {
  local slot="$1" prof="$2" result_file="$3"
  local ts label run_log_dir lock_file guest_cmd start_ts end_ts dur rc=0
  local -a vm_args=()
  ts="$(date +%Y%m%d-%H%M%S)"
  label="${prof:-smoke}"
  run_log_dir="${VM_LOG_ROOT}/${ts}-${slot}-${label}"
  mkdir -p "$run_log_dir" "$VM_LOCK_DIR"
  lock_file="${VM_LOCK_DIR}/${slot}.lock"
  guest_cmd="$(build_guest_cmd "$PHASE" "$prof")"

  vm_args=(test "$slot" --transfer "$TRANSFER" --source "$SOURCE_ARG")
  [ "$NO_RESET" = "1" ] && vm_args+=(--no-reset)
  [ "$STOP" = "1" ] && vm_args+=(--stop)
  vm_args+=(-- "$guest_cmd")

  start_ts="$(date +%s)"
  if command -v flock > /dev/null 2>&1; then
    (
      flock -x 9
      "$VM_BIN" "${vm_args[@]}" > "${run_log_dir}/stdout.log" 2> "${run_log_dir}/stderr.log"
    ) 9> "$lock_file" || rc=$?
  else
    "$VM_BIN" "${vm_args[@]}" > "${run_log_dir}/stdout.log" 2> "${run_log_dir}/stderr.log" || rc=$?
  fi
  end_ts="$(date +%s)"
  dur=$((end_ts - start_ts))

  cat > "${run_log_dir}/meta.env" << EOF
TIMESTAMP=${ts}
VM_SLOT=${slot}
PROFILE=${label}
PHASE=${PHASE}
TRANSFER=${TRANSFER}
GIT_COMMIT=${GIT_COMMIT}
GIT_DIRTY=${GIT_DIRTY}
JOBS=${JOBS}
DURATION_SEC=${dur}
EXIT_CODE=${rc}
EOF
  printf '%s\t%s\t%s\t%s\n' "$label" "$slot" "$dur" "$rc" > "$result_file"
  return "$rc"
}

# Build target profile list.
TARGET_PROFILES=()
if [ -n "$PROFILES_RAW" ]; then
  IFS=',' read -r -a TARGET_PROFILES <<< "$PROFILES_RAW"
elif [ -n "$PROFILE" ]; then
  TARGET_PROFILES=("$PROFILE")
else
  TARGET_PROFILES=("")
fi

if [ "${#TARGET_PROFILES[@]}" -eq 1 ] && [ "$JOBS" -eq 1 ]; then
  res_file="${TMP_WORK}/job-0.tsv"
  rc=0
  run_one_job "$VM_SLOT" "${TARGET_PROFILES[0]}" "$res_file" || rc=$?
  exit "$rc"
fi

# Multi-worker batch orchestration across slots t1..t<JOBS>.
mkdir -p "${TMP_WORK}/results"
active_pids=()
job_idx=0
overall_rc=0

wait_for_slot() {
  local pid
  for pid in "${active_pids[@]}"; do
    wait "$pid" || overall_rc=1
  done
  active_pids=()
}

for prof in "${TARGET_PROFILES[@]}"; do
  slot_num=$(((job_idx % JOBS) + 1))
  slot_name="pnix-${DISTRO_PREFIX}-t${slot_num}"
  res_file="${TMP_WORK}/results/job-${job_idx}.tsv"
  run_one_job "$slot_name" "$prof" "$res_file" &
  active_pids+=("$!")
  job_idx=$((job_idx + 1))
  if [ "${#active_pids[@]}" -ge "$JOBS" ]; then
    wait_for_slot
  fi
done
wait_for_slot

printf '%-24s %-16s %-10s %-8s %s\n' "PROFILE" "SLOT" "STATUS" "EXIT" "DURATION"
for ((i = 0; i < job_idx; i++)); do
  res_file="${TMP_WORK}/results/job-${i}.tsv"
  [ -f "$res_file" ] || continue
  IFS=$'\t' read -r r_prof r_slot r_dur r_rc < "$res_file"
  r_status="PASS"
  [ "$r_rc" -ne 0 ] && r_status="FAIL"
  printf '%-24s %-16s %-10s %-8s %ss\n' "$r_prof" "$r_slot" "$r_status" "$r_rc" "$r_dur"
done

exit "$overall_rc"
