#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# scripts/vm-test.sh - Opt-in E2E test wrapper bridging Makefile to pnix-vm.
set -Eeuo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" > /dev/null 2>&1 && pwd)"
PNIX_ROOT="${PNIX_ROOT:-$(cd -P "${SCRIPT_DIR}/.." > /dev/null 2>&1 && pwd)}"

PNIX_VM="${PNIX_VM:-pnix-vm}"
VM_SLOT="${VM:-pnix-void-t1}"
PROFILE="${PROFILE:-}"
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

Opt-in E2E test runner delegating VM lifecycle to pnix-vm (Module 213).

Options:
  --vm <slot>           VM slot name (default: pnix-void-t1; slots t1..t10 -> .10..19)
  --profile <name>      Profile name to test (optional for smoke test)
  --phase <p>           install | remove | full (default: install)
  --skip-remove         Skip remove phase even when --phase full is requested
  --no-reset            Reuse running VM state without resetting overlay
  --stop                Stop VM after run finishes
  --transfer <mode>     ssh | http (default: ssh)
  --release             Package working tree/git archive as tarball via HTTP transfer
  --jobs <N>            Worker count (default: 1; see Module 215)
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

GUEST_CMD="$(build_guest_cmd "$PHASE" "$PROFILE")"

TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
LABEL="${PROFILE:-smoke}"
RUN_LOG_DIR="${VM_LOG_ROOT}/${TIMESTAMP}-${VM_SLOT}-${LABEL}"
mkdir -p "$RUN_LOG_DIR" "$VM_LOCK_DIR"

LOCK_FILE="${VM_LOCK_DIR}/${VM_SLOT}.lock"

VM_ARGS=(test "$VM_SLOT" --transfer "$TRANSFER" --source "$SOURCE_ARG")
[ "$NO_RESET" = "1" ] && VM_ARGS+=(--no-reset)
[ "$STOP" = "1" ] && VM_ARGS+=(--stop)
VM_ARGS+=(-- "$GUEST_CMD")

run_locked() {
  local rc=0
  "$VM_BIN" "${VM_ARGS[@]}" > "${RUN_LOG_DIR}/stdout.log" 2> "${RUN_LOG_DIR}/stderr.log" || rc=$?
  cat > "${RUN_LOG_DIR}/meta.env" << EOF
TIMESTAMP=${TIMESTAMP}
VM_SLOT=${VM_SLOT}
PROFILE=${LABEL}
PHASE=${PHASE}
TRANSFER=${TRANSFER}
GIT_COMMIT=${GIT_COMMIT}
GIT_DIRTY=${GIT_DIRTY}
JOBS=${JOBS}
EXIT_CODE=${rc}
EOF
  return "$rc"
}

rc=0
if command -v flock > /dev/null 2>&1; then
  (
    flock -x 9
    run_locked
  ) 9> "$LOCK_FILE" || rc=$?
else
  run_locked || rc=$?
fi

exit "$rc"
