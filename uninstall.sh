#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=utils/common.sh
. "${REPO_DIR}/utils/common.sh"
pnix_trap_errors

# Kiểm tra quyền root
if [ "${EUID:-$(id -u)}" -ne 0 ]; then
  echo "Lỗi: Cần quyền root để gỡ bỏ từ /usr/local/bin. Vui lòng chạy: sudo ./uninstall.sh" >&2
  exit 1
fi

DESTDIR="${DESTDIR:-}"
PREFIX="${PREFIX:-/usr/local}"
BINDIR="${DESTDIR:-}${PREFIX}/bin"
SCRIPTS=("init" "install" "remove" "gc" "list" "why" "edit" "search" "select" "create-profile" "update-profile" "add-profile")

echo "==> Đang gỡ bỏ các symlink trong ${BINDIR}..."
for s in "${SCRIPTS[@]}"; do
  target="${BINDIR}/pnix-${s}"
  if [ -e "$target" ] || [ -L "$target" ]; then
    echo "Xóa: ${target}"
    rm -f "${target}"
  fi
done

echo "==> Đã gỡ bỏ toàn bộ lệnh pnix-* khỏi hệ thống."
