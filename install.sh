#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

# Tự động lấy đường dẫn tuyệt đối của thư mục chứa script
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=utils/common.sh
. "${REPO_DIR}/utils/common.sh"
pnix_trap_errors

# Kiểm tra quyền root
if [ "${EUID:-$(id -u)}" -ne 0 ]; then
  echo "Lỗi: Cần quyền root để cài đặt vào /usr/local/bin. Vui lòng chạy: sudo ./install.sh" >&2
  exit 1
fi
PREFIX="${PREFIX:-/usr/local}"
BINDIR="${DESTDIR:-}${PREFIX}/bin"
SCRIPTS=("init" "install" "remove" "gc" "list" "why" "edit" "search" "select" "create-profile" "update-profile" "add-profile")

echo "==> Cấp quyền thực thi cho các script trong ${REPO_DIR}/bin/..."
chmod +x "${REPO_DIR}/bin"/*.sh "${REPO_DIR}/scripts"/*.sh

echo "==> Bung nén tài liệu vendor..."
"${REPO_DIR}/scripts/extract-vendor-docs.sh"

echo "==> Đảm bảo thư mục đích tồn tại: ${BINDIR}"
mkdir -p "${BINDIR}"

for s in "${SCRIPTS[@]}"; do
  src="${REPO_DIR}/bin/pnix-${s}.sh"
  target="${BINDIR}/pnix-${s}"

  if [ ! -f "$src" ]; then
    echo "Cảnh báo: Không tìm thấy file ${src}, bỏ qua." >&2
    continue
  fi

  echo "Symlink: ${src} -> ${target}"
  ln -sf "${src}" "${target}"
done

echo "==> Cấu hình ngôn ngữ hiển thị và editor mặc định..."
PNIX_ROOT="${REPO_DIR}" "${REPO_DIR}/scripts/install-configure.sh"

echo "==> Đã cài đặt thành công toàn bộ lệnh pnix-* vào ${BINDIR}"
