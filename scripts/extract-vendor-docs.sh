#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# scripts/extract-vendor-docs.sh - Restore the vendored tool documentation.
#
# The vendor READMEs, licenses, completions and man pages are shipped as
# per-tool zip files to keep them out of the commit history. Installers call
# this script to verify each archive against vendor/SHA256SUMS and unpack it
# back into vendor/<tool>/.
set -Eeuo pipefail

if [ -z "${PNIX_ROOT:-}" ]; then
  SOURCE="${BASH_SOURCE[0]}"
  while [ -L "$SOURCE" ]; do
    DIR="$(cd -P "$(dirname "$SOURCE")" > /dev/null 2>&1 && pwd)"
    SOURCE="$(readlink "$SOURCE")"
    [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
  done
  PNIX_ROOT="$(cd -P "$(dirname "$SOURCE")/.." > /dev/null 2>&1 && pwd)"
fi
export PNIX_ROOT

# shellcheck source=../utils/common.sh
. "${PNIX_ROOT}/utils/common.sh"
pnix_trap_errors

VENDOR_DIR="${PNIX_ROOT}/vendor"
SUMS_FILE="${VENDOR_DIR}/SHA256SUMS"

extract_one() {
  local tool="$1" zip expected actual
  zip="${VENDOR_DIR}/${tool}-docs.zip"
  if [ ! -f "$zip" ]; then
    echo "==> Không thấy ${zip}, bỏ qua."
    return 0
  fi

  if [ -f "$SUMS_FILE" ]; then
    expected="$(awk -v path="vendor/${tool}-docs.zip" '$2 == path { print $1; exit }' "$SUMS_FILE")"
    if [ -n "$expected" ]; then
      actual="$(sha256sum "$zip" | awk '{print $1}')"
      if [ "$actual" != "$expected" ]; then
        echo "[ERROR] SHA256 không khớp: ${zip}" >&2
        return 1
      fi
    fi
  fi

  if command -v unzip > /dev/null 2>&1; then
    unzip -o -q "$zip" -d "$VENDOR_DIR"
  elif command -v python3 > /dev/null 2>&1; then
    python3 -m zipfile -e "$zip" "$VENDOR_DIR"
  else
    echo "[ERROR] Cần 'unzip' hoặc 'python3' để giải nén ${zip}" >&2
    return 1
  fi
  echo "==> Đã giải nén ${zip}"
}

for tool in micro gum fzf; do
  extract_one "$tool"
  for binary in \
    "${VENDOR_DIR}/${tool}/$(uname -m)/${tool}" \
    "${VENDOR_DIR}/${tool}/${tool}"; do
    [ -f "$binary" ] && chmod +x "$binary" 2> /dev/null || true
  done
done
