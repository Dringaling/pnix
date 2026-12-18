#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# PNIX_EXTRA_HELP: xbpsix-src
set -Eeuo pipefail

SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
  DIR="$(cd -P "$(dirname "$SOURCE")" > /dev/null 2>&1 && pwd)"
  SOURCE="$(readlink "$SOURCE")"
  [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
PNIX_ROOT="$(cd -P "$(dirname "$SOURCE")/../.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

. "${PNIX_ROOT}/utils/detect.sh"
. "${PNIX_ROOT}/utils/common.sh"

pnix_detect_env
pnix_trap_errors
pnix_mark_backend_called "$(basename "$0" .sh)"

if [ -n "${BATS_TEST_TMPDIR:-}" ]; then
  printf 'xbpsix-gc %s\n' "$*" >> "${BATS_TEST_TMPDIR}/backend-args"
fi

. "${PNIX_ROOT}/drivers/xbps/adapter.sh"
. "${PNIX_ROOT}/utils/gc-common.sh"

pnix_gc_driver_main "$(basename "$0")" "$@"
