cmd_why() {
  local target_pkg="${1:-}"
  if [ -z "$target_pkg" ]; then
    echo "Lỗi: Vui lòng nhập tên package cần tra cứu." >&2
    echo "Ví dụ: pnix why dotnet-runtime" >&2
    return 1
  fi

  echo "==> Đang truy vết package '$target_pkg'..."
  echo ""

  local found=0
  for conf in "${PROFILES_DIR}"/*.conf; do
    [ -e "$conf" ] || continue

    NAME=""
    VERSION=""
    DESC=""
    DEPS=""
    
    # shellcheck source=/dev/null
    . "$conf" 2>/dev/null || true

    # Chuẩn hóa DEPS và kiểm tra xem target_pkg có xuất hiện dưới dạng một token độc lập không
    # Tránh trường hợp tìm 'git' mà bắt nhầm vào 'digit' hay 'git-lfs'
    local match
    match=$(printf '%s\n' "${DEPS:-}" \
      | sed -e 's/#.*//' \
      | grep -E "(^|[[:space:]])${target_pkg}([<>=~].*)?([[:space:]]|$)" || true)

    if [ -n "$match" ]; then
      found=1
      echo "  * Profile : ${NAME:-$(basename "$conf")}"
      echo "    Phiên bản: ${VERSION:-1.0}"
      echo "    Mục đích : ${DESC:-Không có mô tả}"
      echo "    Đường dẫn: $(readlink -f "$conf")"
      echo "    --------------------------------------------------"
    fi
  done

  if [ "$found" -eq 0 ]; then
    echo "  -> Không tìm thấy profile nào khai báo package '$target_pkg'."
    echo "     (Có thể package này được cài trực tiếp từ hệ thống hoặc là dependency gián tiếp)"
  fi
}