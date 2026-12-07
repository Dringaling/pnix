#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

PNIX_ROOT="$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

# shellcheck source=../utils/bootstrap.sh
. "${PNIX_ROOT}/utils/bootstrap.sh"
pnix_bootstrap_frontend

pnix_header_show "$@"
pnix_self_update_autocheck "$@"

for arg in "$@"; do
  case "$arg" in
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    --replace)
      log_err_t msg.unknown_option "$arg"
      exit 1
      ;;
  esac
done

exec "${PNIX_ROOT}/bin/pnix-update-profile.sh" "$@"
